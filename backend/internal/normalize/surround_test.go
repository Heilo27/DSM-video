package normalize

import (
	"context"
	"os/exec"
	"path/filepath"
	"testing"

	"dsvideo/backend/internal/transcode"
)

func TestConvertKeepsSurroundSound(t *testing.T) {
	ffmpeg := ffmpegOrSkip(t)
	ffprobe := ffprobeOrSkip(t)
	src := filepath.Join(t.TempDir(), "surround.mkv")
	if out, err := exec.Command(ffmpeg, "-nostdin", "-y", "-v", "error",
		"-f", "lavfi", "-i", "testsrc=size=320x240:rate=24:duration=3",
		"-f", "lavfi", "-i", "sine=frequency=440:duration=3",
		"-map", "0:v", "-map", "1:a", "-map", "1:a", "-map", "1:a",
		"-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", "yuv420p",
		"-filter:a:0", "aformat=channel_layouts=stereo", "-c:a:0", "ac3",
		"-filter:a:1", "aformat=channel_layouts=5.1(side)", "-c:a:1", "eac3",
		"-filter:a:2", "aformat=channel_layouts=7.1", "-c:a:2", "flac",
		src).CombinedOutput(); err != nil {
		t.Fatalf("build fixture: %v\n%s", err, out)
	}
	for _, action := range []Action{ActionRemux, ActionEncode} {
		out, err := Convert(context.Background(), ffmpeg, ffprobe, src, action, 1080)
		if err != nil {
			t.Fatalf("%s: %v", action, err)
		}
		pr, err := transcode.NewProber(ffprobe).Probe(context.Background(), out)
		if err != nil {
			t.Fatal(err)
		}
		for i, want := range []int{2, 6, 6} {
			if got := pr.AudioStreams[i].Channels; got != want {
				t.Errorf("%s: track %d has %d channels, want %d", action, i+1, got, want)
			}
		}
	}
}

func TestAConversionThatLosesSurroundIsRejected(t *testing.T) {
	surround := []transcode.AudioStream{{Channels: 6}}
	if lostSurround(surround, []transcode.AudioStream{{Channels: 2}}) == nil {
		t.Error("a stereo copy of a 5.1 track passed the check")
	}
	if err := lostSurround(surround, surround); err != nil {
		t.Error(err)
	}
	if err := lostSurround([]transcode.AudioStream{{Channels: 1}}, []transcode.AudioStream{{Channels: 2}}); err != nil {
		t.Error(err)
	}
}
