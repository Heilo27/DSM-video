package main

import (
	"context"
	"fmt"
	"log"
	"net/http"
	"time"

	"dsvideo/backend/internal/metadata"
	"dsvideo/backend/internal/sqltx"
)

type castUnit struct {
	kind     string
	tmdbID   int
	showName string
	showYear int
	items    int
}

func (u castUnit) String() string {
	if u.showName != "" {
		return fmt.Sprintf("show %q (%d)", u.showName, u.showYear)
	}
	return fmt.Sprintf("%s %d", u.kind, u.tmdbID)
}

// castBackfillResult is what one run did, for the log and the tests.
type castBackfillResult struct {
	Units       int // lookups attempted
	ItemsFilled int // items that gained cast rows
	NoCast      int // lookups TMDb answered with no usable cast
	Failed      int // lookups that failed (left queued for the next run)
}

const castNeededSQL = `(
	NOT EXISTS (SELECT 1 FROM item_cast c WHERE c.item_id = i.id)
	OR (i.type = 'episode' AND COALESCE(i.cast_names, '') <> '' AND NOT EXISTS (
		SELECT 1 FROM item_cast c
		WHERE c.item_id = i.id AND instr(',' || i.cast_names || ',', ',' || c.name || ',') > 0)))`

const castByTMDbIDSQL = `(i.type <> 'episode' OR COALESCE(i.show_name, '') = '')`

const itemKindSQL = `CASE WHEN i.type = 'episode' THEN 'tv' ELSE 'movie' END`

func (s *Server) pendingCastUnits(ctx context.Context) ([]castUnit, error) {
	rows, err := s.db.QueryContext(ctx, `
		SELECT `+itemKindSQL+` AS kind, i.tmdb_id, '' AS show_name, 0 AS show_year, COUNT(*)
		FROM items i
		WHERE i.tmdb_id > 0 AND `+castByTMDbIDSQL+` AND `+castNeededSQL+`
		  AND NOT EXISTS (SELECT 1 FROM cast_backfill_empty e WHERE e.kind = `+itemKindSQL+` AND e.tmdb_id = i.tmdb_id)
		GROUP BY kind, i.tmdb_id
		UNION ALL
		SELECT 'tv', 0, i.show_name, COALESCE(i.year, 0), COUNT(*)
		FROM items i
		WHERE NOT `+castByTMDbIDSQL+` AND i.metadata_fetched_at IS NOT NULL AND `+castNeededSQL+`
		  AND NOT EXISTS (
			SELECT 1 FROM show_overviews o
			JOIN cast_backfill_empty e ON e.kind = 'tv' AND e.tmdb_id = o.tmdb_id
			WHERE o.show_name = i.show_name AND o.year = COALESCE(i.year, 0))
		GROUP BY i.show_name, COALESCE(i.year, 0)
		ORDER BY 1, 2, 3, 4`)
	if err != nil {
		return nil, fmt.Errorf("list cast backfill units: %w", err)
	}
	defer rows.Close()
	var units []castUnit
	for rows.Next() {
		var u castUnit
		if err := rows.Scan(&u.kind, &u.tmdbID, &u.showName, &u.showYear, &u.items); err != nil {
			return nil, fmt.Errorf("scan cast backfill unit: %w", err)
		}
		units = append(units, u)
	}
	if err := rows.Err(); err != nil {
		return nil, fmt.Errorf("iterate cast backfill units: %w", err)
	}
	return units, nil
}

func (s *Server) fetchCastMembers(ctx context.Context, client *metadata.TMDbClient, u castUnit) ([]metadata.CastMember, int, error) {
	if u.kind != "tv" {
		d, err := client.GetMovieDetails(ctx, u.tmdbID)
		if err != nil {
			return nil, 0, err
		}
		return d.Credits.TopCast(metadata.StoredCastSize), u.tmdbID, nil
	}
	id := u.tmdbID
	if u.showName != "" {
		var err error
		if id, err = s.resolveShowTMDbID(ctx, client, u.showName, u.showYear); err != nil {
			return nil, 0, err
		}
	}
	d, err := client.GetTVDetails(ctx, id)
	if err != nil {
		return nil, 0, err
	}
	if u.showName != "" {
		if err := storeShowOverview(ctx, s.db, u.showName, u.showYear, id, d.Overview); err != nil {
			return nil, 0, err
		}
	}
	return d.Credits.TopCast(metadata.StoredCastSize), id, nil
}

func (s *Server) storeCastFor(ctx context.Context, u castUnit, members []metadata.CastMember) (int, error) {
	match, args := castByTMDbIDSQL+` AND i.tmdb_id = ? AND `+itemKindSQL+` = ?`, []any{u.tmdbID, u.kind}
	if u.showName != "" {
		match, args = `i.type = 'episode' AND i.show_name = ? AND COALESCE(i.year, 0) = ?`, []any{u.showName, u.showYear}
	}
	rows, err := s.db.QueryContext(ctx, `SELECT i.id FROM items i WHERE `+match+` AND `+castNeededSQL, args...)
	if err != nil {
		return 0, fmt.Errorf("list items for %s: %w", u, err)
	}
	var ids []string
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			rows.Close()
			return 0, fmt.Errorf("scan item id: %w", err)
		}
		ids = append(ids, id)
	}
	rowsErr := rows.Err()
	rows.Close()
	if rowsErr != nil {
		return 0, fmt.Errorf("iterate items for %s: %w", u, rowsErr)
	}

	filled := 0
	for start := 0; start < len(ids); start += contentRatingBackfillTxChunk {
		end := min(start+contentRatingBackfillTxChunk, len(ids))
		if err := s.storeCastChunk(ctx, ids[start:end], members); err != nil {
			return filled, err
		}
		filled += end - start
	}
	return filled, nil
}

func (s *Server) storeCastChunk(ctx context.Context, ids []string, members []metadata.CastMember) error {
	tx, err := sqltx.Begin(ctx, s.db)
	if err != nil {
		return fmt.Errorf("begin cast tx: %w", err)
	}
	defer tx.Close()
	for _, id := range ids {
		if err := replaceItemCast(ctx, tx.Tx, id, members); err != nil {
			return fmt.Errorf("store cast for %s: %w", id, err)
		}
	}
	if err := tx.Commit(); err != nil {
		return fmt.Errorf("commit cast tx: %w", err)
	}
	return nil
}

func (s *Server) markCastEmpty(ctx context.Context, kind string, tmdbID int) error {
	_, err := s.db.ExecContext(ctx,
		`INSERT OR REPLACE INTO cast_backfill_empty(kind, tmdb_id, checked_at) VALUES (?,?,?)`,
		kind, tmdbID, time.Now().UTC().Format(time.RFC3339))
	return err
}

// runCastBackfill works through units one paced TMDb request at a time. A failed lookup is
// logged and skipped (it stays queued for the next run), so one bad title cannot hold up the
// rest. It stops early, with the counts so far, when ctx ends.
func (s *Server) runCastBackfill(ctx context.Context, client *metadata.TMDbClient, units []castUnit) castBackfillResult {
	var res castBackfillResult
	for _, u := range units {
		if ctx.Err() != nil {
			return res
		}
		// A scan is already hitting TMDb with its own worker pool; wait it out.
		for s.scanInProgress.Load() {
			if !sleepCtx(ctx, contentRatingBackfillPace*4) {
				return res
			}
		}
		res.Units++
		s.metaSemaphore <- struct{}{}
		members, id, err := s.fetchCastMembers(ctx, client, u)
		<-s.metaSemaphore
		if err != nil {
			res.Failed++
			log.Printf("cast backfill: %s: %v", u, err)
		} else if len(storableCast(members)) == 0 {
			res.NoCast++
			if merr := s.markCastEmpty(ctx, u.kind, id); merr != nil {
				log.Printf("cast backfill: %s: remember empty cast: %v", u, merr)
			}
		} else if n, serr := s.storeCastFor(ctx, u, members); serr != nil {
			res.Failed++
			res.ItemsFilled += n
			log.Printf("cast backfill: %s: %v", u, serr)
		} else {
			res.ItemsFilled += n
		}
		if !sleepCtx(ctx, contentRatingBackfillPace) {
			return res
		}
	}
	return res
}

// startCastBackfill answers POST /admin/metadata/refresh?scope=cast: it queues the pending
// lookups and runs them in the background, returning 202 with how much work was found. Only
// one run at a time; a second request while one is running reports started=false.
func (s *Server) startCastBackfill(w http.ResponseWriter, r *http.Request) {
	s.tmdbMu.RLock()
	client := s.tmdbClient
	s.tmdbMu.RUnlock()
	if client == nil {
		writeErr(w, http.StatusBadRequest, "tmdb_not_configured")
		return
	}
	if !s.castBackfillRunning.CompareAndSwap(false, true) {
		writeJSON(w, http.StatusAccepted, map[string]any{
			"scope": "cast", "started": false, "reason": "cast_backfill_already_running",
		})
		return
	}
	units, err := s.pendingCastUnits(r.Context())
	if err != nil {
		s.castBackfillRunning.Store(false)
		writeFailure(w, r, http.StatusInternalServerError, "db_error", err)
		return
	}
	items := 0
	for _, u := range units {
		items += u.items
	}
	if len(units) == 0 {
		s.castBackfillRunning.Store(false)
		writeJSON(w, http.StatusOK, map[string]any{
			"scope": "cast", "started": false, "reason": "nothing_to_backfill", "queued": 0, "items": 0,
		})
		return
	}
	log.Printf("[admin] cast backfill: %d lookups for %d item(s)", len(units), items)
	go func() {
		defer s.castBackfillRunning.Store(false)
		res := s.runCastBackfill(context.Background(), client, units)
		log.Printf("[admin] cast backfill done: %d lookups, %d items filled, %d without cast, %d failed",
			res.Units, res.ItemsFilled, res.NoCast, res.Failed)
	}()
	writeJSON(w, http.StatusAccepted, map[string]any{
		"scope": "cast", "started": true, "queued": len(units), "items": items,
	})
}
