package main

import (
	"context"
	"encoding/json"
	"io"
	"net/http/httptest"
	"net/url"
	"path/filepath"
	"strings"
	"testing"

	"dsvideo/backend/internal/metadata"

	"github.com/go-chi/chi/v5"
)

func editionTMDb(t *testing.T) *fakeTMDb {
	return newFakeTMDb(t, func(p string, q url.Values) (int, string) {
		switch p {
		case "/search/movie":
			if q.Get("query") == "Air" {
				return 200, `{"results":[{"id":964980,"title":"Air"}]}`
			}
			return 200, `{"results":[]}`
		case "/movie/964980":
			return 200, `{"id":964980,"title":"Air","overview":"Shoes.","release_date":"2023-04-05","poster_path":"/air.jpg","runtime":112,
				"credits":{"cast":[{"id":1,"name":"Matt Damon","character":"Sonny"}],"crew":[]}}`
		case "/movie/1571":
			return 200, `{"id":1571,"title":"Live Free or Die Hard","overview":"Fire sale.","release_date":"2007-06-20","poster_path":"/dh4.jpg"}`
		case "/search/tv":
			if strings.EqualFold(q.Get("query"), "Fargo") {
				return 200, `{"results":[{"id":60622,"name":"Fargo","original_name":"Fargo"}]}`
			}
			return 200, `{"results":[]}`
		case "/tv/60622":
			return 200, `{"id":60622,"name":"Fargo","first_air_date":"2014-04-15","overview":"Snow.","poster_path":"/fargo.jpg"}`
		case "/tv/60622/season/1/episode/1":
			return 200, `{"id":9,"name":"The Crocodile's Dilemma","season_number":1,"episode_number":1}`
		}
		return 404, `{}`
	})
}

func editionServer(t *testing.T, f *fakeTMDb) (*Server, string, string) {
	t.Helper()
	s := newBackfillServer(t, f)
	s.metaInFlight = map[string]bool{}
	s.justAdded = newJustAddedCache()
	if _, err := s.db.Exec(profilesSchemaSQL + `DROP TABLE progress; DROP TABLE watchlist;` + profilesDataTablesSQL); err != nil {
		t.Fatal(err)
	}
	seedOwnerProfile(t, s.db, "u1")
	movies, tv := t.TempDir(), t.TempDir()
	s.cfg = Config{MoviesPath: movies, TVPath: tv}
	return s, movies, tv
}

func scanEditions(t *testing.T, s *Server) {
	t.Helper()
	for _, l := range [][3]string{{"lib_movies", "movies", s.cfg.MoviesPath}, {"lib_tv", "tv", s.cfg.TVPath}} {
		if err := s.scanLibraryWithClient(context.Background(), l[0], l[1], l[2], s.tmdbClient); err != nil {
			t.Fatal(err)
		}
	}
}

type editionRow struct {
	title, edition, poster, show, episodeTitle string
	tmdbID, cast                               int
}

func readEdition(t *testing.T, s *Server, path string) editionRow {
	t.Helper()
	var r editionRow
	if err := s.db.QueryRow(`SELECT title, edition, COALESCE(poster_path,''), COALESCE(show_name,''), COALESCE(episode_title,''),
		COALESCE(tmdb_id,0), (SELECT COUNT(*) FROM item_cast c WHERE c.item_id = items.id) FROM items WHERE path = ?`, path).
		Scan(&r.title, &r.edition, &r.poster, &r.show, &r.episodeTitle, &r.tmdbID, &r.cast); err != nil {
		t.Fatalf("%s: %v", path, err)
	}
	return r
}

func TestTVEditSharesTheMetadataOfTheOriginal(t *testing.T) {
	s, movies, _ := editionServer(t, editionTMDb(t))
	original, edit := filepath.Join(movies, "Air (2023).mp4"), filepath.Join(movies, "Air TV Edit (2023).mp4")
	writeVideo(t, original)
	writeVideo(t, edit)
	scanEditions(t, s)
	if got, want := readEdition(t, s, original), (editionRow{title: "Air", poster: "/air.jpg", tmdbID: 964980, cast: 1}); got != want {
		t.Errorf("original = %+v, want %+v", got, want)
	}
	if got, want := readEdition(t, s, edit), (editionRow{title: "Air (TV Edit)", edition: "TV Edit", poster: "/air.jpg", tmdbID: 964980, cast: 1}); got != want {
		t.Errorf("TV Edit = %+v, want %+v", got, want)
	}
	before := s.cachedItemSeq.Load()
	scanEditions(t, s)
	if after := s.cachedItemSeq.Load(); after != before {
		t.Errorf("a second scan of unchanged files moved item_seq from %d to %d", before, after)
	}
}

func TestTVEditIndexedByAnOlderServerIsCorrected(t *testing.T) {
	f := editionTMDb(t)
	s, movies, _ := editionServer(t, f)
	edit := filepath.Join(movies, "Air TV Edit (2023).mp4")
	writeVideo(t, edit)
	scanEditions(t, s)
	if _, err := s.db.Exec(`UPDATE items SET title='Air TV Edit', edition='', tmdb_id=NULL, poster_path=NULL`); err != nil {
		t.Fatal(err)
	}
	scanEditions(t, s)
	if got := readEdition(t, s, edit); got.title != "Air (TV Edit)" || got.tmdbID != 964980 {
		t.Errorf("after the update = %+v", got)
	}
}

func TestTVEditCopiesAMatchThatWasFixedByHand(t *testing.T) {
	s, movies, _ := editionServer(t, editionTMDb(t))
	original := filepath.Join(movies, "Die Hard 4.0 Live Free or Die Hard (2007).mkv")
	edit := filepath.Join(movies, "Die Hard 4.0 Live Free or Die Hard TV Edit (2007).mp4")
	writeVideo(t, original)
	writeVideo(t, edit)
	scanEditions(t, s)
	if got := readEdition(t, s, edit); got.tmdbID != 0 || got.title != "Die Hard 4 0 Live Free or Die Hard (TV Edit)" {
		t.Fatalf("before the fix = %+v", got)
	}
	fixItem(t, s, itemIDFromPath(original), `{"tmdbId":1571}`)
	if got := readEdition(t, s, original); got.title != "Live Free or Die Hard" {
		t.Errorf("original after the fix = %+v", got)
	}
	if got := readEdition(t, s, edit); got.title != "Live Free or Die Hard (TV Edit)" || got.poster != "/dh4.jpg" {
		t.Errorf("TV Edit after the fix = %+v", got)
	}

	late := filepath.Join(movies, "Die Hard 4.0 Live Free or Die Hard (2007) - TV Edit.m4v")
	writeVideo(t, late)
	scanEditions(t, s)
	if got := readEdition(t, s, late); got.title != "Live Free or Die Hard (TV Edit)" || got.tmdbID != 1571 {
		t.Errorf("a TV Edit added after the fix = %+v", got)
	}
}

func fixItem(t *testing.T, s *Server, id, body string) {
	t.Helper()
	req := httptest.NewRequest("POST", "/", strings.NewReader(body))
	rc := chi.NewRouteContext()
	rc.URLParams.Add("id", id)
	rec := httptest.NewRecorder()
	s.handleItemTMDbFix(rec, req.WithContext(context.WithValue(req.Context(), chi.RouteCtxKey, rc)))
	if rec.Code != 200 {
		t.Fatalf("fix = %d %s", rec.Code, rec.Body)
	}
}

func TestTVEditOfAShowStandsBesideTheShow(t *testing.T) {
	s, _, tv := editionServer(t, editionTMDb(t))
	original := filepath.Join(tv, "Fargo", "Season 1", "Fargo S01E01.mp4")
	edit := filepath.Join(tv, "Fargo TV Edit", "Season 1", "Fargo S01E01.mp4")
	writeVideo(t, original)
	writeVideo(t, edit)
	scanEditions(t, s)
	want := editionRow{title: "Fargo (TV Edit)", edition: "TV Edit", poster: "/fargo.jpg", show: "Fargo (TV Edit)",
		episodeTitle: "The Crocodile's Dilemma", tmdbID: 9}
	if got := readEdition(t, s, edit); got != want {
		t.Errorf("TV Edit episode = %+v, want %+v", got, want)
	}
	shows := getShows(t, s, "/tv/shows")["shows"].([]any)
	var titles []string
	for _, sh := range shows {
		titles = append(titles, sh.(map[string]any)["title"].(string))
	}
	if strings.Join(titles, "|") != "Fargo|Fargo (TV Edit)" {
		t.Errorf("shows = %v", titles)
	}
	seasons := getShows(t, s, "/tv/shows/Fargo%20TV%20Edit/seasons")
	if seasons["summary"] != "Snow." {
		t.Errorf("TV Edit synopsis = %v", seasons["summary"])
	}
}

func TestTVEditOfOneEpisodeStandsBesideTheEpisode(t *testing.T) {
	s, _, tv := editionServer(t, editionTMDb(t))
	writeVideo(t, filepath.Join(tv, "Fargo", "Season 1", "Fargo S01E01.mp4"))
	writeVideo(t, filepath.Join(tv, "Fargo", "Season 1", "Fargo S01E01.avi"))
	writeVideo(t, filepath.Join(tv, "Fargo", "Season 1", "Fargo S01E01 TV Edit.mp4"))
	scanEditions(t, s)
	scanEditions(t, s)
	items := getShows(t, s, "/tv/shows/Fargo/episodes?season=1")["items"].([]any)
	var titles []string
	for _, it := range items {
		titles = append(titles, it.(map[string]any)["title"].(string))
	}
	if strings.Join(titles, "|") != "The Crocodile's Dilemma|The Crocodile's Dilemma (TV Edit)" {
		t.Errorf("episodes = %v", titles)
	}
}

func getShows(t *testing.T, s *Server, path string) map[string]any {
	t.Helper()
	r := chi.NewRouter()
	r.Get("/tv/shows", s.handleTVShowsList)
	r.Get("/tv/shows/{showId}/seasons", s.handleTVShowSeasons)
	r.Get("/tv/shows/{showId}/episodes", s.handleTVShowEpisodes)
	rec := httptest.NewRecorder()
	r.ServeHTTP(rec, authedReq("GET", path, "u1"))
	var out map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil || rec.Code != 200 {
		t.Fatalf("GET %s = %d %s", path, rec.Code, rec.Body)
	}
	return out
}

func TestFixingAShowFixesItsTVEdit(t *testing.T) {
	s, _, tv := editionServer(t, editionTMDb(t))
	original := filepath.Join(tv, "Snow Show", "Snow Show S01E01.mp4")
	edit := filepath.Join(tv, "Snow Show TV Edit", "Snow Show S01E01.mp4")
	writeVideo(t, original)
	writeVideo(t, edit)
	scanEditions(t, s)
	r := chi.NewRouter()
	r.Post("/tv/shows/{showId}/tmdb-fix", s.handleTVShowTMDbFix)
	req := authedReq("POST", "/tv/shows/Snow%20Show/tmdb-fix", "u1")
	req.Body = io.NopCloser(strings.NewReader(`{"tmdbId":60622}`))
	rec := httptest.NewRecorder()
	r.ServeHTTP(rec, req)
	if rec.Code != 200 {
		t.Fatalf("fix = %d %s", rec.Code, rec.Body)
	}
	if got := readEdition(t, s, original); got.show != "Fargo" {
		t.Errorf("original show = %q", got.show)
	}
	if got := readEdition(t, s, edit); got.show != "Fargo (TV Edit)" || got.poster != "/fargo.jpg" {
		t.Errorf("TV Edit show = %+v", got)
	}
	waitFor(t, "the background episode titles", func() bool {
		return countRows(t, s, `SELECT COUNT(*) FROM items WHERE episode_title = ?`, "The Crocodile's Dilemma") == 2
	})
}

func TestMoreLikeThisLeavesOutTheOtherVersion(t *testing.T) {
	s, movies, _ := editionServer(t, editionTMDb(t))
	original := filepath.Join(movies, "Air (2023).mp4")
	writeVideo(t, original)
	writeVideo(t, filepath.Join(movies, "Air TV Edit (2023).mp4"))
	writeVideo(t, filepath.Join(movies, "Plane (2023).mp4"))
	scanEditions(t, s)
	if _, err := s.db.Exec(`UPDATE items SET genres = 'Drama'`); err != nil {
		t.Fatal(err)
	}
	r := chi.NewRouter()
	r.Get("/items/{id}/similar", s.handleItemSimilar)
	rec := httptest.NewRecorder()
	r.ServeHTTP(rec, authedReq("GET", "/items/"+itemIDFromPath(original)+"/similar", "u1"))
	if body := rec.Body.String(); rec.Code != 200 || strings.Contains(body, "Air") || !strings.Contains(body, "Plane") {
		t.Errorf("similar = %d %s", rec.Code, body)
	}
}

func TestSplitEdition(t *testing.T) {
	for in, want := range map[string]string{
		"Die Hard TV Edit (1988)":           "Die Hard (1988)",
		"Die Hard (1988) [TV Edit]":         "Die Hard (1988)",
		"Die Hard (1988) {edition-TV Edit}": "Die Hard (1988)",
		"Die Hard (TV Edit)":                "Die Hard",
		"Fargo tv.edit":                     "Fargo",
		"Fargo - S01E01 - Pilot - TV Edit":  "Fargo - S01E01 - Pilot",
	} {
		if got, ed := metadata.SplitEdition(in); got != want || ed != metadata.TVEdit {
			t.Errorf("SplitEdition(%q) = %q, %q; want %q", in, got, ed, want)
		}
	}
	for _, in := range []string{"The TV Editor (2001)", "MTV Edit", "Editing TV", "Air (2023)"} {
		if got, ed := metadata.SplitEdition(in); got != in || ed != "" {
			t.Errorf("SplitEdition(%q) = %q, %q; want it unchanged", in, got, ed)
		}
	}
}
