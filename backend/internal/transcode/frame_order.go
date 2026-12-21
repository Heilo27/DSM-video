package transcode

import (
	"context"
	"fmt"
	"os/exec"
	"strconv"
	"strings"
	"time"
)

const (
	frameOrderSample      = 72
	frameOrderMaxBackward = 2
)

func (p *Prober) CheckFrameOrder(ctx context.Context, path string, probe *ProbeResult) error {
	if probe == nil || probe.ReorderDepth == 0 || (probe.Container != "mp4" && probe.Container != "mov") {
		return nil
	}
	ctx, cancel := context.WithTimeout(ctx, 30*time.Second)
	defer cancel()
	out, err := exec.CommandContext(ctx, p.FFprobePath, "-v", "error",
		"-select_streams", "v:0", "-read_intervals", fmt.Sprintf("%%+#%d", frameOrderSample),
		"-show_entries", "frame=pts", "-of", "csv=p=0", path).Output()
	if err != nil {
		return fmt.Errorf("frame order: %w", err)
	}
	if backwardSteps(string(out)) > frameOrderMaxBackward {
		probe.FramesOutOfOrder = true
		probe.NeedsTranscode = true
	}
	return nil
}

func backwardSteps(framePTS string) int {
	steps, last, seen := 0, int64(0), false
	for _, field := range strings.Fields(framePTS) {
		pts, err := strconv.ParseInt(strings.Trim(field, ","), 10, 64)
		if err != nil {
			continue
		}
		if seen && pts < last {
			steps++
		}
		last, seen = pts, true
	}
	return steps
}
