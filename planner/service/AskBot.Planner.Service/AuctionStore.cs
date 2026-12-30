using System.IO.Compression;
using AskBot.Planner.Core;
using Microsoft.Data.Sqlite;
using Microsoft.Extensions.Options;

namespace AskBot.Planner.Service;

/// <summary>
/// Auction history in auctions.db. An item gets a row only when something about it changed, plus one in the first snapshot of
/// each day (UTC), so its state at any time is its newest row up to then, never more than a day back.
/// </summary>
public sealed class AuctionStore
{
    private readonly string _folder, _connection;
    private readonly Lock _lock = new();

    /// <summary>Each house's newest state, with the items that sold out today at quantity 0.</summary>
    private readonly Dictionary<int, (long At, Dictionary<(int Item, int Variant), ItemState> States)> _last = [];
    private readonly Dictionary<int, Board> _boards = [];

    public sealed record Point(long At, long Min, long Median, int Quantity, double Sold, int Added);

    /// <param name="SoldPerDay">Estimated, over the hours of the last 24 that are known.</param>
    /// <param name="MinDayAgo">Null: not listed then, or before the first snapshot.</param>
    public sealed record Line(int Item, int Variant, long Min, long Median, int Quantity, double? SoldPerDay, long? MinDayAgo);

    /// <param name="Hours">Of the last 24, those with sales estimates.</param>
    public sealed record Board(long At, double Hours, IReadOnlyList<Line> Lines);

    /// <param name="Hours">Compared with the snapshot before, so with sales estimates.</param>
    public sealed record Summary(long? First, long? Last, int Snapshots, double Hours);

    public AuctionStore(IOptions<PlannerOptions> options)
    {
        _folder = options.Value.DataFolder;
        // Not pooled: a pooled connection keeps the file open after the application stops.
        _connection = new SqliteConnectionStringBuilder { DataSource = Path.Combine(_folder, "auctions.db"), Pooling = false }.ToString();
        Directory.CreateDirectory(_folder);
        using var db = Open();
        Run(db, """
            PRAGMA journal_mode = WAL;
            CREATE TABLE IF NOT EXISTS snapshots (house INTEGER, at INTEGER, gap INTEGER, auctions INTEGER, PRIMARY KEY (house, at)) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS prices (house INTEGER, item INTEGER, variant INTEGER, at INTEGER, min INTEGER, median INTEGER,
                quantity INTEGER, sold REAL, added INTEGER, PRIMARY KEY (house, item, variant, at)) WITHOUT ROWID;
            """);
    }

    public Summary Summarise(int house)
    {
        using var db = Open();
        using var c = Command(db, "SELECT MIN(at), MAX(at), COUNT(*), COALESCE(SUM(gap), 0) / 3600.0 FROM snapshots WHERE house = $h", ("$h", house));
        using var r = c.ExecuteReader();
        r.Read();
        return new Summary(r.IsDBNull(0) ? null : r.GetInt64(0), r.IsDBNull(1) ? null : r.GetInt64(1), r.GetInt32(2), r.GetDouble(3));
    }

    /// <returns>The rows written.</returns>
    public int Save(int house, long at, IReadOnlyList<Auction> auctions)
    {
        lock (_lock) return SaveLocked(house, at, auctions);
    }

    private int SaveLocked(int house, long at, IReadOnlyList<Auction> auctions)
    {
        Load(house);
        var before = ReadAuctions(house, Summarise(house).Last);
        var gap = before is null ? 0 : at - before.Value.At;
        if (gap <= 0 || gap > AuctionReducer.MaxGap.TotalSeconds) (before, gap) = (null, 0);
        var states = AuctionReducer.Reduce(auctions, before?.Auctions, TimeSpan.FromSeconds(gap));
        var full = !_last.TryGetValue(house, out var last) || last.At / 86400 != at / 86400;
        var rows = 0;

        using (var db = Open())
        using (var tx = db.BeginTransaction())
        {
            Run(db, "INSERT INTO snapshots VALUES ($h, $at, $gap, $n)", ("$h", house), ("$at", at), ("$gap", gap), ("$n", auctions.Count));
            using var c = Command(db, "INSERT INTO prices VALUES ($h, $i, $v, $at, $min, $med, $q, $s, $a)",
                ("$h", house), ("$i", 0), ("$v", 0), ("$at", at), ("$min", 0L), ("$med", 0L), ("$q", 0), ("$s", 0.0), ("$a", 0));
            c.Prepare();
            foreach (var ((item, variant), s) in states) 
            {
                // Sales and new listings belong to this snapshot, so they are saved even if the last one had the same.
                if (full || s.Sold > 0 || s.Added > 0 || !last.States.TryGetValue((item, variant), out var old)
                    || (old.Min, old.Median, old.Quantity) != (s.Min, s.Median, s.Quantity)) Write(item, variant, s);
            }

            // Gone, but with no snapshot to compare with: its old price mustn't live on.
            foreach (var (item, variant) in last.States?.Where(s => s.Value.Quantity > 0 && !states.ContainsKey(s.Key)).Select(s => s.Key) ?? []) Write(item, variant, default);
            tx.Commit();

            void Write(int item, int variant, ItemState s)
            {
                object[] values = [house, item, variant, at, s.Min, s.Median, s.Quantity, s.Sold, s.Added];
                for (var i = 0; i < values.Length; i++) c.Parameters[i].Value = values[i];
                rows += c.ExecuteNonQuery();
            }
        }

        if (!full) foreach (var key in last.States!.Keys) states.TryAdd(key, default);
        _last[house] = (at, states);
        _boards.Remove(house);
        WriteAuctions(house, at, auctions);
        return rows;
    }

    /// <summary>After a restart: every item listed has a row since the day's first snapshot.</summary>
    private void Load(int house)
    {
        if (_last.ContainsKey(house) || Summarise(house).Last is not { } at) return;
        using var db = Open();
        using var c = Command(db, "SELECT item, variant, min, median, quantity, sold, added FROM prices WHERE house = $h AND at >= $s ORDER BY item, variant, at",
            ("$h", house), ("$s", at / 86400 * 86400));
        using var r = c.ExecuteReader();
        var states = new Dictionary<(int, int), ItemState>();
        while (r.Read()) states[(r.GetInt32(0), r.GetInt32(1))] = new ItemState(r.GetInt64(2), r.GetInt64(3), r.GetInt32(4), r.GetDouble(5), r.GetInt32(6));
        _last[house] = (at, states);
    }

    /// <summary>Every item listed today, with its last day. Worked out once for each snapshot. Null: none yet.</summary>
    public Board? GetBoard(int house)
    {
        lock (_lock)
        {
            if (_boards.TryGetValue(house, out var ready)) return ready;
            Load(house);
            if (!_last.TryGetValue(house, out var last)) return null;
            using var db = Open();
            using var tx = db.BeginTransaction();
            using var hc = Command(db, "SELECT COALESCE(SUM(gap), 0) / 3600.0 FROM snapshots WHERE house = $h AND at > $d", ("$h", house), ("$d", last.At - 86400));
            var hours = (double)hc.ExecuteScalar()!;
            using var c = Command(db, "SELECT at, min, quantity, sold FROM prices WHERE house = $h AND item = $i AND variant = $v AND at >= $s ORDER BY at",
                ("$h", house), ("$i", 0), ("$v", 0), ("$s", last.At - 2 * 86400));
            c.Prepare();
            var lines = new List<Line>(last.States.Count);
            foreach (var ((item, variant), s) in last.States)
            {
                c.Parameters[1].Value = item;
                c.Parameters[2].Value = variant;
                double sold = 0;
                long? ago = null;
                using var r = c.ExecuteReader();
                while (r.Read())
                {
                    if (r.GetInt64(0) <= last.At - 86400) ago = r.GetInt32(2) > 0 ? r.GetInt64(1) : null;
                    else sold += r.GetDouble(3);
                }

                lines.Add(new Line(item, variant, s.Min, s.Median, s.Quantity, hours > 0 ? sold / hours * 24 : null, ago));
            }

            return _boards[house] = new Board(last.At, hours, lines);
        }
    }

    /// <summary>The prices of each item since a time, oldest first. Without the lock: it can take a while.</summary>
    public IEnumerable<((int Item, int Variant) Key, List<PriceAt> Prices)> Prices(int house, IEnumerable<(int Item, int Variant)> keys, long since)
    {
        using var db = Open();
        using var tx = db.BeginTransaction(deferred: true);
        using var c = Command(db, "SELECT at, min, median, quantity FROM prices WHERE house = $h AND item = $i AND variant = $v AND at >= $s ORDER BY at",
            ("$h", house), ("$i", 0), ("$v", 0), ("$s", since));
        c.Prepare();
        foreach (var key in keys)
        {
            c.Parameters[1].Value = key.Item;
            c.Parameters[2].Value = key.Variant;
            var prices = new List<PriceAt>();
            using (var r = c.ExecuteReader()) while (r.Read()) prices.Add(new PriceAt(r.GetInt64(0), r.GetInt64(1), r.GetInt64(2), r.GetInt32(3), true));
            yield return (key, prices);
        }
    }

    /// <summary>Every item kept, also those no longer listed.</summary>
    public List<(int Item, int Variant)> Seen(int house)
    {
        using var db = Open();
        using var c = Command(db, "SELECT DISTINCT item, variant FROM prices WHERE house = $h", ("$h", house));
        using var r = c.ExecuteReader();
        var seen = new List<(int, int)>();
        while (r.Read()) seen.Add((r.GetInt32(0), r.GetInt32(1)));
        return seen;
    }

    /// <summary>What is for sale of these items, in the last snapshot.</summary>
    public ILookup<(int Item, int Variant), Auction> Listed(int house, IReadOnlySet<(int, int)> keys) =>
        (ReadAuctions(house, Summarise(house).Last)?.Auctions ?? []).Where(a => keys.Contains((a.Item, a.Variant))).ToLookup(a => (a.Item, a.Variant));

    /// <summary>The item's rows since a time, oldest first, by variant.</summary>
    public Dictionary<int, List<Point>> History(int house, int item, long since)
    {
        using var db = Open();
        using var c = Command(db, "SELECT variant, at, min, median, quantity, sold, added FROM prices WHERE house = $h AND item = $i AND at >= $s ORDER BY variant, at",
            ("$h", house), ("$i", item), ("$s", since));
        using var r = c.ExecuteReader();
        var found = new Dictionary<int, List<Point>>();
        while (r.Read())
        {
            if (!found.TryGetValue(r.GetInt32(0), out var list)) found[r.GetInt32(0)] = list = [];
            list.Add(new Point(r.GetInt64(1), r.GetInt64(2), r.GetInt64(3), r.GetInt32(4), r.GetDouble(5), r.GetInt32(6)));
        }

        return found;
    }

    /// <summary>Blizzard's terms: nothing from its API is kept for 30 days or more.</summary>
    public void DeleteBefore(long at)
    {
        using var db = Open();
        Run(db, "DELETE FROM prices WHERE at < $at; DELETE FROM snapshots WHERE at < $at", ("$at", at));
        foreach (var file in Directory.GetFiles(_folder, "auctions-*.gz"))
        {
            if (new DateTimeOffset(File.GetLastWriteTimeUtc(file)).ToUnixTimeSeconds() < at) File.Delete(file);
        }
    }

    private string ListFile(int house) => Path.Combine(_folder, $"auctions-{house}.gz");

    /// <summary>The whole list, kept only until the next snapshot has been compared with it.</summary>
    private void WriteAuctions(int house, long at, IReadOnlyList<Auction> auctions)
    {
        var temp = ListFile(house) + ".new";
        using (var w = new BinaryWriter(new GZipStream(File.Create(temp), CompressionLevel.Fastest)))
        {
            w.Write(at);
            w.Write(auctions.Count);
            foreach (var a in auctions)
            {
                w.Write(a.Id);
                w.Write(a.Item);
                w.Write(a.Variant);
                w.Write(a.Quantity);
                w.Write(a.Unit);
                w.Write((byte)a.Left);
            }
        }

        File.Move(temp, ListFile(house), overwrite: true);
    }

    /// <returns>Null unless it is the list of the last saved snapshot.</returns>
    private (long At, List<Auction> Auctions)? ReadAuctions(int house, long? last)
    {
        if (!File.Exists(ListFile(house))) return null;
        try
        {
            using var r = new BinaryReader(new GZipStream(File.OpenRead(ListFile(house)), CompressionMode.Decompress));
            var at = r.ReadInt64();
            if (at != last) return null;
            var list = new List<Auction>();
            for (var n = r.ReadInt32(); n > 0; n--)
            {
                list.Add(new Auction(r.ReadInt64(), r.ReadInt32(), r.ReadInt32(), r.ReadInt32(), r.ReadInt64(), (TimeLeft)r.ReadByte()));
            }

            return (at, list);
        }
        catch (Exception e) when (e is InvalidDataException or EndOfStreamException)
        {
            return null; // Cut short by a power cut: this hour goes without sales estimates.
        }
    }

    private SqliteConnection Open()
    {
        var db = new SqliteConnection(_connection);
        db.Open();
        Run(db, "PRAGMA synchronous = NORMAL"); // With WAL, a power cut can lose the last snapshot but not break the file.
        return db;
    }

    private static SqliteCommand Command(SqliteConnection db, string sql, params (string Name, object Value)[] values)
    {
        var c = db.CreateCommand();
        c.CommandText = sql;
        foreach (var (name, value) in values) c.Parameters.AddWithValue(name, value);
        return c;
    }

    private static void Run(SqliteConnection db, string sql, params (string, object)[] values)
    {
        using var c = Command(db, sql, values);
        c.ExecuteNonQuery();
    }
}
