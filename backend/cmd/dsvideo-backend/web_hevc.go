package main

func webBrowserPlaysHEVCFile(browserPlaysHEVC bool, videoCodec, codecTag string) bool {
	return browserPlaysHEVC && videoCodec == "hevc" && codecTag == "hvc1"
}
