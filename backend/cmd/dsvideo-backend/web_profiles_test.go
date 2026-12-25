package main

import (
	"net/http"
	"os"
	"regexp"
	"strings"
	"testing"
)

func TestWebSearchFollowsTheChosenProfile(t *testing.T) {
	e := newQAEnv(t)
	e.pcMovie("Die Hard", sp("R"), 1)
	owner, kid := e.pcFamily()
	for _, c := range []struct {
		profile string
		want    int
	}{{owner, 1}, {kid, 0}, {"", 0}} {
		r := e.do(qaAlice, http.MethodGet, "/search?q=die", "", c.profile)
		wantOK(t, r, http.StatusOK)
		if got := r.num("total"); got != c.want {
			t.Errorf("search as profile %q found %d titles, want %d", c.profile, got, c.want)
		}
	}
}

func TestWebEveryAuthenticatedRequestNamesTheProfile(t *testing.T) {
	page := webPage(t)
	headers := jsFunctionBody(t, page, "authHeaders")
	if !strings.Contains(headers, "'"+profileHeader+"'") {
		t.Errorf("authHeaders does not send %s", profileHeader)
	}
	if n := len(regexp.MustCompile(`'Authorization'\s*:`).FindAllString(page, -1)); n != 1 {
		t.Errorf("the page builds the Authorization header in %d places, want only authHeaders", n)
	}
	for _, fn := range []string{"api", "_loadAuthedImage", "submitProfilePin"} {
		if !strings.Contains(jsFunctionBody(t, page, fn), "authHeaders()") {
			t.Errorf("%s does not use authHeaders", fn)
		}
	}
}

func TestWebProfileWithAPINIsCheckedByTheServer(t *testing.T) {
	page := webPage(t)
	choose := jsFunctionBody(t, page, "chooseProfile")
	if !strings.Contains(choose, "if (!profile.hasPin) { activateProfile(profile); return; }") {
		t.Error("chooseProfile must open a profile without a check only when it has no PIN")
	}
	submit := jsFunctionBody(t, page, "submitProfilePin")
	if !strings.Contains(submit, "/pin/verify") || !strings.Contains(submit, "response.ok && data.ok === true") {
		t.Error("submitProfilePin must open the profile only after the server accepts the PIN")
	}
}

func TestWebHasASentenceForEveryPINAnswer(t *testing.T) {
	page := webPage(t)
	src, err := os.ReadFile("profiles.go")
	if err != nil {
		t.Fatal(err)
	}
	body := string(src)
	for _, code := range []string{"pin_incorrect", "pin_locked", "invalid_pin_format", "unknown_profile"} {
		if !strings.Contains(body, `"`+code+`"`) {
			t.Errorf("the server no longer answers %s", code)
		}
		if !regexp.MustCompile(`(?m)^\s+` + code + `: \(`).MatchString(page) {
			t.Errorf("the page has no sentence for %s", code)
		}
	}
}

func TestWebSignOutForgetsTheProfile(t *testing.T) {
	if !strings.Contains(jsFunctionBody(t, webPage(t), "logout"), "setProfile('')") {
		t.Error("signing out keeps the profile of the previous account")
	}
}
