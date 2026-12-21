package transcode

import "fmt"

const (
	surroundChannels = 6
	surroundBitrate  = "384k"
)

func EncodedChannels(source int) int {
	if source > 2 {
		return surroundChannels
	}
	return 2
}

func SurroundArgs(track, sourceChannels int) []string {
	if EncodedChannels(sourceChannels) == 2 {
		return nil
	}
	return []string{
		fmt.Sprintf("-b:a:%d", track), surroundBitrate,
		fmt.Sprintf("-ac:a:%d", track), fmt.Sprintf("%d", surroundChannels),
	}
}
