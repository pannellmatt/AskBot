using System.Collections.Concurrent;
using System.Globalization;
using System.Text.Json;

namespace AskBot.Planner.Core;

public sealed record PricePoint(long Timestamp, long Min, long Median, int Quantity);

/// <summary>What a vendor pays for one (Auctionator has fractions: a stack's price shared out). Copper is null when no source knows the item.</summary>
public sealed record VendorPrice(double? Copper, string Source);

/// <summary>What an item sells for on the AH, and how many sell a day.</summary>
/// <param name="Thin">Too little history to trust: valued at the vendor price.</param>
/// <param name="Suffixes">Random-suffix gear: how many of its suffixes the price is the middle of. Else 0.</param>
public sealed record SalePrice(double Quote, double SoldPerDay, bool Thin, int Suffixes);

/// <summary>One auction house's history, and the prices worked out from it (cached).</summary>
public sealed class House(string name, long scan, IReadOnlyDictionary<string, string> history, IReadOnlyDictionary<string, string>? daily = null)
{
    private const int Day = 86400;

    private readonly ILookup<int, string> _keys = history.Keys.ToLookup(
        k => int.Parse(k.AsSpan(0, k.IndexOf(':') is >= 0 and var i ? i : k.Length), CultureInfo.InvariantCulture));

    private readonly ConcurrentDictionary<int, SalePrice?> _cache = new();

    public string Name => name;
    public long Scan => scan;
    public int ItemCount => history.Count;

    public SalePrice? Price(int item) => _cache.GetOrAdd(item, id =>
    {
        var all = _keys[id].Select(k => (Suffix: k.Contains(':'), Stats: Stats(Parse(history[k]), scan)))
            .Where(x => x.Stats is not null).ToList();
        if (all.Count == 0) return null;
        if (all is [{ Suffix: false }]) return all[0].Stats;
        // A drop gets any suffix, wanted or not: the middle price of them all, and the sales of those with a history.
        var quotes = all.Select(x => x.Stats!.Quote).Order().ToList();
        var known = all.Where(x => !x.Stats!.Thin).ToList();
        return new SalePrice(quotes[(quotes.Count - 1) / 2], known.Sum(x => x.Stats!.SoldPerDay), known.Count == 0, all.Count);
    });

    private readonly ILookup<int, string> _all = history.Keys.Union(daily?.Keys ?? []).ToLookup(
        k => int.Parse(k.AsSpan(0, k.IndexOf(':') is >= 0 and var i ? i : k.Length), CultureInfo.InvariantCulture));

    /// <summary>The scans of one version of an item (suffix 0: none), oldest first: one a day from before AuctionDB's recent ones, with that day's lowest price.</summary>
    public IReadOnlyList<PricePoint> History(int item, int suffix) => [.. _all[item]
        .Where(k => (k.IndexOf(':') is >= 0 and var i ? Math.Abs(int.Parse(k.AsSpan(i + 1), NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture)) : 0) == suffix)
        .SelectMany(k => (IEnumerable<PricePoint>)[.. Parse(daily?.GetValueOrDefault(k) ?? ""), .. Parse(history.GetValueOrDefault(k) ?? "")]).OrderBy(p => p.Timestamp)];

    /// <summary>Every item seen, with its random suffix (0: none).</summary>
    public IEnumerable<(int Item, int Suffix)> Seen => _all.SelectMany(g => g).Select(k => k.Split(':'))
        .Select(p => (int.Parse(p[0], CultureInfo.InvariantCulture), p.Length > 1 ? Math.Abs(int.Parse(p[1], NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture)) : 0)).Distinct();

    private readonly ConcurrentDictionary<int, IReadOnlyList<(int Suffix, double Price)>> _listed = new();

    /// <summary>Each version of the item (by random suffix; 0: none) for sale at the last scan, at its lowest price.</summary>
    public IReadOnlyList<(int Suffix, double Price)> Listed(int item) => _listed.GetOrAdd(item, id =>
    {
        var found = new List<(int, double)>();
        foreach (var key in _keys[id])
        {
            var last = Parse(history[key]).Where(p => p.Timestamp <= scan).MaxBy(p => p.Timestamp);
            if (last is null || last.Quantity <= 0 || last.Timestamp < scan - Guesses.ListedHours * 3600) continue;
            var colon = key.IndexOf(':');
            found.Add((colon < 0 ? 0 : Math.Abs(int.Parse(key.AsSpan(colon + 1), NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture)), last.Min));
        }

        return found;
    });

    /// <summary>
    /// The price and sales half of engine.js's sellStats (its parity test: Fixtures/sellstats.json): the lower of
    /// the lowest price now and the typical one, and the share of what leaves the AH each day that counts as sold.
    /// </summary>
    public static SalePrice? Stats(IReadOnlyList<PricePoint> points, long scan, double soldShare = Guesses.SoldShare)
    {
        PricePoint? now = null;
        foreach (var p in points) if (p.Timestamp <= scan && (now is null || p.Timestamp > now.Timestamp)) now = p;
        var week = points.Where(p => p.Timestamp <= scan && p.Timestamp > scan - 7 * Day).ToList();
        if (now is null || week.Count == 0) return null;

        var three = MedianLow(points, scan, 3);
        var fortnight = MedianLow(points, scan, 14);
        var typical = three is null ? fortnight : fortnight is null ? three : Math.Min(three.Value, fortnight.Value);
        typical ??= Middle(week);

        var (gone, days) = Flow(week);
        var thin = week.Count < 4 || days < 1;
        var lastDay = week.Where(p => p.Timestamp > scan - Day).ToList();
        var recent = Flow(lastDay);
        if (lastDay.Count >= 3 && recent.Days >= 0.25) (gone, days) = recent;
        return new SalePrice(Math.Min(now.Min, typical.Value), thin ? 0 : gone / days * soldShare, thin, 0);
    }

    private static (double Gone, double Days) Flow(List<PricePoint> list)
    {
        double gone = 0;
        for (var i = 1; i < list.Count; i++) gone += Math.Max(0, list[i - 1].Quantity - list[i].Quantity);
        return (gone, list.Count > 1 ? (list[^1].Timestamp - list[0].Timestamp) / (double)Day : 0);
    }

    private static long? MedianLow(IReadOnlyList<PricePoint> points, long scan, int days)
    {
        var list = points.Where(p => p.Timestamp <= scan && p.Timestamp > scan - days * Day).ToList();
        return list.Count < 3 ? null : Middle(list);
    }

    private static long Middle(List<PricePoint> list) => list.Select(p => p.Min).Order().ElementAt(list.Count / 2);

    private static List<PricePoint> Parse(string text)
    {
        var list = new List<PricePoint>();
        var span = text.AsSpan();
        Span<Range> part = stackalloc Range[5];
        foreach (var r in span.Split(' '))
        {
            var row = span[r];
            if (row.Split(part, ',') != 4) continue;
            list.Add(new PricePoint(Num(row[part[0]]), Num(row[part[1]]), Num(row[part[2]]), (int)Num(row[part[3]])));
        }

        return list;

        static long Num(ReadOnlySpan<char> s) => long.Parse(s, NumberStyles.None, CultureInfo.InvariantCulture);
    }
}

/// <summary>prices.json, written by build.lua: every item's auction history, the vendor prices seen in game, and your own kills and loot.</summary>
public sealed class Market
{
    private readonly Dictionary<int, double> _askBot;
    private readonly Dictionary<int, double> _auctionator;
    private readonly Dictionary<int, double[]> _lots;
    private readonly Dictionary<int, double> _sellers;

    private Market(Dictionary<string, House> houses, Dictionary<int, double> askBot, Dictionary<int, double> auctionator, Played played, IReadOnlyList<WornGear> worn,
        Dictionary<int, double[]> lots, IReadOnlyList<Crafter> crafters, Trades trades, Dictionary<int, double> sellers)
    {
        Crafters = crafters;
        Trades = trades;
        _sellers = sellers;
        _lots = lots;
        Played = played;
        Worn = worn;
        Houses = houses;
        _askBot = askBot;
        _auctionator = auctionator;
    }

    public Played Played { get; }

    public IReadOnlyList<Crafter> Crafters { get; }
    public Trades Trades { get; }

    /// <summary>What a vendor asks for one of a crafting material, without limit. Null: none sells it.</summary>
    public long? Seller(int item) => _sellers.TryGetValue(item, out var price) ? (long)Math.Ceiling(price) : null;

    /// <summary>What each character wore at its last logout or /reload, the last one first.</summary>
    public IReadOnlyList<WornGear> Worn { get; }

    public IReadOnlyDictionary<string, House> Houses { get; }

    /// <summary>What AskBot knows you still have of an item you bought or crafted, on all characters, and its average cost. Null: nothing.</summary>
    public (int Count, long Each)? Holding(int item) =>
        _lots.TryGetValue(item, out var l) && l is [> 0 and var n, var cost] ? ((int)n, (long)Math.Round(cost / n)) : null;

    /// <summary>The house asked for, else the one with the most items.</summary>
    public House? Find(string? name) =>
        name is not null && Houses.TryGetValue(name, out var house) ? house : Houses.Values.MaxBy(h => h.ItemCount);

    /// <summary>
    /// The first positive price of: AskBot in game, Auctionator, forever-db. A 0 counts only if nobody has more, because
    /// some Forever gear has sell price 0 in the game's own table.
    /// </summary>
    public VendorPrice Vendor(int item, long? foreverDb)
    {
        (double? Copper, string Source)[] sources =
        [
            (_askBot.TryGetValue(item, out var a) ? a : null, "AskBot"),
            (_auctionator.TryGetValue(item, out var b) ? b : null, "Auctionator"),
            (foreverDb, "forever-db"),
        ];
        var best = sources.FirstOrDefault(s => s.Copper > 0);
        if (best.Copper is null) best = sources.FirstOrDefault(s => s.Copper is not null);
        return new VendorPrice(best.Copper, best.Source ?? "unknown");
    }

    public static Market Parse(ReadOnlySpan<byte> json)
    {
        var file = JsonSerializer.Deserialize<File>(json, JsonSerializerOptions.Web) ?? throw new JsonException("prices.json is empty");
        return new Market(file.Houses.ToDictionary(h => h.Key, h => new House(h.Key, h.Value.Scan, h.Value.Items, h.Value.Daily)), file.Askbot, file.Auctionator,
            Played.From(file.Played), [.. (file.Worn ?? []).Select(w => w.ToGear()).OrderByDescending(w => w.SavedAt)], file.Lots ?? [],
            [.. (file.Crafters ?? []).Select(c => new Crafter(c.Name, c.Prof, c.Rank, [.. c.Recipes.Select(r => new Recipe(r.Item, Math.Max(1, r.Made), r.Name, Pairs(r.Mats)))]))],
            new Trades((file.Recipes ?? []).Select(r => (r.Prof, r.Item, r.Teacher, (IReadOnlyList<int>)r.Mats))), file.Sellers ?? []);

        static IReadOnlyList<(int, int)> Pairs(int[] flat) => [.. flat.Chunk(2).Where(p => p is [_, > 0]).Select(p => (p[0], p[1]))];
    }

    private sealed record File(Dictionary<string, HouseFile> Houses, Dictionary<int, double> Askbot, Dictionary<int, double> Auctionator,
        Played.File? Played, List<WornFile>? Worn, Dictionary<int, double[]>? Lots = null,
        List<CrafterFile>? Crafters = null, List<TradeFile>? Recipes = null, Dictionary<int, double>? Sellers = null);

    private sealed record CrafterFile(string Name, string Prof, int Rank, List<RecipeFile> Recipes);
    private sealed record RecipeFile(int Item, int Made, string Name, int[] Mats);
    private sealed record TradeFile(string Prof, int Item, int Teacher, int[] Mats);

    private sealed record WornFile(string Name, string Class, string Side, string Spec, int Level, long At, Dictionary<int, string> Items,
        Dictionary<int, PlainGear> Plain, List<string> Skills, List<int> Quests, Dictionary<string, int>? Ranks = null)
    {
        public WornGear ToGear() => new(Name, Class, Side switch { "Alliance" => 'A', "Horde" => 'H', _ => null }, Level, Spec.Length > 0 ? Spec : null, At,
            Items, Plain, Skills.ToHashSet(), Quests.ToHashSet(), Ranks);
    }

    private sealed record HouseFile(long Scan, Dictionary<string, string> Items, Dictionary<string, string>? Daily = null);
}
