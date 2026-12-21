// Package transcode provides video transcoding capabilities for DS Video.
// It detects codec information and generates HLS streams for playback
// on Apple devices that don't support certain containers or codecs.
package transcode

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"
)

// Chapter represents a single chapter entry from a video file.
type Chapter struct {
	ID        int     `json:"id"`
	Title     string  `json:"title"`
	StartSecs float64 `json:"startSecs"`
	EndSecs   float64 `json:"endSecs"`
}

// ProbeResult contains the codec and container information for a video file.
type ProbeResult struct {
	Container      string    // e.g., "mp4", "mkv", "webm", "mov"
	VideoCodec     string    // e.g., "h264", "hevc", "vp9", "av1"
	AudioCodec     string    // e.g., "aac", "ac3", "dts", "eac3", "flac", "opus"
	AudioLang      string    // BCP-47-ish tag of the PRIMARY audio stream (e.g. "en"), or "" if untagged
	DurationSecs   float64   // Duration in seconds
	// AVDurationSecs is the length of the longest video or audio stream: the length of the
	// picture and sound a viewer actually plays. DurationSecs is the container's, which is
	// the longest of EVERY stream and so is inflated by a subtitle or attachment track that
	// outlasts the programme (TASK-1073). Falls back to DurationSecs when no video or audio
	// stream reports its own duration.
	AVDurationSecs float64
	Width          int       // Video width
	Height         int       // Video height
	AudioChannels  int       // Channel count of the primary audio stream (e.g. 2, 6, 8)
	Bitrate        int64     // Overall bitrate in bps
	VideoCodecTag  string    // FourCC of the video sample entry, e.g. "hvc1", "hev1", "avc1"
	NeedsTranscode bool      // Pre-computed flag for whether transcoding is needed
	Chapters       []Chapter // Chapter list (may be empty)
	EmbeddedSubs   []EmbeddedSubtitle // Text-based embedded subtitle streams (may be empty)
	// AudioStreams is EVERY audio stream, in source order. AudioCodec, AudioChannels and
	// AudioLang above describe AudioStreams[0] and stay for the callers that only care
	// about the primary track (the playback decision, forced-subtitle language match).
	AudioStreams []AudioStream
	ReorderDepth     int
	FramesOutOfOrder bool
}

// AudioStream describes one audio stream in the source (FR-061, FR-063): what the
// transcoder needs to carry it as its own HLS rendition and what the picker shows.
type AudioStream struct {
	Index    int    // absolute ffmpeg stream index (for -map 0:<Index>)
	Codec    string // normalized, e.g. "aac", "ac3", "dts"
	Channels int
	Language string // lowercased language tag (e.g. "eng"), or "" if untagged/"und"
	Title    string // human title from the stream tags (e.g. "Commentary"), or ""
	Default  bool   // the source marks this track as the default one
}

// EmbeddedSubtitle describes a subtitle stream muxed inside the container
// (e.g. an MKV with internal SRT/ASS). Text streams (SRT/ASS/mov_text) can be
// converted to WebVTT and played. Image-based streams (PGS/VobSub) are recorded
// with IsImage=true so clients can surface them, but they are NEVER extracted or
// OCR'd — the pipeline must not attempt ffmpeg conversion on an image sub.
type EmbeddedSubtitle struct {
	Index    int    // ffmpeg stream index
	Language string // BCP-47-ish tag from stream tags (e.g. "en"), or "und"
	Title    string // Optional human title from stream tags
	Codec    string // e.g. "subrip", "ass", "mov_text", "hdmv_pgs_subtitle", "dvd_subtitle"
	Forced   bool
	Default  bool
	IsImage  bool // true for PGS/VobSub — out of scope for extraction, surfaced as type:"image"
}

// ffprobeOutput represents the JSON output from ffprobe.
type ffprobeOutput struct {
	Format struct {
		FormatName string `json:"format_name"`
		Duration   string `json:"duration"`
		BitRate    string `json:"bit_rate"`
		FormatLong string `json:"format_long_name"`
	} `json:"format"`
	Streams []struct {
		Index      int               `json:"index"`
		CodecType  string            `json:"codec_type"`
		CodecName  string            `json:"codec_name"`
		CodecTag   string            `json:"codec_tag_string"`
		Duration   string            `json:"duration,omitempty"`
		Width      int               `json:"width,omitempty"`
		Height     int               `json:"height,omitempty"`
		HasBFrames int               `json:"has_b_frames,omitempty"`
		Channels   int               `json:"channels,omitempty"`
		SampleRate string            `json:"sample_rate,omitempty"`
		Tags       map[string]string `json:"tags,omitempty"`
		Disposition struct {
			Default int `json:"default"`
			Forced  int `json:"forced"`
			// AttachedPic marks cover art carried as a video stream; it is not programme.
			AttachedPic int `json:"attached_pic"`
		} `json:"disposition,omitempty"`
	} `json:"streams"`
	Chapters []struct {
		ID        int               `json:"id"`
		StartTime string            `json:"start_time"`
		EndTime   string            `json:"end_time"`
		Tags      map[string]string `json:"tags"`
	} `json:"chapters"`
}

// Prober handles video probing with configurable ffprobe path.
type Prober struct {
	FFprobePath string
}

// NewProber creates a new Prober with the given ffprobe path.
// If path is empty, it will search for ffprobe in PATH.
func NewProber(ffprobePath string) *Prober {
	if ffprobePath == "" {
		// Try to find ffprobe in PATH
		if path, err := exec.LookPath("ffprobe"); err == nil {
			ffprobePath = path
		} else {
			// Common Synology locations
			for _, p := range []string{
				"/usr/bin/ffprobe",
				"/usr/local/bin/ffprobe",
				"/volume1/@appstore/ffmpeg/bin/ffprobe",
				"/var/packages/ffmpeg/target/bin/ffprobe",
			} {
				if _, err := exec.LookPath(p); err == nil {
					ffprobePath = p
					break
				}
			}
		}
	}
	return &Prober{FFprobePath: ffprobePath}
}

// stderrTail returns the last non-empty line of ffprobe's stderr, capped so a
// pathological file cannot flood the log. ffprobe prints its fatal reason last.
func stderrTail(stderr []byte) string {
	lines := strings.Split(strings.TrimSpace(string(stderr)), "\n")
	for i := len(lines) - 1; i >= 0; i-- {
		if line := strings.TrimSpace(lines[i]); line != "" {
			const max = 300
			if len(line) > max {
				line = line[:max] + "..."
			}
			return line
		}
	}
	return ""
}

// Probe analyzes a video file and returns codec information.
func (p *Prober) Probe(ctx context.Context, path string) (*ProbeResult, error) {
	if p.FFprobePath == "" {
		return nil, fmt.Errorf("ffprobe not found")
	}

	// Set timeout for probe operation
	ctx, cancel := context.WithTimeout(ctx, 30*time.Second)
	defer cancel()

	// -v error (not quiet): when ffprobe refuses a file, its stderr names the reason
	// ("Invalid data found when processing input", "Permission denied", ...). With
	// -v quiet the failure logged only "exit status 1" and the cause was unrecoverable
	// without shelling into the NAS (TASK-1056). The JSON on stdout is unaffected.
	cmd := exec.CommandContext(ctx, p.FFprobePath,
		"-v", "error",
		"-print_format", "json",
		"-show_format",
		"-show_streams",
		"-show_chapters",
		path,
	)

	output, err := cmd.Output()
	if err != nil {
		var exitErr *exec.ExitError
		if errors.As(err, &exitErr) {
			if reason := stderrTail(exitErr.Stderr); reason != "" {
				return nil, fmt.Errorf("ffprobe failed: %w: %s", err, reason)
			}
		}
		return nil, fmt.Errorf("ffprobe failed: %w", err)
	}

	var probeData ffprobeOutput
	if err := json.Unmarshal(output, &probeData); err != nil {
		return nil, fmt.Errorf("parse ffprobe output: %w", err)
	}

	result := &ProbeResult{}

	// Parse container format
	result.Container = containerForFile(probeData.Format.FormatName, path)

	// Parse duration
	if probeData.Format.Duration != "" {
		fmt.Sscanf(probeData.Format.Duration, "%f", &result.DurationSecs)
	}

	// Parse bitrate
	if probeData.Format.BitRate != "" {
		fmt.Sscanf(probeData.Format.BitRate, "%d", &result.Bitrate)
	}

	// Find video and audio streams
	for _, stream := range probeData.Streams {
		if (stream.CodecType == "video" || stream.CodecType == "audio") && stream.Disposition.AttachedPic == 0 {
			if d := streamDurationSecs(stream.Duration, stream.Tags); d > result.AVDurationSecs {
				result.AVDurationSecs = d
			}
		}
		switch stream.CodecType {
		case "video":
			if result.VideoCodec == "" { // Take first video stream
				result.VideoCodec = normalizeVideoCodec(stream.CodecName)
				result.VideoCodecTag = strings.ToLower(stream.CodecTag)
				result.Width = stream.Width
				result.Height = stream.Height
				result.ReorderDepth = stream.HasBFrames
			}
		case "audio":
			if result.AudioCodec == "" { // Take first audio stream
				result.AudioCodec = normalizeAudioCodec(stream.CodecName)
				result.AudioChannels = stream.Channels
				// Language of the PRIMARY audio stream — drives the forced-subtitle
				// auto-enable rule (a forced track auto-enables only when its language
				// matches the audio the viewer is hearing). "" when untagged.
				result.AudioLang = strings.ToLower(stream.Tags["language"])
			}
			lang := strings.ToLower(stream.Tags["language"])
			if lang == "und" {
				lang = ""
			}
			title := streamTitle(stream.Tags)
			result.AudioStreams = append(result.AudioStreams, AudioStream{
				Index:    stream.Index,
				Codec:    normalizeAudioCodec(stream.CodecName),
				Channels: stream.Channels,
				Language: lang,
				Title:    title,
				Default:  stream.Disposition.Default == 1,
			})
		case "subtitle":
			// Text-based codecs (SRT/ASS/mov_text) convert to WebVTT and play. Image-based
			// codecs (hdmv_pgs_subtitle, dvd_subtitle/VobSub) require OCR and are OUT OF
			// SCOPE — we record them so clients can list them, but tag IsImage so nothing
			// downstream tries to extract/convert them.
			codec := strings.ToLower(stream.CodecName)
			isText := false
			isImage := false
			switch codec {
			case "subrip", "srt", "ass", "ssa", "mov_text", "webvtt", "text":
				isText = true
			case "hdmv_pgs_subtitle", "pgssub", "dvd_subtitle", "dvdsub", "vobsub", "dvb_subtitle", "xsub":
				isImage = true
			}
			if isText || isImage {
				sub := EmbeddedSubtitle{
					Index:   stream.Index,
					Codec:   codec,
					Forced:  stream.Disposition.Forced == 1,
					Default: stream.Disposition.Default == 1,
					IsImage: isImage,
				}
				sub.Language = "und"
				if l := strings.ToLower(stream.Tags["language"]); l != "" {
					sub.Language = l
				}
				sub.Title = streamTitle(stream.Tags)
				result.EmbeddedSubs = append(result.EmbeddedSubs, sub)
			}
		}
	}

	if result.AVDurationSecs <= 0 {
		result.AVDurationSecs = result.DurationSecs
	}

	// Parse chapters
	for i, ch := range probeData.Chapters {
		c := Chapter{ID: ch.ID}
		if title, ok := ch.Tags["title"]; ok && title != "" {
			c.Title = title
		} else {
			c.Title = fmt.Sprintf("Chapter %d", i+1)
		}
		fmt.Sscanf(ch.StartTime, "%f", &c.StartSecs)
		fmt.Sscanf(ch.EndTime, "%f", &c.EndSecs)
		result.Chapters = append(result.Chapters, c)
	}

	// Pre-compute whether transcoding is needed
	result.NeedsTranscode = needsTranscode(result)

	return result, nil
}

// streamTitle returns a stream's human title from its tags, "" when it has none.
//
// MKV carries it as "title". An MP4 keeps it in one of two places depending on the muxer:
// the track's udta "name" box (ffprobe: "name"; newer ffmpeg) or only the media handler
// name ("handler_name"; the ffmpeg 6.1 bundled on the NAS drops "title" and keeps the
// handler name, TASK-1073), so that is the last resort. Muxers fill handler_name with a
// generic label when nothing was set ("SubtitleHandler", "SoundHandler", "Apple Sound
// Media Handler", "Core Media Audio", ...); those are not titles and are skipped.
func streamTitle(tags map[string]string) string {
	for _, key := range []string{"title", "name"} {
		if v := strings.TrimSpace(tags[key]); v != "" {
			return v
		}
	}
	h := strings.TrimSpace(tags["handler_name"])
	if lower := strings.ToLower(h); strings.HasSuffix(lower, "handler") || strings.HasPrefix(lower, "core media") {
		return ""
	}
	return h
}

// streamDurationSecs reads one stream's own duration: ffprobe's "duration" field when it
// has one (MP4), else the "DURATION" statistics tag that MKV muxers write as
// "HH:MM:SS.fffffffff" (a language suffix, "DURATION-eng", is also seen). 0 when neither
// is present or parseable.
func streamDurationSecs(field string, tags map[string]string) float64 {
	var secs float64
	if field != "" {
		if _, err := fmt.Sscanf(field, "%f", &secs); err == nil && secs > 0 {
			return secs
		}
	}
	for k, v := range tags {
		if !strings.HasPrefix(strings.ToUpper(k), "DURATION") {
			continue
		}
		var h, m int
		var s float64
		if _, err := fmt.Sscanf(v, "%d:%d:%f", &h, &m, &s); err == nil {
			if d := float64(h)*3600 + float64(m)*60 + s; d > secs {
				secs = d
			}
		}
	}
	return secs
}

// ProbeQuick performs a quick probe using file extension heuristics.
// This is useful when ffprobe is not available or for quick decisions.
func ProbeQuick(path string) *ProbeResult {
	ext := strings.ToLower(filepath.Ext(path))
	result := &ProbeResult{}

	// Infer container from extension
	switch ext {
	case ".mp4", ".m4v":
		result.Container = "mp4"
		result.VideoCodec = "h264" // Assume H.264 for MP4
		result.AudioCodec = "aac"  // Assume AAC for MP4
	case ".mov":
		result.Container = "mov"
		result.VideoCodec = "h264"
		result.AudioCodec = "aac"
	case ".mkv":
		result.Container = "mkv"
		result.VideoCodec = "h264" // Could be anything
		result.AudioCodec = "unknown"
	case ".webm":
		result.Container = "webm"
		result.VideoCodec = "vp9"
		result.AudioCodec = "opus"
	case ".avi":
		result.Container = "avi"
		result.VideoCodec = "unknown"
		result.AudioCodec = "unknown"
	case ".ts":
		result.Container = "ts"
		result.VideoCodec = "h264"
		result.AudioCodec = "aac"
	default:
		result.Container = strings.TrimPrefix(ext, ".")
	}

	// One rule (Rule 9): the same decision Probe() applies to a real probe. The per-extension
	// flags this replaced left .ts false even though "ts" is not a direct-play container.
	result.NeedsTranscode = needsTranscode(result)
	return result
}

// normalizeContainer standardizes container format names.
func normalizeContainer(format string) string {
	// FFprobe may return multiple formats like "mov,mp4,m4a,3gp,3g2,mj2"
	formats := strings.Split(format, ",")
	first := strings.TrimSpace(formats[0])

	switch first {
	case "matroska":
		return "mkv"
	case "mov":
		return "mov"
	case "mp4":
		return "mp4"
	case "webm":
		return "webm"
	case "avi":
		return "avi"
	case "mpegts":
		return "ts"
	default:
		return first
	}
}

// containerForFile is the container name the playback decision sees for a probed file.
//
// ffprobe names a 3GPP file "mov,mp4,m4a,3gp,3g2,mj2" (one demuxer serves the whole
// ISO-BMFF family) and normalizeContainer keeps the first word, "mov". That is a
// DirectPlay container, so a .3gp carrying H.264+AAC would be streamed as-is under a
// .3gp name. The player is not promised to open that, so 3GPP files are named for what
// they are and take the repackaging path (TASK-990). Adobe's .f4v is the same family
// (ISO-BMFF under a different name) and gets the same treatment (TASK-1002).
func containerForFile(formatName, path string) string {
	switch strings.ToLower(filepath.Ext(path)) {
	case ".3gp", ".3g2":
		return "3gp"
	case ".f4v":
		return "f4v"
	}
	return normalizeContainer(formatName)
}

// normalizeVideoCodec standardizes video codec names.
func normalizeVideoCodec(codec string) string {
	codec = strings.ToLower(codec)
	switch codec {
	case "h264", "avc", "avc1":
		return "h264"
	case "h265", "hevc", "hev1":
		return "hevc"
	case "vp9", "vp09":
		return "vp9"
	case "av1", "av01":
		return "av1"
	case "mpeg4", "mp4v":
		return "mpeg4"
	case "mpeg2video":
		return "mpeg2"
	default:
		return codec
	}
}

// normalizeAudioCodec standardizes audio codec names.
func normalizeAudioCodec(codec string) string {
	codec = strings.ToLower(codec)
	switch codec {
	case "aac", "mp4a":
		return "aac"
	case "ac3", "a52":
		return "ac3"
	case "eac3", "ec3":
		return "eac3"
	case "dts", "dca":
		return "dts"
	case "flac":
		return "flac"
	case "opus":
		return "opus"
	case "mp3", "mp3float":
		return "mp3"
	case "vorbis":
		return "vorbis"
	case "pcm_s16le", "pcm_s24le", "pcm_s32le":
		return "pcm"
	default:
		return codec
	}
}

// needsTranscode determines if a file needs transcoding for Apple device playback.
func needsTranscode(result *ProbeResult) bool {
	// Delegate to the single decision function rather than re-deriving compatibility here.
	//
	// This used to be a hand-rolled copy of the same container/video/audio checks, and the
	// duplication had teeth: the hev1 fix was added to DecidePlayback* but the SCANNER
	// writes items.needs_transcode from THIS function, so every hev1 file stayed marked
	// DirectPlay and kept rendering as a black screen with audio on Apple TV. Two places
	// deciding the same thing means a fix to one is silently absent from the other.
	return DecidePlaybackWithTag(
		result.VideoCodec, result.AudioCodec, result.Container, result.VideoCodecTag,
	) != DirectPlay
}

// ExtractEmbeddedSubtitle extracts one text subtitle stream from a container to a
// .srt file at destPath using ffmpeg. Returns an error if ffmpeg fails. The output
// is SRT (universally convertible by the existing HLS WebVTT pipeline). Caller is
// responsible for choosing a stable destPath (e.g. in a per-item cache dir) and for
// not re-extracting when the file already exists.
func ExtractEmbeddedSubtitle(ctx context.Context, ffmpegPath, videoPath string, streamIndex int, destPath string) error {
	if ffmpegPath == "" {
		return fmt.Errorf("ffmpeg not found")
	}
	if err := os.MkdirAll(filepath.Dir(destPath), 0o755); err != nil {
		return fmt.Errorf("create subtitle cache dir: %w", err)
	}
	ctx, cancel := context.WithTimeout(ctx, 60*time.Second)
	defer cancel()

	// -map 0:<index> selects the specific subtitle stream; -c:s srt transcodes
	// ass/mov_text/etc to SubRip. -y overwrites a stale partial file.
	cmd := exec.CommandContext(ctx, ffmpegPath,
		"-v", "error",
		"-y",
		"-i", videoPath,
		"-map", fmt.Sprintf("0:%d", streamIndex),
		"-c:s", "srt",
		destPath,
	)
	if out, err := cmd.CombinedOutput(); err != nil {
		// Clean up any partial output so a later run retries cleanly.
		_ = os.Remove(destPath)
		return fmt.Errorf("ffmpeg subtitle extract (stream %d): %w: %s", streamIndex, err, strings.TrimSpace(string(out)))
	}
	return nil
}

// SubtitleExtraction names one text subtitle stream to pull out and where to put it.
type SubtitleExtraction struct {
	StreamIndex int
	DestPath    string
}

// ExtractEmbeddedSubtitles extracts every requested text subtitle stream from one
// container in a SINGLE ffmpeg pass (one input read, one -map/output pair per stream).
// ExtractEmbeddedSubtitle reads the whole file once per stream, so an MKV with 15 ASS
// tracks cost 15 full reads over the NAS; this costs one.
//
// Each output is written as "<DestPath>.part" and renamed to DestPath only after ffmpeg
// exits cleanly, so a reader that lists the cache dir mid-pass never sees a truncated
// .srt. On any failure every .part and any already-renamed output is removed and the
// error returned (the caller may fall back to per-stream extraction). Callers own the
// timeout via ctx; this adds none, because the right ceiling depends on file size.
func ExtractEmbeddedSubtitles(ctx context.Context, ffmpegPath, videoPath string, streams []SubtitleExtraction) error {
	if ffmpegPath == "" {
		return fmt.Errorf("ffmpeg not found")
	}
	if len(streams) == 0 {
		return nil
	}
	for _, st := range streams {
		if err := os.MkdirAll(filepath.Dir(st.DestPath), 0o755); err != nil {
			return fmt.Errorf("create subtitle cache dir: %w", err)
		}
	}

	args := []string{"-v", "error", "-y", "-nostdin", "-i", videoPath}
	for _, st := range streams {
		// -f srt is explicit because the ".part" suffix gives ffmpeg nothing to infer from.
		args = append(args, "-map", fmt.Sprintf("0:%d", st.StreamIndex), "-c:s", "srt", "-f", "srt", st.DestPath+".part")
	}
	cleanup := func() {
		for _, st := range streams {
			_ = os.Remove(st.DestPath + ".part")
		}
	}
	if out, err := exec.CommandContext(ctx, ffmpegPath, args...).CombinedOutput(); err != nil {
		cleanup()
		return fmt.Errorf("ffmpeg subtitle extract (%d streams): %w: %s", len(streams), err, strings.TrimSpace(string(out)))
	}
	for i, st := range streams {
		if err := os.Rename(st.DestPath+".part", st.DestPath); err != nil {
			cleanup()
			for _, done := range streams[:i] {
				_ = os.Remove(done.DestPath)
			}
			return fmt.Errorf("publish extracted subtitle stream %d: %w", st.StreamIndex, err)
		}
	}
	return nil
}
