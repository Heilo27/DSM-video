package transcode

import (
	"context"
	"fmt"
	"math"
	"os/exec"
	"strconv"
	"strings"
)

func (p *Prober) KeyframeAtOrBefore(ctx context.Context, path string, seconds float64) (float64, error) {
	out, err := exec.CommandContext(ctx, p.FFprobePath,
		"-v", "error",
		"-select_streams", "v:0",
		"-read_intervals", fmt.Sprintf("%.3f%%+#1", seconds),
		"-show_entries", "packet=pts_time",
		"-of", "csv=p=0",
		path,
	).Output()
	if err != nil {
		return 0, fmt.Errorf("ffprobe keyframe: %w", err)
	}
	line, _, _ := strings.Cut(strings.TrimSpace(string(out)), "\n")
	at, err := strconv.ParseFloat(strings.Trim(strings.TrimSpace(line), ","), 64)
	if err != nil {
		return 0, fmt.Errorf("ffprobe keyframe %q: %w", line, err)
	}
	if math.IsNaN(at) || at < 0 || at > seconds {
		return 0, fmt.Errorf("keyframe %.3f is not at or before %.3f", at, seconds)
	}
	return math.Ceil(at*1000) / 1000, nil
}
