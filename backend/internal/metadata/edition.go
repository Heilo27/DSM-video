package metadata

import (
	"regexp"
	"strings"
)

const TVEdit = "TV Edit"

var tvEditMarker = regexp.MustCompile(`(?i)(?:^|[\s._\-\[({]+)(?:edition-)?TV[\s._-]?Edits?(?:[\s._\-\])}]+|$)`)

func SplitEdition(name string) (base, edition string) {
	loc := tvEditMarker.FindStringIndex(name)
	if loc == nil {
		return name, ""
	}
	return strings.TrimSpace(name[:loc[0]] + " " + name[loc[1]:]), TVEdit
}

func LabelEdition(title, edition string) string {
	if title == "" || edition == "" {
		return title
	}
	base, _ := SplitEdition(title)
	return base + " (" + edition + ")"
}
