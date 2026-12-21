package normalize

import (
	"context"
	"fmt"
	"math"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
	"time"

	"dsvideo/backend/internal/transcode"
)

// niceLevel is the scheduling nice value applied to every background ffmpeg the
// normalizer launches. 19 is the lowest possible priority — auto-normalize is pure
// background convenience and must always yield CPU to a live playback transcode
// (the HLS path runs at nice 10 by default). This mirrors convert-library.sh's
// intent of "never starve a viewer" and the runFFmpegOnce nice-wrapping in
// transcode/hls.go. (TASK-755)
const niceLevel = 19

// durationTolerance is the fraction by which the converted output's programme duration
// (longest video/audio stream) may differ from the source's before we reject it as truncated. ~2% catches a stream
// that ffmpeg cut short (the classic failure mode: a broken-DTS MKV where the
// remux copy stops early) while tolerating the sub-second container-overhead
// differences that are normal between formats. Mirrors convert-library.sh's
// verify step, tightened from "duration > 0" to a proportional check. (TASK-755)
const durationTolerance = 0.02

// VerifyError is returned (wrapped) by Convert when ffmpeg exited 0 but the file it wrote
// failed verifyOutput: truncated, wrong codec, a dropped audio or subtitle track. The
// same source run through the same recipe fails the same way, so the worker retires the
// item on this type instead of rebuilding it on every scan (TASK-1073). Cancellation and
// ffmpeg crashes are not VerifyErrors and stay retryable.
type VerifyError struct{ Reason string }

func (e *VerifyError) Error() string { return e.Reason }

// Convert produces a DirectPlay MP4 from src according to action, writing to a
// sibling temp file, verifying it with ffprobe, and — only on verify success —
// returning the temp path for the caller to swap into place. It NEVER touches src.
//
// The two ffmpeg recipes are ported verbatim from convert-library.sh:
//
//	Remux : -c:v copy (lossless video) + -c:a aac, repackaged to MP4.
//	Encode: + -c:v libx264 -preset veryfast -crf 21 with a scale cap at maxHeight.
//
// Both use +genpts(+igndts on remux) timestamp repair and +faststart so the moov
// atom is at the front for instant streaming. ffmpeg is wrapped in `nice -n 19`
// exactly like transcode/hls.go runFFmpegOnce, and runs in its own process group
// so a cancelled ctx kills the whole group (the nice wrapper is the direct child;
// ffmpeg is a grandchild that would otherwise orphan).
//
// On ANY failure — non-zero ffmpeg exit, ctx cancellation, or a failed verify —
// the temp file is deleted and an error is returned with src left fully intact.
// This is the data-safety invariant: the caller must only ever remove/replace the
// original after Convert returns a non-empty outPath and nil error. (TASK-755)
func Convert(ctx context.Context, ffmpegPath, ffprobePath, src string, action Action, maxHeight int) (outPath string, err error) {
	if ffmpegPath == "" {
		return "", fmt.Errorf("normalize: ffmpeg path not configured")
	}
	if action == ActionSkip {
		return "", fmt.Errorf("normalize: Convert called with ActionSkip for %s", src)
	}

	dir := filepath.Dir(src)
	base := filepath.Base(src)
	stem := strings.TrimSuffix(base, filepath.Ext(base))
	// Sibling temp ".<stem>.converting.mp4" — same name pattern the scanner skips,
	// so an in-progress conversion never gets indexed as a ghost row (the bug this
	// dotfile name fixes). Final target is "<stem>.mp4" in the same directory.
	tmp := filepath.Join(dir, "."+stem+".converting.mp4")
	finalOut := filepath.Join(dir, stem+".mp4")

	// Clear any stale temp from a previously-killed run before starting fresh.
	_ = os.Remove(tmp)

	// Probe the source so a remux can carry the hvc1 relabel when it needs to.
	//
	// Without it the remux copied the video stream verbatim, so an hev1-tagged HEVC file
	// came out of normalize STILL tagged hev1 — which the tagged playback decision
	// correctly re-flags as needing a remux, so the worker converted the same file again
	// on the next scan, forever. Observed live: the same title remuxed three times in one
	// session, input path identical to output path. Probe failure is not fatal; it just
	// means no relabel, which is the old behaviour.
	//
	// The same probe supplies the subtitle streams to carry over (TASK-1070). Unlike the
	// tag, a failed probe here is FATAL: with no list of text subtitle streams the args
	// would map none, and the worker deletes the original after the swap, so the file
	// would silently lose every subtitle track. Fail the conversion, keep the original.
	srcTag := ""
	var textSubs []int
	var trackArgs []string
	if ffprobePath != "" {
		pr, perr := transcode.NewProber(ffprobePath).Probe(ctx, src)
		if perr != nil || pr == nil {
			return "", fmt.Errorf("normalize: cannot probe %s to list its subtitle streams, refusing to convert without them: %v", src, perr)
		}
		if hasImageSubtitles(pr) {
			// MP4 cannot hold PGS/VobSub. Decide() skips these files, so reaching here
			// means a direct caller bypassed it; refuse rather than drop the tracks.
			return "", fmt.Errorf("normalize: %s has image subtitle tracks that MP4 cannot hold, refusing to convert", src)
		}
		srcTag = copiedStreamTag(pr.VideoCodec, pr.VideoCodecTag)
		textSubs = textSubtitleIndices(pr)
		if action != ActionRepair {
			trackArgs = surroundArgs(pr)
		}
		trackArgs = append(trackArgs, titleMetadataArgs(pr)...)
	}

	args := buildFFmpegArgs(src, tmp, action, maxHeight, srcTag, textSubs, trackArgs...)

	// nice -n 19 <ffmpeg> <args...> — background priority, identical wrapping to
	// transcode/hls.go so the two ffmpeg paths schedule consistently.
	niceArgs := append([]string{"-n", fmt.Sprintf("%d", niceLevel), ffmpegPath}, args...)
	cmd := exec.CommandContext(ctx, "nice", niceArgs...)
	// Own process group, with an explicit group kill on cancellation.
	//
	// Note on what this does and does not fix: `nice` EXECs into ffmpeg rather than forking
	// (verified), so ffmpeg is the direct child and exec.CommandContext's default kill
	// already reaches it. The real orphan problem was upstream — the worker ran on an
	// uncancellable context, so nothing ever cancelled this in the first place.
	//
	// The group kill is kept as defence in depth: it costs nothing, it matches what hls.go
	// does, and it stays correct if the wrapper is ever changed to something that does
	// fork. WaitDelay bounds how long a wedged child can hold shutdown open.
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	cmd.Cancel = func() error {
		if cmd.Process == nil {
			return nil
		}
		if pgid, err := syscall.Getpgid(cmd.Process.Pid); err == nil {
			return syscall.Kill(-pgid, syscall.SIGKILL)
		}
		return cmd.Process.Kill()
	}
	// Don't let a wedged child hold shutdown open past the DSM stop window.
	cmd.WaitDelay = 2 * time.Second
	cmd.Stdout = nil

	runErr := cmd.Run()
	if runErr != nil {
		_ = os.Remove(tmp)
		if ctx.Err() != nil {
			return "", fmt.Errorf("normalize: ffmpeg %s cancelled for %s: %w", action, src, ctx.Err())
		}
		return "", fmt.Errorf("normalize: ffmpeg %s failed for %s: %w", action, src, runErr)
	}

	// VERIFY before declaring success. A non-zero exit is caught above; this catches
	// the subtler case of ffmpeg exiting 0 but producing a truncated/empty/invalid
	// file. Reject unless the output has a real H.264/HEVC video stream AND its
	// duration is within tolerance of the source. On reject, delete the temp.
	if verr := verifyOutput(ctx, ffprobePath, src, tmp); verr != nil {
		_ = os.Remove(tmp)
		return "", fmt.Errorf("normalize: verify failed for %s: %w", src, &VerifyError{Reason: verr.Error()})
	}

	// Success. Return the verified temp path; the WORKER performs the move+swap
	// (back up original, rename tmp → finalOut) under its tiny IsConverting window.
	// We deliberately do NOT swap here so Convert stays a pure, side-effect-free-on-
	// the-original producer of a verified artifact.
	_ = finalOut // documented target; the worker computes it the same way.
	return tmp, nil
}

// TargetOutputPath returns the final ".mp4" path Convert's output is destined for,
// in the same directory as src. Exposed so the worker computes the swap target
// without duplicating the stem logic.
func TargetOutputPath(src string) string {
	dir := filepath.Dir(src)
	base := filepath.Base(src)
	stem := strings.TrimSuffix(base, filepath.Ext(base))
	return filepath.Join(dir, stem+".mp4")
}

// copiedStreamTag returns the sample-entry FourCC a stream-copied video will carry in the
// output MP4, given the source's probed codec and tag.
//
// An MP4 or MOV source carries its own FourCC and the copy keeps it. An MKV carries none
// (ffprobe reports an empty or "[0][0][0][0]" tag), and ffmpeg's MP4 muxer then writes
// hev1 for HEVC (checked against ffmpeg 8.1.1), which Apple devices refuse. Reporting hev1
// there is what lets buildFFmpegArgs add the hvc1 relabel for MKV-sourced HEVC too.
// Any other real tag (hvc1, dvh1, avc1, ...) and every non-HEVC codec is returned as is.
func copiedStreamTag(codec, tag string) string {
	if strings.EqualFold(codec, "hevc") && (tag == "" || tag == "[0][0][0][0]") {
		return "hev1"
	}
	return tag
}

// buildFFmpegArgs assembles the ffmpeg argument list (excluding the binary itself)
// for the given action. Ported directly from convert-library.sh convert_one.
//
// textSubs are the source's text subtitle stream indices (textSubtitleIndices). Each is
// mapped explicitly and written as mov_text with its language and title (TASK-1070): the
// old args mapped video and audio only, so every subtitle track was dropped and the
// original was then deleted.
//
// titleArgs (titleMetadataArgs) are per-stream metadata options added before the output
// path; nil for none.
func buildFFmpegArgs(src, tmp string, action Action, maxHeight int, srcVideoTag string, textSubs []int, titleArgs ...string) []string {
	if action == ActionRepair {
		return repairArgs(src, tmp, srcVideoTag, textSubs, titleArgs)
	}
	if action == ActionRemux {
		// Copy video, transcode audio to AAC, repackage to MP4. +igndts on top of
		// +genpts repairs the broken DTS some MKVs carry. -map 0:a? keeps EVERY audio
		// track (FR-063: a second language or commentary must survive), each encoded to
		// AAC with its language and title tags carried over; the trailing ? keeps a
		// video-only file remuxing fine.
		out := []string{
			"-nostdin", "-y",
			"-fflags", "+genpts+igndts",
			"-i", src,
			"-map", "0:v:0", "-map", "0:a?",
		}
		out = append(out, subtitleMapArgs(textSubs)...)
		out = append(out, "-c:v", "copy")
		// Relabel hev1 -> hvc1 on the copied stream.
		//
		// Apple will not initialise an HEVC decoder from an hev1 sample entry: audio plays
		// and the picture stays black. It is a container-level relabel, not a re-encode, so
		// it costs nothing on top of the copy we are already doing. Omitting it made this
		// conversion a NO-OP for exactly the files it most needed to fix, and the worker
		// re-ran it on every scan because the output still failed the same check.
		if strings.EqualFold(srcVideoTag, "hev1") {
			out = append(out, "-tag:v", "hvc1")
		}
		out = append(out,
			"-c:a", "aac", "-b:a", "192k", "-ac", "2",
			"-movflags", "+faststart",
			"-avoid_negative_ts", "make_zero",
		)
		out = append(out, titleArgs...)
		return append(out, tmp)
	}

	// ActionEncode: full re-encode to H.264, capped at maxHeight, never upscaling
	// (scale=-2:min(ih\,H) keeps even width and only downscales). veryfast/crf21 is
	// the proven NAS tradeoff from the script. Audio maps as in the remux branch: every
	// track, each to AAC.
	scale := fmt.Sprintf("scale=-2:min(ih\\,%d)", maxHeight)
	out := []string{
		"-nostdin", "-y",
		"-fflags", "+genpts",
		"-i", src,
		"-map", "0:v:0", "-map", "0:a?",
	}
	out = append(out, subtitleMapArgs(textSubs)...)
	out = append(out,
		"-c:v", "libx264", "-preset", "veryfast", "-crf", "21",
		"-vf", scale,
		"-pix_fmt", "yuv420p",
		"-c:a", "aac", "-b:a", "192k", "-ac", "2",
		"-movflags", "+faststart",
		"-avoid_negative_ts", "make_zero",
	)
	out = append(out, titleArgs...)
	return append(out, tmp)
}

// titleMetadataArgs writes each carried audio and text subtitle track's title into the
// output explicitly, as both "title" and "handler_name" (TASK-1073). ffmpeg copies the
// language tag on its own but not reliably the title: the ffmpeg 6.1 bundled with the NAS
// package writes only the media handler name into an MP4 track, so "Latin_America_CR" and
// "CR" (both Spanish) came out as two identical "SubtitleHandler" tracks and the viewer
// could not tell them apart. Setting handler_name to the title is what survives there;
// "title" is kept for muxers that honour it. Output stream numbers follow the maps in
// buildFFmpegArgs: every source audio track in order, then the text subtitles in order.
// A track with no title adds nothing.
func titleMetadataArgs(pr *transcode.ProbeResult) []string {
	var args []string
	add := func(spec string, n int, title string) {
		if title == "" {
			return
		}
		args = append(args,
			fmt.Sprintf("-metadata:s:%s:%d", spec, n), "title="+title,
			fmt.Sprintf("-metadata:s:%s:%d", spec, n), "handler_name="+title)
	}
	for i, a := range pr.AudioStreams {
		add("a", i, a.Title)
	}
	n := 0
	for _, sub := range pr.EmbeddedSubs {
		if sub.IsImage {
			continue
		}
		add("s", n, sub.Title)
		n++
	}
	return args
}

// subtitleMapArgs maps each text subtitle stream by its absolute index and encodes them
// as mov_text, the only text subtitle codec MP4 carries. ffmpeg copies each stream's
// language and title tags across by default. No streams, no args: a file without
// subtitles converts exactly as before.
func subtitleMapArgs(textSubs []int) []string {
	if len(textSubs) == 0 {
		return nil
	}
	args := make([]string, 0, 2*len(textSubs)+2)
	for _, idx := range textSubs {
		args = append(args, "-map", fmt.Sprintf("0:%d", idx))
	}
	return append(args, "-c:s", "mov_text")
}

// textSubtitleIndices lists the stream indices of the source's text subtitles. The
// text/image split is the probe's (transcode.EmbeddedSubtitle.IsImage); this does not
// keep a codec list of its own.
func textSubtitleIndices(pr *transcode.ProbeResult) []int {
	var idx []int
	for _, sub := range pr.EmbeddedSubs {
		if !sub.IsImage {
			idx = append(idx, sub.Index)
		}
	}
	return idx
}

// hasImageSubtitles reports whether the source carries any image-based subtitle (PGS,
// VobSub, ...) per the probe's classification.
func hasImageSubtitles(pr *transcode.ProbeResult) bool {
	for _, sub := range pr.EmbeddedSubs {
		if sub.IsImage {
			return true
		}
	}
	return false
}

// verifyOutput re-probes the produced file and confirms it is a sane, playable MP4:
// non-empty, a valid H.264/HEVC video stream, a video/audio duration within
// durationTolerance of the source's (not the container's; see ProbeResult.AVDurationSecs), and as many audio tracks and text subtitle tracks as the source (the swap deletes the original,
// so a dropped track would be gone for good; FR-063). Returns nil only when all checks
// pass. (Port of verify_out.)
func verifyOutput(ctx context.Context, ffprobePath, src, out string) error {
	if info, statErr := os.Stat(out); statErr != nil || info.Size() == 0 {
		return fmt.Errorf("output missing or empty")
	}

	prober := transcode.NewProber(ffprobePath)

	outProbe, err := prober.Probe(ctx, out)
	if err != nil {
		return fmt.Errorf("probe output: %w", err)
	}
	switch outProbe.VideoCodec {
	case "h264", "hevc":
	default:
		return fmt.Errorf("output video codec %q is not H.264/HEVC", outProbe.VideoCodec)
	}
	if err := prober.CheckFrameOrder(ctx, out, outProbe); err != nil {
		return err
	}
	if outProbe.FramesOutOfOrder {
		return fmt.Errorf("output shows its frames in the wrong order")
	}
	if outProbe.AVDurationSecs <= 0 {
		return fmt.Errorf("output duration is zero")
	}

	// Compare against the source duration. If the source is somehow unreadable now,
	// fall back to the "duration > 0" check we already passed rather than rejecting a
	// good output for a transient probe miss on the original.
	srcProbe, srcErr := prober.Probe(ctx, src)
	if srcErr == nil {
		// Same rule for subtitles (TASK-1070): the swap deletes the original, so an output
		// with fewer text subtitle tracks than the source is rejected.
		if want, got := len(textSubtitleIndices(srcProbe)), len(textSubtitleIndices(outProbe)); got < want {
			return fmt.Errorf("output has %d text subtitle track(s), source has %d", got, want)
		}
	}
	if srcErr == nil && len(outProbe.AudioStreams) != len(srcProbe.AudioStreams) {
		return fmt.Errorf("output has %d audio track(s), source has %d",
			len(outProbe.AudioStreams), len(srcProbe.AudioStreams))
	}
	if srcErr == nil {
		if err := lostSurround(srcProbe.AudioStreams, outProbe.AudioStreams); err != nil {
			return err
		}
	}
	if srcErr == nil && srcProbe.AVDurationSecs > 0 {
		// Compare programme length to programme length: the longest video/audio stream on
		// each side, never the container, which a subtitle track that outlasts the video
		// stretches (TASK-1073). AVDurationSecs falls back to the container duration when
		// the streams report none.
		diff := math.Abs(outProbe.AVDurationSecs-srcProbe.AVDurationSecs) / srcProbe.AVDurationSecs
		if diff > durationTolerance {
			return fmt.Errorf("output duration %.1fs differs from source %.1fs by %.1f%% (>%.0f%% — truncated)",
				outProbe.AVDurationSecs, srcProbe.AVDurationSecs, diff*100, durationTolerance*100)
		}
	}
	return nil
}
