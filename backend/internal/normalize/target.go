package normalize

import (
	"context"
	"fmt"
	"math"
	"path/filepath"
	"strings"
	"time"

	"dsvideo/backend/internal/transcode"
)

const (
	SkipDuplicate        = "duplicate"
	SkipPictureSubtitles = "picture_subtitles"
	SkipUnreadable       = "unreadable"
	SkipCheckFailed      = "check_failed"
	SkipNoFreeName       = "no_free_name"
)

type Skip struct {
	Code   string `json:"code"`
	Reason string `json:"reason"`
}

const (
	sameLengthSeconds = 2.0
	maxVersionNames   = 9
)

func versionPath(src string, n int) string {
	base := TargetOutputPath(src)
	if n < 2 {
		return base
	}
	return fmt.Sprintf("%s (%d).mp4", strings.TrimSuffix(base, filepath.Ext(base)), n)
}

func (w *NormalizeWorker) chooseTarget(ctx context.Context, prober *transcode.Prober, source *transcode.ProbeResult, src string) (target, duplicate string) {
	for n := 1; n <= maxVersionNames; n++ {
		candidate := versionPath(src, n)
		if !wouldClobber(src, candidate) {
			return candidate, ""
		}
		pctx, cancel := context.WithTimeout(ctx, 30*time.Second)
		existing, err := prober.Probe(pctx, candidate)
		cancel()
		if err == nil && sameVersion(source, existing) {
			return "", candidate
		}
	}
	return "", ""
}

func sameVersion(a, b *transcode.ProbeResult) bool {
	return math.Abs(a.AVDurationSecs-b.AVDurationSecs) <= sameLengthSeconds &&
		a.Height == b.Height && len(a.AudioStreams) == len(b.AudioStreams)
}
