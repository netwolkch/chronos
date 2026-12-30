// Datenbank.cs – SQLite-Verbindung und Schema (gemeinsam/schema.sql, gleich wie auf dem Mac)
// Kontext: Benutzerkontext. Schreiber ist allein die Aufnahme, dank WAL liest die Oberfläche gleichzeitig.

using Microsoft.Data.Sqlite;

namespace Chronos.Kern;

public sealed class Datenbank : IDisposable
{
    public const long SchemaVersion = 1;
    private readonly SqliteConnection verbindung;
    private SqliteTransaction? transaktion;

    private Datenbank(string pfad, SqliteOpenMode art)
    {
        verbindung = new SqliteConnection(new SqliteConnectionStringBuilder
        {
            DataSource = pfad, Mode = art, Pooling = false, DefaultTimeout = 10,
        }.ToString());
        verbindung.Open();
    }

    /// <summary>Schreibend, legt das Schema bei Bedarf an.</summary>
    public static Datenbank Oeffnen(string pfad)
    {
        var db = new Datenbank(pfad, SqliteOpenMode.ReadWriteCreate);
        try
        {
            // auto_vacuum muss vor der ersten Tabelle gesetzt sein, sonst braucht es ein volles VACUUM
            if (db.Zahl("SELECT count(*) FROM sqlite_master") == 0) db.Aendern("PRAGMA auto_vacuum = INCREMENTAL");
            db.Zahl("PRAGMA user_version");
            db.Abfrage("PRAGMA journal_mode = WAL", r => r.GetString(0));
            db.Aendern("PRAGMA synchronous = NORMAL; PRAGMA foreign_keys = ON;");
            using var s = new StreamReader(typeof(Datenbank).Assembly.GetManifestResourceStream("schema.sql")!);
            db.Aendern(s.ReadToEnd());
            if (db.Zahl("PRAGMA user_version") < SchemaVersion) db.Aendern($"PRAGMA user_version = {SchemaVersion}");
            return db;
        }
        catch { db.Dispose(); throw; }
    }

    /// <summary>Nur lesend. Öffnet die Datei schreibbar, weil WAL die Datei -shm braucht, verbietet aber jede Änderung.</summary>
    public static Datenbank Lesend(string pfad)
    {
        var db = new Datenbank(pfad, SqliteOpenMode.ReadWrite);
        db.Aendern("PRAGMA query_only = 1");
        return db;
    }

    private SqliteCommand Befehl(string sql, object?[] werte)
    {
        var b = verbindung.CreateCommand();
        b.Transaction = transaktion;
        // Parameter der Reihe nach: ? wird zu $0, $1 …
        var teile = sql.Split('?');
        if (werte.Length > 0)
        {
            if (teile.Length != werte.Length + 1) throw new ArgumentException("Anzahl Werte passt nicht zur Abfrage");
            sql = string.Concat(teile.Select((t, i) => i < werte.Length ? $"{t}${i}" : t));
        }
        b.CommandText = sql;
        for (var i = 0; i < werte.Length; i++) b.Parameters.AddWithValue($"${i}", werte[i] ?? DBNull.Value);
        return b;
    }

    /// <summary>Führt aus und liefert die Anzahl geänderter Zeilen.</summary>
    public int Aendern(string sql, params object?[] werte)
    {
        using var b = Befehl(sql, werte);
        return b.ExecuteNonQuery();
    }

    public List<T> Abfrage<T>(string sql, Func<SqliteDataReader, T> zeile, params object?[] werte)
    {
        using var b = Befehl(sql, werte);
        using var r = b.ExecuteReader();
        var liste = new List<T>();
        while (r.Read()) liste.Add(zeile(r));
        return liste;
    }

    public long Zahl(string sql, params object?[] werte)
    {
        using var b = Befehl(sql, werte);
        return Convert.ToInt64(b.ExecuteScalar() is { } w and not DBNull ? w : 0L);
    }

    public long LetzteId => Zahl("SELECT last_insert_rowid()");

    public void Transaktion(Action block)
    {
        using var t = verbindung.BeginTransaction();
        transaktion = t;
        try { block(); t.Commit(); }
        finally { transaktion = null; }
    }

    public void Dispose() => verbindung.Dispose();
}

public static class ZeilenErweiterung
{
    public static string? Text(this SqliteDataReader r, int i) => r.IsDBNull(i) ? null : r.GetString(i);
    public static double? Kommazahl(this SqliteDataReader r, int i) => r.IsDBNull(i) ? null : r.GetDouble(i);
    public static byte[]? Bytes(this SqliteDataReader r, int i) => r.IsDBNull(i) ? null : r.GetFieldValue<byte[]>(i);
}
