package transcode

import (
	"context"
	"math"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"
)

func TestRemuxFromAMidpointStartsPictureAndSoundTogether(t *testing.T) {
	ffmpeg, err := exec.LookPath("ffmpeg")
	if err != nil {
		t.Skip("ffmpeg not installed")
	}
	ffprobe, err := exec.LookPath("ffprobe")
	if err != nil {
		t.Skip("ffprobe not installed")
	}
	src := filepath.Join(t.TempDir(), "film.mkv")
	if out, err := exec.Command(ffmpeg, "-nostdin", "-y", "-loglevel", "error",
		"-f", "lavfi", "-i", "testsrc=size=160x120:rate=24:duration=60",
		"-f", "lavfi", "-i", "sine=frequency=440:duration=60",
		"-c:v", "libx264", "-preset", "ultrafast", "-g", "200", "-keyint_min", "200", "-sc_threshold", "0",
		"-c:a", "ac3", src).CombinedOutput(); err != nil {
		t.Fatalf("fixture: %v\n%s", err, out)
	}
	cfg := DefaultHLSConfig()
	cfg.TempDir = t.TempDir()
	cfg.FFmpegPath = ffmpeg
	cfg.HWAccel = "off"
	g := NewHLSGenerator(cfg)
	stopSessionsOnCleanup(t, g)

	session, err := g.StartSession(context.Background(), "mid", src, RemuxOnly, 0, nil, 30.5, "owner")
	if err != nil {
		t.Fatal(err)
	}
	if math.Abs(session.StartSeconds-25) > 0.01 {
		t.Fatalf("StartSeconds = %v, want the keyframe at 25", session.StartSeconds)
	}
	select {
	case <-session.done:
	case <-time.After(60 * time.Second):
		t.Fatal("transcode did not finish")
	}
	first := func(stream string) float64 {
		out, err := exec.Command(ffprobe, "-v", "error", "-select_streams", stream,
			"-show_entries", "packet=pts_time", "-of", "csv=p=0",
			filepath.Join(session.OutputDir, "master.m3u8")).Output()
		if err != nil {
			t.Fatal(err)
		}
		line, _, _ := strings.Cut(strings.TrimSpace(string(out)), "\n")
		v, err := strconv.ParseFloat(strings.Trim(line, ","), 64)
		if err != nil {
			t.Fatalf("%s first pts %q: %v", stream, line, err)
		}
		return v
	}
	if v, a := first("v:0"), first("a:0"); math.Abs(v-a) > 0.1 {
		t.Fatalf("picture starts at %.3f and sound at %.3f", v, a)
	}
}
