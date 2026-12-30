using System.Collections.Concurrent;
using AskBot.Planner.Core;
using Microsoft.Extensions.Options;

namespace AskBot.Planner.Service;

/// <summary>The usual price of everything in a house, worked out in the background after each snapshot. Pages use the last one ready.</summary>
public sealed class UsualPrices(AuctionStore store, BuildService builds, IOptions<PlannerOptions> options)
{
    private static readonly IReadOnlyDictionary<(int, int), UsualPrice> None = new Dictionary<(int, int), UsualPrice>();
    private readonly ConcurrentDictionary<int, (long At, bool Scans, IReadOnlyDictionary<(int, int), UsualPrice> Prices)> _ready = new();

    public IReadOnlyDictionary<(int Item, int Variant), UsualPrice> Of(int house) => _ready.TryGetValue(house, out var r) ? r.Prices : None;

    /// <summary>Does nothing if they are from the last six hours.</summary>
    public void Update(int house)
    {
        if (store.GetBoard(house) is not { } board) return;
        var mine = MyScans(builds.Market, options.Value.ApiHouses[house]);
        // It hardly moves in an hour, and a month of prices takes a while to read.
        if (_ready.TryGetValue(house, out var r) && board.At - r.At < 6 * 3600 && r.Scans == mine is not null) return;
        var first = store.Summarise(house).First ?? board.At;
        var found = new Dictionary<(int, int), UsualPrice>();
        foreach (var (key, prices) in store.Prices(house, board.Lines.Select(l => (l.Item, l.Variant)), board.At - 31 * 86400))
        {
            // Your own scans count until Blizzard's data begins.
            var before = mine?.History(key.Item, key.Variant).Where(p => p.Timestamp < first).Select(p => (p.Timestamp, p.Quantity > 0 ? p.Min : 0)) ?? [];
            if (UsualPrice.From([.. before, .. prices.Select(p => (p.At, p.Quantity > 0 ? p.Low : 0))], board.At) is not { } usual) continue;
            List<(long, long)> lowest = [.. before, .. prices.Select(p => (p.At, p.Quantity > 0 ? p.Low : 0))];
            List<(long, long)> counts = [.. (mine?.History(key.Item, key.Variant) ?? []).Where(p => p.Timestamp < first).Select(p => (p.Timestamp, (long)p.Quantity)), .. prices.Select(p => (p.At, (long)p.Quantity))];
            found[key] = usual with { Week = UsualPrice.From(lowest, board.At, 7)?.Copper, Listed = UsualPrice.ListedFrom(counts, board.At) };
        }

        _ready[house] = (board.At, mine is not null, found);
    }

    /// <summary>One item's lowest prices since eight days before a time, oldest first; 0: none listed.</summary>
    public IReadOnlyList<(long At, long Low)> Lows(int house, int item, int variant, long now)
    {
        var first = store.Summarise(house).First ?? now;
        var before = MyScans(builds.Market, options.Value.ApiHouses[house])?.History(item, variant).Where(p => p.Timestamp < first).Select(p => (p.Timestamp, p.Quantity > 0 ? p.Min : 0)) ?? [];
        return [.. before, .. store.Prices(house, [(item, variant)], now - 8 * 86400).SelectMany(p => p.Prices).Select(p => (p.At, p.Quantity > 0 ? p.Low : 0))];
    }

    /// <summary>Your own scans of one of Blizzard's houses, known by its name: "eu-forever-pve Alliance" for "Alliance".</summary>
    public static House? MyScans(Market? market, string label) =>
        market?.Houses.Values.FirstOrDefault(x => x.Name.EndsWith(" " + label, StringComparison.OrdinalIgnoreCase));
}
