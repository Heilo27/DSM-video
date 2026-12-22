package main

import "testing"

func newWebHEVCWorld(t *testing.T, tag string) *playbackAudioWorld {
	t.Helper()
	w := newPlaybackAudioWorld(t, "film.mp4", "mov,mp4,m4a,3gp,3g2,mj2", "hevc", "aac", "mov",
		`{"index":0,"codec_type":"video","codec_name":"hevc","codec_tag_string":"`+tag+`","width":1920,"height":1080}`,
		probeAudioEngAACDefault)
	if _, err := w.s.db.Exec(`UPDATE items SET video_codec_tag = ? WHERE id = ?`, tag, w.itemI); err != nil {
		t.Fatal(err)
	}
	return w
}

func TestWebHEVC_BrowserThatPlaysHEVCGetsTheFile(t *testing.T) {
	resp := newWebHEVCWorld(t, "hvc1").playback(t, "?client=web&hevc=1")
	if resp["kind"] != "direct" || resp["transcoding"] == true {
		t.Fatalf("kind %v transcoding %v, want direct play of the file", resp["kind"], resp["transcoding"])
	}
}

func TestWebHEVC_BrowserWithoutHEVCGetsAConversion(t *testing.T) {
	resp := newWebHEVCWorld(t, "hvc1").playback(t, "?client=web")
	if resp["kind"] != "hls" {
		t.Fatalf("kind %v, want hls", resp["kind"])
	}
}

func TestWebHEVC_Hev1TagIsNeverSentToABrowser(t *testing.T) {
	resp := newWebHEVCWorld(t, "hev1").playback(t, "?client=web&hevc=1")
	if resp["kind"] != "hls" {
		t.Fatalf("kind %v, want hls", resp["kind"])
	}
}

func TestWebHEVC_ConversionStartsAtTheRequestedPoint(t *testing.T) {
	resp := newWebHEVCWorld(t, "hvc1").playback(t, "?client=web&start=30")
	if resp["kind"] != "hls" || resp["startSeconds"] == float64(0) {
		t.Fatalf("kind %v startSeconds %v, want hls from near 30", resp["kind"], resp["startSeconds"])
	}
}
