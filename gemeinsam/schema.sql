CREATE TABLE IF NOT EXISTS segment (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  path TEXT NOT NULL UNIQUE,
  started_at REAL NOT NULL,
  ended_at REAL,
  width INTEGER NOT NULL,
  height INTEGER NOT NULL,
  finalized INTEGER NOT NULL DEFAULT 0,
  display_id TEXT, display_name TEXT);

CREATE TABLE IF NOT EXISTS frame (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  segment_id INTEGER NOT NULL REFERENCES segment(id) ON DELETE CASCADE,
  pts REAL NOT NULL,
  captured_at REAL NOT NULL,
  app_bundle_id TEXT,
  app_name TEXT,
  window_title TEXT,
  url TEXT,
  text_hash TEXT,
  ocr_state INTEGER NOT NULL DEFAULT 0,
  boxes BLOB);

CREATE VIRTUAL TABLE IF NOT EXISTS frame_text USING fts5(
  text, app_name, window_title,
  tokenize = 'unicode61 remove_diacritics 2');

CREATE INDEX IF NOT EXISTS idx_frame_time ON frame(captured_at);
CREATE INDEX IF NOT EXISTS idx_frame_segment ON frame(segment_id);
CREATE INDEX IF NOT EXISTS idx_frame_pending ON frame(ocr_state) WHERE ocr_state = 0;
CREATE INDEX IF NOT EXISTS idx_frame_app ON frame(app_name, app_bundle_id);
CREATE INDEX IF NOT EXISTS idx_segment_started ON segment(started_at);
CREATE INDEX IF NOT EXISTS idx_segment_display ON segment(display_id, started_at);
