package transcode

import (
	"strings"
	"testing"
)

func TestLiveConversionKeepsSurroundSound(t *testing.T) {
	g := NewHLSGenerator(HLSConfig{TempDir: t.TempDir(), AudioBitrate: "192k", HWAccel: "off"})
	one := []AudioStream{{Index: 1, Codec: "eac3", Channels: 6}}
	args := g.buildFFmpegArgs(&HLSSession{Mode: RemuxOnly, OutputDir: t.TempDir(), AudioTracks: one})
	if countPair(args, "-ac:a:0", "6") != 1 || countPair(args, "-b:a:0", "384k") != 1 {
		t.Errorf("one 5.1 track lost its channels: %q", args)
	}
	two := []AudioStream{{Index: 1, Codec: "ac3", Channels: 2}, {Index: 2, Codec: "truehd", Channels: 8}}
	args = g.buildFFmpegArgs(&HLSSession{Mode: RemuxOnly, OutputDir: t.TempDir(), AudioTracks: two})
	if countPair(args, "-ac:a:1", "6") != 1 || countPair(args, "-ac:a:0", "6") != 0 {
		t.Errorf("only the surround track should be 5.1: %q", args)
	}
	if m := buildRenditionMaster(two, 0); !strings.Contains(m, `CHANNELS="6"`) || !strings.Contains(m, `CHANNELS="2"`) {
		t.Errorf("the playlist does not state the real channels:\n%s", m)
	}
}
