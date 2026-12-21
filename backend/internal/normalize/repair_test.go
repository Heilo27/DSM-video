package normalize

import (
	"context"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"dsvideo/backend/internal/transcode"
)

func film(t *testing.T, ffmpeg, encoder string, shuffled bool) string {
	t.Helper()
	dir := t.TempDir()
	good, out := filepath.Join(dir, "good.mp4"), filepath.Join(dir, "film.mp4")
	run := func(args ...string) {
		if b, err := exec.Command(ffmpeg, append([]string{"-nostdin", "-y", "-v", "error"}, args...)...).CombinedOutput(); err != nil {
			t.Skipf("cannot build the %s fixture: %v\n%s", encoder, err, b)
		}
	}
	run("-f", "lavfi", "-i", "testsrc2=size=320x240:rate=24:duration=6", "-f", "lavfi", "-i", "sine=duration=6",
		"-c:v", encoder, "-bf", "3", "-pix_fmt", "yuv420p", "-filter:a", "aformat=channel_layouts=5.1", "-c:a", "aac", good)
	if !shuffled {
		return good
	}
	run("-i", good, "-c", "copy", "-bsf:v", "setts=pts=DTS", out)
	return out
}

func checked(t *testing.T, ffprobe, path string) *transcode.ProbeResult {
	t.Helper()
	p := transcode.NewProber(ffprobe)
	pr, err := p.Probe(context.Background(), path)
	if err != nil {
		t.Fatal(err)
	}
	if err := p.CheckFrameOrder(context.Background(), path, pr); err != nil {
		t.Fatal(err)
	}
	return pr
}

func TestAFilmWithShuffledFramesIsFoundAndRepaired(t *testing.T) {
	ffmpeg, ffprobe := ffmpegOrSkip(t), ffprobeOrSkip(t)
	for _, encoder := range []string{"libx264", "libx265"} {
		t.Run(encoder, func(t *testing.T) {
			if pr := checked(t, ffprobe, film(t, ffmpeg, encoder, false)); pr.FramesOutOfOrder || pr.NeedsTranscode && encoder == "libx264" {
				t.Fatal("a healthy film was reported as faulty")
			}
			src := film(t, ffmpeg, encoder, true)
			pr := checked(t, ffprobe, src)
			if !pr.FramesOutOfOrder || !pr.NeedsTranscode {
				t.Fatal("the shuffled film was not found")
			}
			if a := Decide(pr, ".mp4"); a != ActionRepair {
				t.Fatalf("Decide = %s, want repair", a)
			}
			out, err := Convert(context.Background(), ffmpeg, ffprobe, src, ActionRepair, 1080)
			if err != nil {
				t.Fatal(err)
			}
			got := checked(t, ffprobe, out)
			if got.FramesOutOfOrder || got.NeedsTranscode {
				t.Error("the repaired film still has the fault or needs conversion")
			}
			if got.VideoCodec != pr.VideoCodec || got.AudioStreams[0].Channels != 6 {
				t.Errorf("the repair changed the picture or the sound: %+v", got)
			}
			start, err := exec.Command(ffprobe, "-v", "error", "-show_entries", "stream=start_time", "-of", "csv=p=0", out).Output()
			if err != nil {
				t.Fatal(err)
			}
			for _, s := range strings.Fields(string(start)) {
				if !strings.HasPrefix(s, "0.0000") {
					t.Errorf("picture and sound do not start together: %q", start)
				}
			}
		})
	}
}

func TestTheWorkerReplacesAShuffledFilmInPlace(t *testing.T) {
	ffmpeg, ffprobe := ffmpegOrSkip(t), ffprobeOrSkip(t)
	src := film(t, ffmpeg, "libx264", true)
	backup, updated := t.TempDir(), ""
	w := NewNormalizeWorker(ffmpeg, ffprobe, backup, 1080, transcode.NewFFmpegLimiter(1), func() bool { return true },
		func(_, path string) { updated = path })
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()
	w.process(ctx, queueItem{itemID: "film", path: src, mediaRoot: filepath.Dir(src)})
	if updated != src || checked(t, ffprobe, src).FramesOutOfOrder {
		t.Errorf("the film at %s was not repaired (updated %q, skipped %v)", src, updated, w.PermaFailed())
	}
	if !checked(t, ffprobe, filepath.Join(backup, filepath.Base(src))).FramesOutOfOrder {
		t.Error("the backup is not the original file")
	}
}

func TestAConversionWithShuffledFramesIsRejected(t *testing.T) {
	ffmpeg, ffprobe := ffmpegOrSkip(t), ffprobeOrSkip(t)
	src, bad := film(t, ffmpeg, "libx264", false), film(t, ffmpeg, "libx264", true)
	_, err := Convert(context.Background(), fakeFFmpeg(t, bad), ffprobe, src, ActionRemux, 1080)
	if err == nil || !strings.Contains(err.Error(), "wrong order") {
		t.Errorf("Convert accepted a shuffled result: %v", err)
	}
}
