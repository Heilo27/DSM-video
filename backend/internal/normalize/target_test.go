package normalize

import (
	"context"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"testing"

	"dsvideo/backend/internal/transcode"
)

func makeVideo(t *testing.T, ffmpeg, path string, seconds int, audio string) {
	t.Helper()
	out, err := exec.Command(ffmpeg, "-nostdin", "-y", "-loglevel", "error",
		"-f", "lavfi", "-i", fmt.Sprintf("testsrc=size=160x120:rate=10:duration=%d", seconds),
		"-f", "lavfi", "-i", fmt.Sprintf("sine=frequency=440:duration=%d", seconds),
		"-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", "yuv420p", "-c:a", audio, path).CombinedOutput()
	if err != nil {
		t.Fatalf("fixture %s: %v\n%s", path, err, out)
	}
}

func processOne(t *testing.T, existingSeconds int) (dir string, skips map[string]Skip, converted string) {
	t.Helper()
	ffmpeg, err := exec.LookPath("ffmpeg")
	if err != nil {
		t.Skip("ffmpeg not installed")
	}
	ffprobe, err := exec.LookPath("ffprobe")
	if err != nil {
		t.Skip("ffprobe not installed")
	}
	dir = t.TempDir()
	src := filepath.Join(dir, "Film (2026).mkv")
	makeVideo(t, ffmpeg, src, 20, "ac3")
	if existingSeconds > 0 {
		makeVideo(t, ffmpeg, filepath.Join(dir, "Film (2026).mp4"), existingSeconds, "aac")
	}
	w := NewNormalizeWorker(ffmpeg, ffprobe, t.TempDir(), 1080, transcode.NewFFmpegLimiter(1),
		func() bool { return true }, func(_, path string) { converted = path })
	w.process(context.Background(), queueItem{itemID: "film", path: src, mediaRoot: dir})
	return dir, w.PermaFailed(), converted
}

func TestADifferentVersionIsConvertedUnderASecondName(t *testing.T) {
	dir, skips, converted := processOne(t, 10)
	want := filepath.Join(dir, "Film (2026) (2).mp4")
	if converted != want {
		t.Fatalf("converted to %q, want %q (skips %v)", converted, want, skips)
	}
	for _, name := range []string{"Film (2026).mp4", "Film (2026) (2).mp4"} {
		if _, err := os.Stat(filepath.Join(dir, name)); err != nil {
			t.Error(err)
		}
	}
	if _, err := os.Stat(filepath.Join(dir, "Film (2026).mkv")); !os.IsNotExist(err) {
		t.Errorf("the source must be in the backup folder: %v", err)
	}
}

func TestATrueDuplicateIsLeftAloneAndReported(t *testing.T) {
	dir, skips, converted := processOne(t, 20)
	if converted != "" || skips["film"].Code != SkipDuplicate {
		t.Fatalf("converted %q, skips %v", converted, skips)
	}
	if entries, _ := os.ReadDir(dir); len(entries) != 2 {
		t.Fatalf("files changed: %v", entries)
	}
}

func TestAFreeNameIsUsedAsBefore(t *testing.T) {
	dir, _, converted := processOne(t, 0)
	if converted != filepath.Join(dir, "Film (2026).mp4") {
		t.Fatalf("converted to %q", converted)
	}
}
