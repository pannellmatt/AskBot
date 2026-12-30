using System.Collections.Concurrent;
using AskBot.Planner.Core;
using Microsoft.Extensions.Options;

namespace AskBot.Planner.Service;

/// <summary>The best buys of each house: worked out in the background after each snapshot, by a model that learns again twice a day.</summary>
public sealed class DealFinder(AuctionStore store, UsualPrices usual, BuildService builds, IOptions<PlannerOptions> options, TimeProvider time, ILogger<DealFinder> log)
{
    /// <param name="Buy">How many to buy: no more than are for sale near the lowest price, or than your share of a day's trade.</param>
    /// <param name="UpTo">The most to pay for one.</param>
    /// <param name="Cost">What those cost together now.</param>
    /// <param name="Typical">Profit on all of them, if it goes as the middle one of past dips with such a chance. Null: not tested yet.</param>
    public sealed record Deal(double Chance, int Buy, long UpTo, long Cost, double? Typical, double LeaveADay, IReadOnlyList<string> Good, IReadOnlyList<string> Bad);

    /// <param name="Tested">Null: too few past dips to learn from yet.</param>
    public sealed record Deals(long At, IReadOnlyDictionary<(int Item, int Variant), Deal> Found, DealModel.Record? Tested);

    private readonly ConcurrentDictionary<int, Deals> _ready = new();
    private readonly Dictionary<int, (DateTimeOffset At, bool Scans, DealModel? Model)> _models = [];

    public Deals? Of(int house) => _ready.GetValueOrDefault(house);

    /// <summary>Called by the collector only, one house at a time.</summary>
    public void Update(int house)
    {
        if (store.GetBoard(house) is not { } board) return;
        var mine = UsualPrices.MyScans(builds.Market, options.Value.ApiHouses[house]);
        var first = store.Summarise(house).First ?? board.At;
        var learned = false;
        if (!_models.TryGetValue(house, out var m) || m.Scans != mine is not null || time.GetUtcNow() - m.At > TimeSpan.FromHours(12))
        {
            var start = time.GetTimestamp();
            // Also what is no longer listed: without it, the model would only know the dips of what lasted.
            var past = store.Prices(house, store.Seen(house).Union(mine?.Seen ?? []), 0).SelectMany(p => Core.Deals.Past(WithScans(p.Key, p.Prices), board.At)).ToList();
            _models[house] = m = (time.GetUtcNow(), mine is not null, DealModel.Learn(past));
            learned = true;
            log.LogInformation("Auction house {House}: learned from {Dips} past dips in {Seconds:0.0} s", house, past.Count, time.GetElapsedTime(start).TotalSeconds);
        }

        if (!learned && _ready.TryGetValue(house, out var r) && r.At == board.At) return;
        var found = new Dictionary<(int, int), Deal>();
        if (m.Model is { } model)
        {
            var prices = usual.Of(house);
            var low = board.Lines.Where(l => l.Quantity >= Guesses.DipListed && prices.TryGetValue((l.Item, l.Variant), out var u) && l.Min <= u.Copper * Guesses.DipUnder)
                .Select(l => (l.Item, l.Variant)).ToHashSet();
            var listed = store.Listed(house, low);
            foreach (var (key, own) in store.Prices(house, low, board.At - 32 * 86400))
            {
                if (Core.Deals.Look(WithScans(key, own), board.At) is not { LeaveADay: >= Guesses.DipLeaves } dip || !listed.Contains(key)) continue;
                found[key] = Offer(dip, model, [.. listed[key].OrderBy(a => a.Unit)]);
            }
        }

        _ready[house] = new Deals(board.At, found, m.Model?.Tested);

        // Your own scans count until Blizzard's data begins.
        List<PriceAt> WithScans((int Item, int Variant) key, List<PriceAt> own) =>
            [.. (mine?.History(key.Item, key.Variant) ?? []).Where(p => p.Timestamp < first).Select(p => new PriceAt(p.Timestamp, p.Min, p.Median, p.Quantity, false)), .. own];
    }

    public static Deal Offer(Dip dip, DealModel model, IReadOnlyList<Auction> cheapestFirst)
    {
        var upTo = (long)(dip.Low * Guesses.DipReach);
        var most = Math.Max(1, (int)(dip.LeaveADay * Guesses.MarketShare));
        int buy = 0;
        long cost = 0;
        foreach (var a in cheapestFirst.TakeWhile(a => a.Unit <= upTo && buy < most))
        {
            var n = Math.Min(a.Quantity, most - buy);
            buy += n;
            cost += n * a.Unit;
        }

        var (good, bad) = model.Reasons(dip);
        var chance = model.Chance(dip);
        return new Deal(chance, buy, upTo, cost, cost * model.Typical(chance), dip.LeaveADay, good, bad);
    }
}
