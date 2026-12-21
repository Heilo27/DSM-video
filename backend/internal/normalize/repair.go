package normalize

import "strings"

const rebuildFrameTimes = "dts2pts,setts=pts=PTS-STARTPTS:dts=DTS-STARTPTS"

func repairArgs(src, tmp, videoTag string, textSubs []int, trackArgs []string) []string {
	out := []string{"-nostdin", "-y", "-i", src, "-map", "0:v:0", "-map", "0:a?"}
	out = append(out, subtitleMapArgs(textSubs)...)
	out = append(out, "-c:v", "copy", "-c:a", "copy")
	if strings.EqualFold(videoTag, "hev1") {
		out = append(out, "-tag:v", "hvc1")
	}
	out = append(out, "-bsf:v", rebuildFrameTimes, "-movflags", "+faststart")
	out = append(out, trackArgs...)
	return append(out, tmp)
}
