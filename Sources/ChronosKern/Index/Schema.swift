// Schema.swift – Datenbankschema (verbindlich, kompatibel zu Flashback + frame.url)
// Kontext: Benutzerkontext. Wird beim ersten Öffnen angelegt.
// Der Companion-Adapter lib/quellen/recall-lite.zsh liest genau diese Namen.

import Foundation

public enum Schema {
    public static let version: Int64 = 1

    public static let tabellen = """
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
    """

    /// Richtet eine Verbindung ein und legt das Schema an, falls nötig.
    public static func einrichten(_ db: SQLiteDB) throws {
        // auto_vacuum muss vor der ersten Tabelle gesetzt sein, sonst braucht es ein volles VACUUM.
        let neu = try db.zahl("SELECT count(*) FROM sqlite_master") == 0
        if neu { try db.exec("PRAGMA auto_vacuum = INCREMENTAL") }
        try db.abfrage("PRAGMA journal_mode = WAL")
        try db.exec("PRAGMA synchronous = NORMAL; PRAGMA foreign_keys = ON;")
        try db.exec(tabellen)
        let v = try db.zahl("PRAGMA user_version")
        if v < version { try db.exec("PRAGMA user_version = \(version)") }
    }

    /// Lesende Verbindung (status, messung). Kommt mit WAL-Dateien zurecht, solange -shm beschreibbar ist.
    public static func lesend(_ pfad: String) throws -> SQLiteDB {
        let db = try SQLiteDB(pfad: pfad, nurLesen: true)
        try db.exec("PRAGMA query_only = 1")
        return db
    }
}
