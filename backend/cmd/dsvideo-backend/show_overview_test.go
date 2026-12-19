package main

import (
	"context"
	"encoding/json"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"

	"dsvideo/backend/internal/metadata"
	"dsvideo/backend/internal/rating"

	"github.com/go-chi/chi/v5"
)

const (
	showText    = "A chemistry teacher turns to crime."
	episodeText = "Walter buys a van."
)

func breakingBadTMDb(t *testing.T, overview string) *fakeTMDb {
	return newFakeTMDb(t, func(p string, q url.Values) (int, string) {
		switch p {
		case "/search/tv":
			if q.Get("first_air_date_year") == "" {
				return 200, `{"results":[{"id":1396,"name":"Breaking Bad","original_name":"Breaking Bad"}]}`
			}
			return 200, `{"results":[
				{"id":111,"name":"Breaking Bad Fan Show","original_name":"Breaking Bad Fan Show"},
				{"id":1396,"name":"Breaking Bad","original_name":"Breaking Bad"}]}`
		case "/tv/1396":
			return 200, `{"id":1396,"name":"Breaking Bad","first_air_date":"2008-01-20","overview":"` + overview + `"}`
		case "/tv/1396/season/1/episode/1":
			return 200, `{"id":62085,"name":"Pilot","overview":"` + episodeText + `","season_number":1,"episode_number":1}`
		}
		return 404, `{}`
	})
}

func newOverviewServer(t *testing.T, f *fakeTMDb, showRating string) *Server {
	t.Helper()
	s := newBackfillServer(t, f)
	s.cfg = Config{TVPath: testTVRoot}
	s.metaInFlight = map[string]bool{}
	if _, err := s.db.Exec(profilesSchemaSQL); err != nil {
		t.Fatal(err)
	}
	seedOwnerProfile(t, s.db, "u1")
	for _, id := range []string{"e1", "e2"} {
		insertItem(t, s, itemFixture{id: id, typ: "episode", title: id, year: 2008, tmdbID: 62085,
			showName: "Breaking Bad", enriched: true, checkedAt: "2026-01-02T00:00:00Z", contentRating: showRating})
		if _, err := s.db.Exec(`UPDATE items SET path = ?, season_number = 1 WHERE id = ?`,
			testTVRoot+"/Breaking Bad/"+id+".mkv", id); err != nil {
			t.Fatal(err)
		}
	}
	return s
}

func drainOverviews(t *testing.T, s *Server) int {
	t.Helper()
	for n := 0; n < 20; n++ {
		u, ok, err := s.nextOverviewUnit(context.Background(), map[string]bool{})
		if err != nil {
			t.Fatal(err)
		}
		if !ok {
			return n
		}
		if err := s.processRatingUnit(context.Background(), s.tmdbClient, u); err != nil {
			t.Fatal(err)
		}
	}
	t.Fatal("a processed show is being selected again")
	return 0
}

func seasonsReply(t *testing.T, s *Server, maxLevel int) (int, map[string]any) {
	t.Helper()
	r := chi.NewRouter()
	r.Get("/tv/shows/{showId}/seasons", s.handleTVShowSeasons)
	req := authedReq("GET", "/tv/shows/Breaking%20Bad/seasons", "u1")
	req = req.WithContext(context.WithValue(req.Context(), viewerKey, viewer{
		UserID: "u1", ProfileID: testOwnerProfileID("u1"), MaxAgeLevel: maxLevel,
	}))
	rec := httptest.NewRecorder()
	r.ServeHTTP(rec, req)
	var body map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("decode %q: %v", rec.Body.String(), err)
	}
	return rec.Code, body
}

func TestShowOverviewBackfillFillsAnExistingShowOnceAndSeasonsReturnsIt(t *testing.T) {
	f := breakingBadTMDb(t, showText)
	s := newOverviewServer(t, f, "TV-MA")

	if code, body := seasonsReply(t, s, rating.MaxLevel); code != 200 || body["summary"] != nil {
		t.Fatalf("before the backfill: %d %v, want 200 with a null summary", code, body)
	}
	before := stateOf(t, s, "e1")
	if n := drainOverviews(t, s); n != 1 {
		t.Fatalf("units = %d, want one for the whole show", n)
	}
	if got := strings.Join(f.paths(), ","); got != "/search/tv,/tv/1396" {
		t.Errorf("requests = %s, want one search and one detail", got)
	}
	if after := stateOf(t, s, "e1"); after != before {
		t.Errorf("episode row changed: %+v to %+v", before, after)
	}
	code, body := seasonsReply(t, s, rating.MaxLevel)
	if code != 200 || body["summary"] != showText {
		t.Fatalf("after the backfill: %d %v, want the show text", code, body)
	}
	if seasons, _ := body["seasons"].([]any); len(seasons) != 1 {
		t.Errorf("seasons = %v, want one", body["seasons"])
	}
}

func TestShowOverviewIsRefusedWithTheShowAboveTheCeiling(t *testing.T) {
	s := newOverviewServer(t, breakingBadTMDb(t, showText), "TV-MA")
	drainOverviews(t, s)
	code, body := seasonsReply(t, s, 1)
	if code == 200 || body["summary"] != nil {
		t.Fatalf("restricted viewer got %d %v", code, body)
	}
}

func TestShowWithoutAnOverviewIsAskedAboutOnce(t *testing.T) {
	f := breakingBadTMDb(t, "")
	s := newOverviewServer(t, f, "")
	drainOverviews(t, s)
	asked := len(f.paths())
	if n := drainOverviews(t, s); n != 0 || len(f.paths()) != asked {
		t.Errorf("second run did %d units and %d requests, want none", n, len(f.paths())-asked)
	}
	if _, body := seasonsReply(t, s, rating.MaxLevel); body["summary"] != nil {
		t.Errorf("summary = %v, want null", body["summary"])
	}
}

func TestEnrichmentKeepsTheShowTextApartFromTheEpisodeText(t *testing.T) {
	s := newOverviewServer(t, breakingBadTMDb(t, showText), "")
	s.fetchAndStoreMetadataWithClient(context.Background(), "e1",
		metadata.ParsedFilename{Title: "Breaking Bad", IsTV: true, Season: 1, Episode: 1}, "episode", s.tmdbClient)
	var episode string
	if err := s.db.QueryRow(`SELECT overview FROM items WHERE id = 'e1'`).Scan(&episode); err != nil || episode != episodeText {
		t.Fatalf("episode overview = %q (%v), want its own text", episode, err)
	}
	if _, body := seasonsReply(t, s, rating.MaxLevel); body["summary"] != showText {
		t.Errorf("summary = %v, want the show text", body["summary"])
	}
}

func TestFixShowInfoReplacesTheOverview(t *testing.T) {
	f := breakingBadTMDb(t, showText)
	s := newOverviewServer(t, f, "")
	if err := storeShowOverview(context.Background(), s.db, "Breaking Bad", 2008, 1, "Old text."); err != nil {
		t.Fatal(err)
	}
	r := chi.NewRouter()
	r.Post("/tv/shows/{showId}/tmdb-fix", s.handleTVShowTMDbFix)
	req := authedReq("POST", "/tv/shows/Breaking%20Bad/tmdb-fix", "u1")
	body := httptest.NewRequest("POST", "/", strings.NewReader(`{"tmdbId":1396}`)).Body
	req.Body = body
	rec := httptest.NewRecorder()
	r.ServeHTTP(rec, req)
	if rec.Code != 200 {
		t.Fatalf("fix: %d %s", rec.Code, rec.Body.String())
	}
	if _, body := seasonsReply(t, s, rating.MaxLevel); body["summary"] != showText {
		t.Errorf("summary = %v, want the new text", body["summary"])
	}
}

func TestTheBackfillWorkerReachesOverviewsAfterRatings(t *testing.T) {
	setKnobs(t, 0, 1, 1, 1)
	s := newOverviewServer(t, breakingBadTMDb(t, showText), "TV-MA")
	_, stop := startLoop(t, s)
	waitFor(t, "the overview", func() bool {
		return countRows(t, s, `SELECT COUNT(*) FROM show_overviews WHERE overview = ?`, showText) == 1
	})
	stop()
}
