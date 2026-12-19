package main

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"log"
	"net/http"
	"strings"
	"time"

	"dsvideo/backend/internal/metadata"
)

func createShowOverviewTable(db *sql.DB) error {
	_, err := db.Exec(`
CREATE TABLE IF NOT EXISTS show_overviews (
  show_name  TEXT NOT NULL,
  year       INTEGER NOT NULL DEFAULT 0,
  tmdb_id    INTEGER NOT NULL DEFAULT 0,
  overview   TEXT NOT NULL DEFAULT '',
  checked_at TEXT NOT NULL,
  PRIMARY KEY (show_name, year)
) WITHOUT ROWID`)
	if err != nil {
		return fmt.Errorf("create show_overviews: %w", err)
	}
	return nil
}

func storeShowOverview(ctx context.Context, db execer, showName string, year, tmdbID int, overview string) error {
	_, err := db.ExecContext(ctx, `
		INSERT INTO show_overviews(show_name, year, tmdb_id, overview, checked_at) VALUES (?,?,?,?,?)
		ON CONFLICT(show_name, year) DO UPDATE SET
			tmdb_id = CASE WHEN excluded.tmdb_id > 0 THEN excluded.tmdb_id ELSE tmdb_id END,
			overview = CASE WHEN excluded.overview <> '' THEN excluded.overview ELSE overview END,
			checked_at = excluded.checked_at`,
		showName, year, tmdbID, strings.TrimSpace(overview), time.Now().UTC().Format(time.RFC3339))
	if err != nil {
		return fmt.Errorf("store overview of %q: %w", showName, err)
	}
	return nil
}

func (s *Server) showOverview(ctx context.Context, where string, args ...any) (sql.NullString, error) {
	var overview sql.NullString
	err := s.db.QueryRowContext(ctx, `
		SELECT o.overview
		FROM (
			SELECT show_name, COALESCE(year, 0) AS show_year, COUNT(*) AS episodes
			FROM items
			WHERE `+where+` AND library_id = 'lib_tv' AND show_name IS NOT NULL AND show_name <> ''
			GROUP BY show_name, COALESCE(year, 0)
		) m
		JOIN show_overviews o ON o.show_name = m.show_name AND o.year = m.show_year
		WHERE o.overview <> ''
		ORDER BY m.episodes DESC, m.show_name
		LIMIT 1`, args...).Scan(&overview)
	if errors.Is(err, sql.ErrNoRows) {
		return sql.NullString{}, nil
	}
	if err != nil {
		return sql.NullString{}, fmt.Errorf("query show overview: %w", err)
	}
	return overview, nil
}

func (s *Server) nextOverviewUnit(ctx context.Context, skipped map[string]bool) (ratingUnit, bool, error) {
	rows, err := s.db.QueryContext(ctx, `
		SELECT DISTINCT i.show_name, i.year
		FROM items i
		WHERE i.type = 'episode' AND i.show_name IS NOT NULL AND i.show_name <> ''
		  AND i.metadata_fetched_at IS NOT NULL
		  AND NOT EXISTS (
			SELECT 1 FROM show_overviews o
			WHERE o.show_name = i.show_name AND o.year = COALESCE(i.year, 0))
		ORDER BY i.show_name, i.year`)
	if err != nil {
		return ratingUnit{}, false, fmt.Errorf("query shows without overview: %w", err)
	}
	defer rows.Close()
	for rows.Next() {
		u := ratingUnit{overview: true}
		if err := rows.Scan(&u.showName, &u.showYear); err != nil {
			return ratingUnit{}, false, fmt.Errorf("scan show without overview: %w", err)
		}
		u.key = fmt.Sprintf("overview:%s|%d", u.showName, u.showYear.Int64)
		if !skipped[u.key] {
			return u, true, nil
		}
	}
	if err := rows.Err(); err != nil {
		return ratingUnit{}, false, fmt.Errorf("iterate shows without overview: %w", err)
	}
	return ratingUnit{}, false, nil
}

func (s *Server) processOverviewUnit(ctx context.Context, client *metadata.TMDbClient, u ratingUnit) error {
	id, overview, err := lookupShowOverview(ctx, client, u.showName, u.showYear)
	if err != nil {
		var apiErr *metadata.APIError
		if !errors.As(err, &apiErr) || apiErr.Status != http.StatusNotFound {
			return err
		}
		log.Printf("show backfill: %s not found on TMDb, recording no overview", u.key)
	}
	return storeShowOverview(ctx, s.db, u.showName, int(u.showYear.Int64), id, overview)
}

func lookupShowOverview(ctx context.Context, client *metadata.TMDbClient, name string, year sql.NullInt64) (int, string, error) {
	id, err := findShowTMDbID(ctx, client, name, year)
	if err != nil || id == 0 {
		return 0, "", err
	}
	details, err := client.GetTVDetails(ctx, id)
	if err != nil {
		return 0, "", err
	}
	return id, details.Overview, nil
}

func (s *Server) resolveShowTMDbID(ctx context.Context, client *metadata.TMDbClient, name string, year int) (int, error) {
	var id int
	err := s.db.QueryRowContext(ctx,
		`SELECT tmdb_id FROM show_overviews WHERE show_name = ? AND year = ?`, name, year).Scan(&id)
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return 0, fmt.Errorf("stored TMDb id of %q: %w", name, err)
	}
	if id > 0 {
		return id, nil
	}
	id, err = findShowTMDbID(ctx, client, name, sql.NullInt64{Int64: int64(year), Valid: year > 0})
	if err != nil {
		return 0, err
	}
	if id == 0 {
		return 0, fmt.Errorf("no TMDb show matches %q (%d)", name, year)
	}
	return id, nil
}
