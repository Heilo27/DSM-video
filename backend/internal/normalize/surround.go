package normalize

import (
	"fmt"

	"dsvideo/backend/internal/transcode"
)

func surroundArgs(pr *transcode.ProbeResult) []string {
	var args []string
	for i, t := range pr.AudioStreams {
		args = append(args, transcode.SurroundArgs(i, t.Channels)...)
	}
	return args
}

func lostSurround(src, out []transcode.AudioStream) error {
	for i := range src {
		if want, got := transcode.EncodedChannels(src[i].Channels), out[i].Channels; want > 2 && got < want {
			return fmt.Errorf("output audio track %d has %d channels, want %d", i+1, got, want)
		}
	}
	return nil
}
