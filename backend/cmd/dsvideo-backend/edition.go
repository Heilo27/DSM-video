package main

import (
	"context"
	"database/sql"
	"fmt"
	"log"
	"path/filepath"
	"strings"
	"time"

	"dsvideo/backend/internal/metadata"
	"dsvideo/backend/internal/sqltx"
)

type fileEdition struct {
	Item string
	Show string
}

func editionOfFile(path, root string) fileEdition {
	var e fileEdition
	parts := []string{filepath.Base(path)}
	if root != "" {
		if rel, err := filepath.Rel(root, path); err == nil && !strings.HasPrefix(rel, "..") {
			parts = strings.Split(rel, string(filepath.Separator))
		}
	}
	last := len(parts) - 1
	parts[last] = strings.TrimSuffix(parts[last], filepath.Ext(parts[last]))
	for _, p := range parts {
		if _, found := metadata.SplitEdition(p); found != "" {
			e.Item = found
			break
		}
	}
	if last > 0 {
		_, e.Show = metadata.SplitEdition(parts[0])
	}
	return e
}

func (e fileEdition) title(t string) string { return metadata.LabelEdition(t, e.Item) }

func (e fileEdition) showName(n string) string { return metadata.LabelEdition(n, e.Show) }

func (e fileEdition) episodeTitle(t string) string {
	if e.Show != "" {
		return t
	}
	return metadata.LabelEdition(t, e.Item)
}

func (s *Server) editionOfItem(ctx context.Context, itemID string) (fileEdition, error) {
	var path, libraryID string
	if err := s.db.QueryRowContext(ctx, `SELECT path, library_id FROM items WHERE id = ?`, itemID).Scan(&path, &libraryID); err != nil {
		return fileEdition{}, err
	}
	return editionOfFile(path, configuredLibraryRoot(s.cfg, libraryID)), nil
}

type versionKey struct {
	name            string
	season, episode int
}

type versionRow struct {
	id, path, edition string
	matched           bool
	key               versionKey
	year              int
}

func versionKeyOf(path, root, typ string) (versionKey, int) {
	parsed := metadata.ParseFilename(filepath.Base(path))
	name := parsed.Title
	if typ == "episode" {
		if rel, err := filepath.Rel(root, path); err == nil && root != "" {
			if i := strings.IndexRune(rel, filepath.Separator); i > 0 && !strings.HasPrefix(rel, "..") {
				if base, _ := metadata.SplitEdition(rel[:i]); base != "" {
					name = base
				}
			}
		}
	}
	return versionKey{strings.ToLower(name), parsed.Season, parsed.Episode}, parsed.Year
}

func (s *Server) otherVersions(ctx context.Context, itemID string) (self versionRow, others []versionRow, err error) {
	var libraryID, typ string
	if err = s.db.QueryRowContext(ctx, `SELECT id, path, edition, library_id, type FROM items WHERE id = ?`, itemID).
		Scan(&self.id, &self.path, &self.edition, &libraryID, &typ); err != nil {
		return self, nil, err
	}
	root := configuredLibraryRoot(s.cfg, libraryID)
	self.key, self.year = versionKeyOf(self.path, root, typ)
	if self.key.name == "" || (typ == "episode" && self.key.episode == 0) || typ == "homeVideo" {
		return self, nil, nil
	}
	rows, err := s.db.QueryContext(ctx, `
		SELECT id, path, edition, COALESCE(tmdb_id, 0) > 0 AND metadata_fetched_at IS NOT NULL
		FROM items WHERE library_id = ? AND type = ? AND edition <> ?`, libraryID, typ, self.edition)
	if err != nil {
		return self, nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var v versionRow
		if err := rows.Scan(&v.id, &v.path, &v.edition, &v.matched); err != nil {
			return self, nil, err
		}
		v.key, v.year = versionKeyOf(v.path, root, typ)
		if v.key != self.key {
			continue
		}
		if typ != "episode" && v.year != self.year && v.year != 0 && self.year != 0 {
			continue
		}
		others = append(others, v)
	}
	return self, others, rows.Err()
}

func (s *Server) copyMetadataFromOriginal(ctx context.Context, itemID string) (bool, error) {
	self, others, err := s.otherVersions(ctx, itemID)
	if err != nil || self.edition == "" {
		return false, err
	}
	var source *versionRow
	for i := range others {
		o := &others[i]
		if o.edition != "" || !o.matched {
			continue
		}
		if source != nil && source.year == self.year {
			continue
		}
		source = o
	}
	if source == nil {
		return false, nil
	}
	return true, s.copyMetadata(ctx, source.id, itemID)
}

func (s *Server) shareMetadataWithOtherVersions(ctx context.Context, itemID string) error {
	_, others, err := s.otherVersions(ctx, itemID)
	if err != nil {
		return err
	}
	for _, o := range others {
		if err := s.copyMetadata(ctx, itemID, o.id); err != nil {
			return err
		}
	}
	return nil
}

func (s *Server) copyMetadata(ctx context.Context, fromID, toID string) error {
	target, err := s.editionOfItem(ctx, toID)
	if err != nil {
		return fmt.Errorf("copy metadata to %s: %w", toID, err)
	}
	tx, err := sqltx.Begin(ctx, s.db)
	if err != nil {
		return fmt.Errorf("copy metadata: begin: %w", err)
	}
	defer tx.Close()
	var seq int64
	if err := allocItemSeqTx(ctx, tx.Tx, &seq); err != nil {
		return fmt.Errorf("copy metadata: allocate change_seq: %w", err)
	}
	if seq <= 0 {
		return fmt.Errorf("copy metadata: allocated change_seq %d is not positive", seq)
	}
	var title string
	var showName, episodeTitle sql.NullString
	var year sql.NullInt64
	if err := tx.QueryRowContext(ctx, `SELECT title, show_name, episode_title, year FROM items WHERE id = ?`, fromID).
		Scan(&title, &showName, &episodeTitle, &year); err != nil {
		return fmt.Errorf("copy metadata from %s: %w", fromID, err)
	}
	plain := func(v string) string {
		base, _ := metadata.SplitEdition(v)
		return base
	}
	sourceShow := showName.String
	title = target.title(plain(title))
	showName.String = target.showName(plain(showName.String))
	episodeTitle.String = target.episodeTitle(plain(episodeTitle.String))
	if _, err := tx.ExecContext(ctx, `
		UPDATE items SET
			(tmdb_id, imdb_id, original_title, overview, year, poster_path, backdrop_path, rating, genres,
			 director, cast_names, season_number, episode_number, content_rating, tmdb_extras_checked_at) =
			(SELECT tmdb_id, imdb_id, original_title, overview, year, poster_path, backdrop_path, rating, genres,
			 director, cast_names, season_number, episode_number, content_rating, tmdb_extras_checked_at
			 FROM items WHERE id = ?),
			title = ?, show_name = ?, episode_title = ?, metadata_fetched_at = ?, change_seq = ?
		WHERE id = ?`,
		fromID, title, showName, episodeTitle, time.Now().UTC().Format(time.RFC3339), seq, toID); err != nil {
		return fmt.Errorf("copy metadata to %s: %w", toID, err)
	}
	for table, columns := range map[string]string{
		"item_companies": "kind, company_id, name",
		"item_keywords":  "keyword_id, name",
		"item_cast":      "ordinal, tmdb_person_id, name, character, profile_path",
	} {
		if _, err := tx.ExecContext(ctx, `DELETE FROM `+table+` WHERE item_id = ?`, toID); err != nil {
			return fmt.Errorf("copy metadata: clear %s: %w", table, err)
		}
		if _, err := tx.ExecContext(ctx,
			`INSERT INTO `+table+`(item_id, `+columns+`) SELECT ?, `+columns+` FROM `+table+` WHERE item_id = ?`,
			toID, fromID); err != nil {
			return fmt.Errorf("copy metadata: fill %s: %w", table, err)
		}
	}
	if showName.String != "" && showName.String != sourceShow {
		if _, err := tx.ExecContext(ctx, `
			INSERT OR REPLACE INTO show_overviews(show_name, year, tmdb_id, overview, checked_at)
			SELECT ?, year, tmdb_id, overview, checked_at FROM show_overviews WHERE show_name = ? AND year = ?`,
			showName.String, sourceShow, year.Int64); err != nil {
			return fmt.Errorf("copy metadata: show overview: %w", err)
		}
	}
	if err := tx.Commit(); err != nil {
		return fmt.Errorf("copy metadata: commit: %w", err)
	}
	s.publishItemSeq(seq)
	log.Printf("metadata: %s shares the metadata of its other version", title)
	return nil
}

func (s *Server) showFoldersOfAllVersions(ctx context.Context, folder string) ([]string, error) {
	base, _ := metadata.SplitEdition(folder)
	folders := []string{folder}
	if base == "" {
		return folders, nil
	}
	rows, err := s.db.QueryContext(ctx, `
		SELECT DISTINCT show_folder_id FROM items
		WHERE library_id = 'lib_tv' AND show_folder_id IS NOT NULL AND show_folder_id <> ?`, folder)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var f string
		if err := rows.Scan(&f); err != nil {
			return nil, err
		}
		if other, _ := metadata.SplitEdition(f); strings.EqualFold(other, base) {
			folders = append(folders, f)
		}
	}
	return folders, rows.Err()
}
