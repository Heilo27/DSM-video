package main

import (
	"context"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
)

func TestMetadataFixIsForTheAdministratorWhenOneIsKnown(t *testing.T) {
	cases := []struct {
		name, configured, owner, caller string
		want                            int
	}{
		{"no administrator known", "", "", "alice", http.StatusOK},
		{"configured administrator", "ryan", "", "Ryan", http.StatusOK},
		{"another account", "ryan", "", "alice", http.StatusForbidden},
		{"recorded owner", "", "ryan", "ryan", http.StatusOK},
		{"not the recorded owner", "", "ryan", "alice", http.StatusForbidden},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			s, db := newProfilesTestServer(t)
			s.cfg.AdminUser = c.configured
			if c.owner != "" {
				if _, err := db.Exec(`INSERT INTO settings(key, user_id, value, updated_at) VALUES('owner_username','',?,'2026-01-01T00:00:00Z')`, c.owner); err != nil {
					t.Fatal(err)
				}
			}
			h := s.requireMetadataAdmin(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(http.StatusOK) }))
			r := httptest.NewRequest(http.MethodPost, "/", nil)
			r = r.WithContext(context.WithValue(r.Context(), userKey, authedUser{ID: c.caller, Username: c.caller}))
			w := httptest.NewRecorder()
			h.ServeHTTP(w, r)
			if w.Code != c.want {
				t.Fatalf("status %d, want %d: %s", w.Code, c.want, w.Body.String())
			}
			if c.want == http.StatusForbidden && !strings.Contains(w.Body.String(), "admin_required") {
				t.Fatalf("body %s", w.Body.String())
			}
		})
	}
}

func TestEveryMetadataFixRouteAsksForTheAdministrator(t *testing.T) {
	raw, err := os.ReadFile("main.go")
	if err != nil {
		t.Fatal(err)
	}
	src := string(raw)
	for _, route := range []string{
		`Get("/items/{id}/tmdb-search"`, `Post("/items/{id}/tmdb-fix"`,
		`Get("/tv/shows/{showId}/tmdb-search"`, `Post("/tv/shows/{showId}/tmdb-fix"`,
	} {
		if !strings.Contains(src, "r.With(s.requireUnrestricted, s.requireMetadataAdmin)."+route) {
			t.Errorf("%s does not ask for the administrator", route)
		}
	}
}

func TestLogoutFailsWhenTheRevocationCannotBeSaved(t *testing.T) {
	s, db := newProfilesTestServer(t)
	s.cfg.JWTSecret = "release-audit-secret"
	token, err := s.issueToken("u1", "ryan")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := db.Exec(`DROP TABLE revoked_tokens`); err != nil {
		t.Fatal(err)
	}
	r := httptest.NewRequest(http.MethodPost, "/api/v1/auth/logout", nil)
	r.Header.Set("Authorization", "Bearer "+token)
	w := httptest.NewRecorder()
	s.handleLogout(w, r)
	if w.Code != http.StatusInternalServerError {
		t.Fatalf("status %d, want 500", w.Code)
	}
}

func TestWebPlayerNeverPutsRawTextInAHandler(t *testing.T) {
	page := webPage(t)
	for i, line := range strings.Split(page, "\n") {
		if strings.Contains(line, "'${escapeAttr(") || strings.Contains(line, "'${escapeHtml(") {
			t.Errorf("line %d puts HTML-escaped text in a script string: %s", i+1, strings.TrimSpace(line))
		}
		if strings.Contains(line, "<p>${error.message}") {
			t.Errorf("line %d shows an error without escaping it", i+1)
		}
	}
	if !strings.Contains(page, "function escapeJsString(text) {\n      return String(text || '').replace(/[^A-Za-z0-9 ]/g") {
		t.Error("escapeJsString no longer escapes every character outside letters, digits and space")
	}
}
