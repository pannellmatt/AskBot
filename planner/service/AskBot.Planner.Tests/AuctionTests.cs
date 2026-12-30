using System.Net;
using System.Net.Http.Headers;
using AskBot.Planner.Core;
using AskBot.Planner.Service;
using Microsoft.Extensions.Options;

namespace AskBot.Planner.Tests;

public sealed class AuctionTests : IDisposable
{
    private const long T0 = 1798648564; // 2026-12-30 16:36 UTC
    private readonly string _folder = Directory.CreateTempSubdirectory("askbot-auctions-").FullName;

    private IOptions<PlannerOptions> Settings => Options.Create(new PlannerOptions { DataFolder = _folder });

    public void Dispose() => Directory.Delete(_folder, recursive: true);

    private static Auction A(long id, int quantity, long unit, TimeLeft left = TimeLeft.Long, int item = 10, int variant = 0) =>
        new(id, item, variant, quantity, unit, left);

    [Fact]
    public void Prices_are_per_unit_and_the_median_is_by_quantity()
    {
        var s = AuctionReducer.Reduce([A(1, 1, 50), A(2, 10, 80), A(3, 2, 500), A(4, 1, 7, variant: 99)], null, default);
        Assert.Equal(new ItemState(50, 80, 13, 0, 0), s[(10, 0)]);
        Assert.Equal(new ItemState(7, 7, 1, 0, 0), s[(10, 99)]);
    }

    [Fact]
    public void Sales_are_estimated_from_what_left()
    {
        Auction[] before = [A(1, 20, 5), A(2, 10, 5, TimeLeft.Long), A(3, 10, 5, TimeLeft.Medium), A(4, 3, 5, item: 11)];
        var s = AuctionReducer.Reduce([A(1, 15, 5), A(9, 4, 6)], before, TimeSpan.FromHours(1));
        // 5 bought from a stack, 10 x 80% that couldn't have expired, 10 x 60% that might have.
        Assert.Equal(5 + 8 + 6, s[(10, 0)].Sold, 6);
        Assert.Equal(4, s[(10, 0)].Added);
        Assert.Equal(new ItemState(0, 0, 0, 2.4, 0), s[(11, 0)] with { Sold = Math.Round(s[(11, 0)].Sold, 6) });
    }

    [Fact]
    public void Only_changes_are_stored_and_gone_items_end()
    {
        var store = new AuctionStore(Settings);
        Assert.Equal(2, store.Save(1, T0, [A(1, 5, 100), A(2, 1, 9, item: 11)]));
        Assert.Equal(0, store.Save(1, T0 + 3600, [A(1, 5, 100), A(2, 1, 9, item: 11)]));
        Assert.Equal(2, store.Save(1, T0 + 7200, [A(1, 2, 100)]));
        Assert.Equal([(10, 0), (11, 0)], store.Seen(1));
        Assert.Equal([5, 2], store.History(1, 10, 0)[0].Select(p => p.Quantity));
        Assert.Equal([1, 0], store.History(1, 11, 0)[0].Select(p => p.Quantity));
        Assert.Equal(3, store.History(1, 10, 0)[0][1].Sold);
        // Three hours later: too far apart for sales, but what's gone still ends.
        store.Save(1, T0 + 18000, [A(7, 1, 1, item: 12)]);
        Assert.Equal(new AuctionStore.Point(T0 + 18000, 0, 0, 0, 0, 0), store.History(1, 10, 0)[0][^1]);
        Assert.Equal(new AuctionStore.Summary(T0, T0 + 18000, 4, 2), store.Summarise(1));
    }

    [Fact]
    public void Two_hours_with_the_same_sales_both_count_and_the_board_adds_them_up()
    {
        var store = new AuctionStore(Settings);
        store.Save(1, T0, [A(1, 5, 100), A(2, 4, 9, item: 11)]);
        store.Save(1, T0 + 3600, [A(1, 5, 100), A(3, 5, 9, item: 11)]);
        store.Save(1, T0 + 7200, [A(1, 5, 100), A(4, 5, 9, item: 11), A(5, 1, 7, item: 12, variant: 3)]);
        store.Save(1, T0 + 10800, [A(1, 5, 100), A(6, 5, 9, item: 11)]);
        Assert.Equal([0, 3.2, 4, 4], store.History(1, 11, 0)[0].Select(p => Math.Round(p.Sold, 6)));
        // The same from memory and after a restart; the sold-out item stays, with none listed.
        foreach (var s in new[] { store, new AuctionStore(Settings) })
        {
            var board = s.GetBoard(1)!;
            Assert.Equal((T0 + 10800, 3.0), (board.At, board.Hours));
            Assert.Equal([10, 11, 12], board.Lines.Select(l => l.Item).Order());
            Assert.Equal(11.2 / 3 * 24, board.Lines.Single(l => l.Item == 11).SoldPerDay!.Value, 6);
            Assert.Equal(0, board.Lines.Single(l => l.Item == 12).Quantity);
        }

        store.Save(1, T0 + 90000, [A(1, 5, 70)]);
        Assert.Equal(100, store.GetBoard(1)!.Lines.Single(l => l.Item == 10).MinDayAgo);
    }

    [Fact]
    public void The_watchlist_is_kept_and_knows_your_profit()
    {
        var lotus = new Watch(1, 13468, 0, 10, 80000, 120000);
        Assert.True(new WatchList(Settings).Set(new Watch(1, 5, 0, null, null, null)));
        Assert.True(new WatchList(Settings).Set(lotus with { Bought = 4 }));
        Assert.True(new WatchList(Settings).Set(lotus)); // The same item: replaced.
        Assert.Equal([5, 13468], new WatchList(Settings).Read().Select(w => w.Item));
        Assert.Equal(10 * (100000 * 0.95 - 80000), lotus.Profit(100000)!.Value, 6);
        Assert.Null((lotus with { Paid = null }).Profit(100000));
        new WatchList(Settings).Remove(new Watch(1, 5, 0, null, null, null));
        Assert.Equal(lotus, Assert.Single(new WatchList(Settings).Read()));

        var market = Market.Parse("""{"houses":{},"askbot":{},"auctionator":{},"lots":{"13468":[5,409835]}}"""u8);
        var empty = lotus with { Bought = null, Paid = null };
        Assert.Equal(empty with { Bought = 5, Paid = 81967 }, empty.Filled(market.Holding(13468)));
        Assert.Equal(lotus, lotus.Filled(market.Holding(13468))); // What you typed wins.
        Assert.Equal(empty with { Variant = 7 }, (empty with { Variant = 7 }).Filled(market.Holding(13468)));
        Assert.Equal(empty, empty.Filled(market.Holding(1)));

        var even = lotus with { Paid = 81967 };
        Assert.Equal(86282, even.BreakEven);
        Assert.True(even.Profit(86282) >= 0 && even.Profit(86281) < 0);
        Assert.Null((lotus with { Paid = null }).BreakEven);

        Assert.True(lotus.Valid);
        Assert.False((lotus with { Bought = 0 }).Valid);
        Assert.False((lotus with { Bought = -1, Paid = null }).Valid);
        Assert.False((lotus with { Paid = -1 }).Valid);
        Assert.False((lotus with { Target = 0 }).Valid);
        Assert.False((lotus with { Item = 0 }).Valid);
    }

    [Fact]
    public void The_usual_price_is_the_middle_over_time_and_ignores_what_just_happened()
    {
        const int hour = 3600, day = 86400;
        // 100 for most of the week, a day at 300, a day of none listed, and a crash an hour ago.
        List<(long, long)> lows = [.. Enumerable.Range(0, 4).Select(i => (T0 - (7 - i) * day, 100L)), (T0 - 3 * day, 300), (T0 - 2 * day, 0), (T0 - day, 110), (T0 - hour, 20)];
        Assert.Equal(new UsualPrice(100, true), UsualPrice.From(lows, T0));
        // Swinging between two prices: no steady usual one.
        Assert.False(UsualPrice.From([.. Enumerable.Range(0, 7).Select(i => (T0 - (7 - i) * day, i % 2 == 0 ? 100L : 200L))], T0)!.Value.Steady);
        // One scan counts for about a day, so it isn't enough.
        Assert.Null(UsualPrice.From([(T0 - 5 * day, 100)], T0));
        Assert.Null(UsualPrice.From([], T0));
    }

    private const int Hour = 3600, Day = 86400;

    /// <summary>A week of scans at the usual price of 10,000, then a dip, then what came after.</summary>
    private static List<PriceAt> Week(long low, int listed, long after, long start = T0) =>
        [.. Enumerable.Range(0, 21).Select(i => new PriceAt(start - 7 * Day + i * 8 * Hour, 10000, 11000, i % 2 == 0 ? 40 : 20, false)),
            new(start, low, 9000, listed, false), new(start + 24 * Hour, after, after, 30, false)];

    [Fact]
    public void A_dip_is_judged_only_on_what_was_known_then()
    {
        var series = Week(6000, 10, 9900);
        var dip = Deals.Look(series, T0)!;
        Assert.Equal((6000, 10000), (dip.Low, dip.Usual));
        Assert.Equal(0.6, dip.AgainstLowest, 6);
        Assert.True(dip.LeaveADay > 20);
        // The future changes nothing.
        Assert.Equal(dip.Signals, Deals.Look(series[..^1], T0)!.Signals);
        // Not cheap enough, too few listed, or not worth it.
        Assert.Null(Deals.Look(Week(9000, 10, 1), T0));
        Assert.Null(Deals.Look(Week(6000, 4, 1), T0));
        Assert.Null(Deals.Look([.. series.Select(p => p with { Low = p.Low / 10 })], T0));
        // A price of 0 isn't one: it must not spoil the signals.
        Assert.All(Deals.Look([series[0] with { At = series[0].At - 1, Low = 0, Median = 0 }, .. series[1..]], T0)!.Signals, x => Assert.True(double.IsFinite(x)));

        var past = Assert.Single(Deals.Past(series, T0 + 48 * Hour));
        Assert.Equal(9900 * 0.99 * 0.95 / 6000 - 1, past.Result()!.Value, 6);
        Assert.Null(past.Result(T0 + 24 * Hour)); // Not seen yet by then.
        Assert.Empty(Deals.Past(series, T0 + 23 * Hour));
    }

    [Fact]
    public void Hourly_prices_hold_until_they_change_but_a_scan_knows_only_its_moment()
    {
        var series = Week(6000, 10, 9900)[..^1];
        Assert.Empty(Deals.Past(series, T0 + 48 * Hour)); // Never seen again: nobody knows.
        var watched = series.Select(p => p with { Watched = true }).ToList();
        watched.Add(new PriceAt(T0 + 20 * Hour, 8000, 8000, 5, true));
        Assert.Equal(8000 * 0.99 * 0.95 / 6000 - 1, Deals.Past(watched, T0 + 48 * Hour).Last(p => p.Dip.At == T0).Result()!.Value, 6);
    }

    [Fact]
    public void The_model_learns_which_dips_come_back_and_is_tested_on_days_it_had_not_seen()
    {
        // Deep dips come back, shallow ones fall further, over six days.
        var past = Enumerable.Range(0, 1200).SelectMany(i =>
        {
            var deep = i % 2 == 0;
            var at = T0 + i % 6 * Day + i;
            return Deals.Past(Week(deep ? 5000 + i : 8000 + i % 400, 10, deep ? 10000 : 7000, at), at + 48 * Hour);
        }).ToList();
        Assert.Null(DealModel.Learn(past[..100]));
        var model = DealModel.Learn(past)!;
        var good = Deals.Look(Week(5500, 10, 1), T0)!;
        Assert.True(model.Chance(good) > 0.8);
        Assert.True(model.Chance(Deals.Look(Week(8300, 10, 1), T0)!) < 0.2);
        Assert.Contains("45% under usual", model.Reasons(good).Good);
        Assert.Equal((1200, 3), (model.Tested.Learned, model.Tested.Days)); // 200 a day, known a day later: only the fourth day has 300 before it.
        Assert.Equal(1, model.Tested.Bands[0].Won);

        // 20 or more leave a day, so 30% of that at most, and only what is near the lowest price.
        var deal = DealFinder.Offer(good, model, [A(1, 2, 5500), A(2, 1, 5700), A(3, 50, 5800)]);
        Assert.Equal((3, 5775, 16700), (deal.Buy, deal.UpTo, deal.Cost));
        Assert.Equal(16700 * model.Tested.Bands[0].Middle, deal.Typical!.Value, 6);
        Assert.Equal((int)(good.LeaveADay * 0.3), DealFinder.Offer(good, model, [A(1, 900, 5500)]).Buy);
    }

    [Fact]
    public void Advice_puts_the_target_first_and_never_calls_a_loss_a_sale()
    {
        var have = new Watch(1, 10, 0, 5, 9500, null); // Break-even 10,000.
        Assert.Equal("Sell", (have with { Target = 9000 }).Advice(9000, null, null, null).Do);
        Assert.Equal("Sell", have.Advice(13000, 1.4, null, null).Do);
        Assert.Equal("Consider selling", have.Advice(9900, 1.4, null, null).Do);
        Assert.Equal("Hold", have.Advice(7000, 0.7, 0.66, null).Do);
        Assert.Equal("Falling", have.Advice(7000, 0.7, 0.3, null).Do);
        Assert.Equal("Could sell", have.Advice(10000, 1, null, 0.5).Do);
        Assert.Contains("hasn't been at your break-even", have.Advice(9000, 1, null, 0).Why);
        Assert.Equal("None listed", have.Advice(null, null, null, null).Do);
        var not = new Watch(1, 10, 0, null, null, null);
        Assert.Equal(["Don't buy", "Could buy", "Don't buy yet", "Wait"],
            new[] { not.Advice(9, 1.4, null, null), not.Advice(9, 0.7, 0.66, null), not.Advice(9, 0.7, 0.3, null), not.Advice(9, 1, null, null) }.Select(a => a.Do));

        // Three days at 100, one at 200: a quarter of the time at 150 or more.
        List<(long, long)> lows = [(T0 - 4 * Day, 100), (T0 - 3 * Day, 100), (T0 - 2 * Day, 100), (T0 - Day, 200)];
        Assert.Equal(0.25, UsualPrice.ShareAtLeast(lows, T0, 150)!.Value, 6);
        Assert.Null(UsualPrice.ShareAtLeast(lows[3..], T0, 150));
    }

    [Fact]
    public void A_craft_counts_all_its_mats_and_the_lower_price()
    {
        var recipe = new Recipe(10, 1, "Gizmo", [(1, 2), (2, 1)]);
        var usual = new UsualPrice(10000, true) { Listed = 40 };
        Dictionary<int, IReadOnlyList<(long, int)>> ah = new() { [1] = [(100, 3), (200, 50)], [2] = [(500, 1), (900, 9)] };
        CraftOffer? Of(long? lowest, int quantity, double sold) => CraftOffer.Of(recipe, lowest, quantity, usual, sold, i => i == 2 ? 600 : null, i => ah.GetValueOrDefault(i) ?? []);
        // 3 crafts: 6 of the first (3 at 100, 3 at 200), and 1 at 500 before the vendor's 600 for the other 2.
        var o = Of(20000, 20, 10)!;
        Assert.Equal((3, (900 + 1700) / 3.0), (o.Make, o.Mats));
        Assert.Equal(20000 * 0.99 * 0.95 - o.Mats, o.Now!.Value, 6);
        Assert.Equal(10000 * 0.99 * 0.95 - o.Mats, o.Safe, 6);
        Assert.True(o is { Low: true, Price: 2, Supply: 0.5, Pays: true, MatsPrice: null });
        Assert.True(Of(10000, 21, 10) is { Low: false });
        // None listed is the shortest supply there is, and only the usual price says anything.
        Assert.True(Of(null, 0, 0) is { Low: true, Now: null, Make: 1, Pays: true, Price: null });
        // Mats against usual: the cheapest of each now (2 x 100 + 500) against 2 x 200 and the vendor's 600.
        Assert.Equal(700.0 / 1000, CraftOffer.Of(recipe, 9000, 20, usual, 10, i => i == 2 ? 600 : null, i => ah[i], i => i == 1 ? 200 : 900)!.MatsPrice);
        // A few copper in all isn't worth it.
        Assert.False(CraftOffer.Of(recipe, 200, 9, new UsualPrice(200, true), 0, _ => 10, _ => [])!.Pays);
        // A price under the mats doesn't pay, whatever is usual.
        Assert.False(Of(700, 5, 1)!.Pays);
        // Never more than the mats for sale: 53 of the first make 26. And not at all without any.
        Assert.Equal(Guesses.MostCrafts, Of(10000, 20, 1000)!.Make);
        ah[1] = [(100, 5)];
        Assert.Equal(2, Of(10000, 20, 1000)!.Make);
        ah.Remove(1);
        Assert.Null(Of(10000, 20, 10));
    }

    [Theory]
    [InlineData(1.8, 1.0, 1.0, "Sell now", "8 in 10")]
    [InlineData(1.4, 1.5, 1.0, "Sell now", "6 in 10")]
    [InlineData(1.2, 1.0, 1.0, "Sell soon", "20% over")]
    [InlineData(1.0, 0.8, 1.0, "Make now", "Mats are 20% under usual")]
    [InlineData(1.0, 1.0, 1.0, "Fine to make", "about the usual")]
    [InlineData(1.0, 1.3, 1.0, "Wait for mats", "Mats are 30% over usual")]
    [InlineData(0.6, 0.8, 0.5, "Make now, sell later", "7 in 10")]
    [InlineData(0.6, 1.0, 1.0, "Hold", "6 in 10")]
    [InlineData(0.6, null, 2.0, "Hold", "only half")]
    [InlineData(0.6, 1.3, 1.0, "Wait", "40% under")]
    [InlineData(null, 1.0, 0.0, "Make and list", "None are listed")]
    [InlineData(null, 1.3, 0.0, "Wait for mats", "None are listed")]
    public void Craft_advice_weighs_the_price_against_the_mats(double? price, double? mats, double supply, string expected, string why)
    {
        var advice = new CraftOffer(20, 100, 50, 50, supply <= 0.5, price, mats, supply).Advice;
        Assert.Equal(expected, advice.Do);
        Assert.Contains(why, advice.Why);
    }

    [Theory]
    [InlineData(1.8, "Sell yours now")]
    [InlineData(1.2, "Sell yours soon")]
    [InlineData(1.0, "Don't make more")]
    [InlineData(0.6, "Hold yours")]
    [InlineData(null, "Don't make more")]
    public void A_craft_that_loses_money_is_never_one_to_make(double? price, string expected)
    {
        var advice = new CraftOffer(20, 100, -50, -50, false, price, 0.5, 1).Advice;
        Assert.Equal(expected, advice.Do);
        Assert.Contains("Making more doesn't pay", advice.Why);
    }

    [Theory]
    [InlineData(1.0, 0, 1, 48, 20, "Make now")]
    [InlineData(1.0, 0, 1, 5, 10, "Make now")] // Too few hours of sales.
    [InlineData(0.6, 0, 1, 48, 10, "Make now, sell later")]
    [InlineData(0.6, 0, 1, 5, 5, "Make now, sell later")]
    [InlineData(1.0, 5, 2, 48, 18, "Make now")] // 5 are two and a half crafts of 2.
    [InlineData(1.0, 21, 1, 48, 0, "Sell yours first")]
    [InlineData(1.4, 21, 1, 48, 0, "Sell yours now")]
    [InlineData(0.6, 21, 1, 48, 0, "Hold yours")]
    public void How_many_to_make_allows_for_the_wait_the_hours_and_what_you_have(double price, int have, int made, double hours, int make, string expected)
    {
        var offer = new CraftOffer(20, 100, 60, 60, false, price, 0.8, 1);
        Assert.Equal(make, offer.Suggest(have, made, hours));
        Assert.Equal(expected, offer.AdviceFor(have, made, hours).Do);
        Assert.Equal(1, (offer with { Make = 1, Now = 2000, Usual = 2000 }).Suggest(0, 1, 1)); // Never halved to none.
        Assert.Equal(0, (offer with { Now = -5 }).Suggest(0, 1, 48));
    }

    [Fact]
    public void Crafting_for_a_vendor_stops_when_the_mats_cost_too_much()
    {
        // Linen Bag, 30 December: 3 bolts and 3 thread, for 2s. Bolts are 46c, or two cloth.
        const int cloth = 2589, bolt = 2996, thread = 2320;
        var bag = new Recipe(4238, 1, "Linen Bag", [(bolt, 3), (thread, 3)]);
        var bolts = new Dictionary<int, Recipe> { [bolt] = new(bolt, 1, "Bolt of Linen Cloth", [(cloth, 2)]), [4238] = bag };
        Dictionary<int, IReadOnlyList<(long, int)>> ah = new() { [cloth] = [(19, 12), (24, 6), (40, 500)], [bolt] = [(46, 3), (70, 90)], [thread] = [(12, 99)] };
        VendorRun? Of(double pays, Dictionary<int, Recipe> own) => VendorRun.Of(bag, pays, own, i => i == thread ? 10 : null, i => ah.GetValueOrDefault(i) ?? []);

        // Two bags at 144c, one at 174c (cloth at 24c), one at 168c (the bolts at 46c, cheaper than that cloth): the next would cost 270c.
        var run = Of(200, bolts)!;
        Assert.Equal((4, 200.0, false), (run.Crafts, run.Pays, run.Capped));
        Assert.Equal(4 * 200 - (144 + 144 + 168 + 174), run.Total, 6);
        Assert.Equal((cloth, 28L), run.Limit); // (200 - 30) / 6
        Assert.Equal([(bolt, 3, false), (cloth, 18, false), (thread, 12, true)], run.Buy.OrderByDescending(b => b.Item == bolt).ThenBy(b => b.Item == thread));
        Assert.Equal([(bolt, 9)], run.Make);

        // Without the bolt recipe: only the three listed at 46c.
        Assert.Equal((1, (bolt, 56L)), (Of(200, [])!.Crafts, Of(200, [])!.Limit!.Value));
        // The character who can make the bolts does better; nobody at all when it doesn't pay, or nobody knows it.
        (string Who, VendorRun Run)? Best(double each, params string[] who) => VendorRun.Best(who.Select(w => (w, bag)), each, w => w == "Tailor" ? bolts : [], i => i == thread ? 10 : null, i => ah.GetValueOrDefault(i) ?? []);
        Assert.Equal(("Tailor", 4), (Best(200, "Other", "Tailor")!.Value.Who, Best(200, "Tailor", "Other")!.Value.Run.Crafts));
        Assert.Null(Best(20, "Other", "Tailor"));
        Assert.Null(Best(200));
        Assert.Null(Best(200, "Other")); // 32c in all.
        // Under 5% on the mats isn't worth it, and what can't be bought can't be made.
        Assert.Null(Of(150, bolts));
        ah.Remove(cloth);
        ah.Remove(bolt);
        Assert.Null(Of(9999, bolts));
        // Only vendor mats: no limit but ours.
        var easy = VendorRun.Of(new Recipe(1, 2, "Pair", [(thread, 1)]), 10, bolts, _ => 10, _ => [])!;
        Assert.Equal((Guesses.MostVendored, true, 10.0, null), (easy.Crafts, easy.Capped, easy.Profit, easy.Limit));
        // Two that are made from each other don't go round for ever.
        var loop = new Dictionary<int, Recipe> { [1] = new(1, 1, "A", [(2, 1)]), [2] = new(2, 1, "B", [(1, 1)]) };
        Assert.Null(VendorRun.Of(new Recipe(3, 1, "C", [(1, 1)]), 100, loop, _ => null, _ => []));
    }

    [Fact]
    public void A_vendor_that_pays_more_than_the_auction_house_changes_the_advice()
    {
        var offer = new CraftOffer(20, 150, 38, 37, false, 1, 1, 1); // The auction house brings 188.
        var run = new VendorRun(5, 144, 200, null, [], []);
        Assert.Equal("Make for a vendor", offer.VendorAdvice(200, run, 0)!.Do);
        Assert.Equal("Vendor yours", offer.VendorAdvice(200, null, 3)!.Do);
        Assert.Null(offer.VendorAdvice(200, null, 0));
        Assert.Null(offer.VendorAdvice(180, run, 3));
        Assert.Null(offer.VendorAdvice(null, null, 3));
        Assert.Null((offer with { Now = 400 }).VendorAdvice(200, run, 3)); // Today's price is better.
    }

    [Fact]
    public void A_jump_with_hardly_any_left_is_a_gap_and_a_falling_price_counts_from_the_week()
    {
        // SAF-T Jumbo Dynamite, 30 December: 40s all afternoon, then 5 left at 1g 75s, then 251 at 40s.
        var usual = new UsualPrice(7096, true) { Week = 4900, Recent = 4400, Listed = 367 };
        CraftOffer Of(long lowest, int quantity) => CraftOffer.Of(new Recipe(1, 1, "SAF-T Jumbo Dynamite", [(2, 1)]), lowest, quantity, usual, 1900, _ => 3623, _ => [])!;
        var gap = Of(17546, 5);
        Assert.Equal(("Brief gap", 0, "Brief gap"), (gap.Advice.Do, gap.Suggest(0, 1, 48), gap.AdviceFor(30, 1, 48).Do));
        Assert.Equal(4900 * 0.99 * 0.95 - 3623, gap.Safe, 6);
        Assert.False(Of(17546, 19).Gap); // More than a few: a real jump.
        Assert.False(Of(4500, 5).Gap); // Few left, but no jump.
        Assert.False((usual with { Listed = 10 }).IsGap(17546, 1) || (usual with { Listed = null }).IsGap(17546, 1) || usual.IsGap(null, 0)); // Always scarce, or not known.
        Assert.Equal(7096, (usual with { Week = 9000 }).Fair);
        Assert.Equal(7096, (usual with { Week = null }).Fair);
    }

    [Fact]
    public void Items_go_under_the_profession_that_makes_them_and_mats_apart()
    {
        var trades = new Trades([("Tailoring", 10, 20, [1, 2]), ("Alchemy", 11, 0, [1]), ("Enchanting", 0, 21, [2])]);
        Assert.Equal(["Alchemy", "Enchanting", "Tailoring"], trades.Names);
        Assert.Equal(["Tailoring", "Tailoring", "Enchanting", Trades.Materials, Trades.Other], new[] { 10, 20, 21, 1, 99 }.Select(trades.Group));
        Assert.True(trades.Any(1, new HashSet<string> { "Alchemy" }));
        Assert.False(trades.Any(2, new HashSet<string> { "Alchemy" }));
        Assert.Equal(Trades.Other, trades.Group(0)); // An enchant makes nothing.
    }

    [Fact]
    public void Usually_listed_counts_the_times_there_were_none()
    {
        Assert.Equal(0, UsualPrice.ListedFrom([(T0 - 4 * Day, 5), (T0 - 3 * Day, 0), (T0 - 2 * Day, 0), (T0 - Day, 0)], T0));
        Assert.Null(UsualPrice.ListedFrom([(T0 - Day, 5)], T0));
    }

    [Fact]
    public void A_restart_still_compares_and_a_new_day_and_old_data_are_handled()
    {
        new AuctionStore(Settings).Save(1, T0, [A(1, 5, 100)]);
        var store = new AuctionStore(Settings);
        store.Save(1, T0 + 3600, [A(1, 3, 100)]);
        Assert.Equal(2, store.History(1, 10, 0)[0][1].Sold);
        Assert.Equal(1, store.Save(1, T0 + 86400, [A(1, 3, 100)])); // Nothing changed, but it's a new day.
        store.DeleteBefore(T0 + 3601);
        Assert.Equal(T0 + 86400, Assert.Single(store.History(1, 10, 0)[0]).At);
        Assert.Equal(1, store.Summarise(1).Snapshots);
    }

    [Fact]
    public async Task The_client_reads_both_lists_renews_a_refused_token_and_sees_no_change()
    {
        await File.WriteAllTextAsync(Path.Combine(_folder, "blizzard.json"), """{"client_id":"a","client_secret":"b"}""");
        var at = DateTimeOffset.FromUnixTimeSeconds(T0);
        var web = new FakeWeb(at);
        using var client = new BlizzardClient(Settings, web, TimeProvider.System);
        var s = (await client.GetAsync(111, null, default))!;
        Assert.Equal(at, s.At);
        Assert.Equal([new Auction(1, 9777, 12725, 2, 1650, TimeLeft.Long), new Auction(3, 8165, 0, 4, 500, TimeLeft.Medium)], s.Auctions);
        Assert.Equal(2, web.Tokens);
        Assert.Null(await client.GetAsync(111, at, default));
    }

    [Fact]
    public async Task What_is_saved_is_worked_out_even_when_Blizzard_cannot_be_reached()
    {
        await using var app = PlannerApp.Create(new Dictionary<string, string?>
        {
            ["Planner:DataFolder"] = _folder, ["Planner:PlannerFolder"] = _folder, ["Planner:WowFolder"] = _folder, ["Planner:ApiHouses:111"] = "Alliance",
        });
        T Get<T>() where T : notnull => (T)app.Services.GetService(typeof(T))!;
        for (var i = 0; i < 4; i++) Get<AuctionStore>().Save(111, T0 + i * Day, [A(1, 5, 100)]);
        // Without blizzard.json it can't sign in, so nothing is asked of Blizzard.
        var collector = Get<AuctionCollector>();
        await collector.StartAsync(default);
        for (var i = 0; i < 200 && (Get<UsualPrices>().Of(111).Count == 0 || collector.Error(111) is null); i++) await Task.Delay(50);
        await collector.StopAsync(default);
        Assert.Equal(100, Get<UsualPrices>().Of(111)[(10, 0)].Copper);
        Assert.NotNull(collector.Error(111));
    }

    [Fact]
    public async Task Crafts_for_a_vendor_are_found_from_the_saved_data()
    {
        Directory.CreateDirectory(Path.Combine(_folder, "data"));
        await File.WriteAllTextAsync(Path.Combine(_folder, "data", "data.js"), "window.PLANNER_DATA={built:123,names:{}};\n");
        await File.WriteAllTextAsync(Path.Combine(_folder, "data", "sales.js"), "window.SALES_DATA={built:123,log:[]};\n");
        // The bag pays, the shirt loses, no source knows what a vendor gives for the hat, and nobody sells its mat.
        await File.WriteAllTextAsync(Path.Combine(_folder, "data", "prices.json"), """
            {"houses":{},"askbot":{"4238":200,"5":10},"auctionator":{},"sellers":{"2320":10},"crafters":[
              {"name":"Tailor","prof":"Tailoring","rank":75,"recipes":[{"item":4238,"made":1,"name":"Linen Bag","mats":[2996,3,2320,3]},{"item":2996,"made":1,"name":"Bolt","mats":[2589,2]},
                {"item":5,"made":1,"name":"Shirt","mats":[2996,1]},{"item":6,"made":1,"name":"Hat","mats":[7,1]}]},
              {"name":"Other","prof":"Tailoring","rank":80,"recipes":[{"item":4238,"made":1,"name":"Linen Bag","mats":[2996,3,2320,3]}]}]}
            """);
        await using var app = PlannerApp.Create(new Dictionary<string, string?>
        {
            ["Planner:DataFolder"] = _folder, ["Planner:PlannerFolder"] = _folder, ["Planner:WowFolder"] = _folder, ["Planner:ApiHouses:111"] = "Alliance",
        });
        T Get<T>() where T : notnull => (T)app.Services.GetService(typeof(T))!;
        for (var i = 0; i < 4; i++) Get<AuctionStore>().Save(111, T0 + i * Day, [A(1, 60, 19, item: 2589), A(2, 50, 90, item: 2996), A(3, 9, 190, item: 4238)]);
        await Get<BuildService>().LoadSavedAsync(default);
        Get<UsualPrices>().Update(111);
        Get<CraftFinder>().Update(111);
        var found = Assert.Single(Get<CraftFinder>().ForVendor(111)!);
        // 60 cloth make 10 bags; after that a bolt costs 90c.
        Assert.Equal(("Tailor", 4238, 10, 144.0), (found.Who, found.Recipe.Item, found.Run.Crafts, found.Run.Mats));
        Assert.Equal(190 * 0.99 * 0.95, found.Auction!.Value, 6);
        Assert.Equal(200, Get<CraftFinder>().Of(111)!.Single(c => c.Recipe.Item == 4238).VendorPays);
    }

    /// <summary>Answers like Blizzard's (shortened from real ones); refuses the first token.</summary>
    private sealed class FakeWeb(DateTimeOffset at) : HttpMessageHandler
    {
        public int Tokens { get; private set; }

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            var path = request.RequestUri!.AbsolutePath;
            if (path == "/token") return Answer($$"""{"access_token":"t{{++Tokens}}","token_type":"bearer","expires_in":86399}""");
            if (request.Headers.Authorization!.Parameter == "t1") return Task.FromResult(new HttpResponseMessage(HttpStatusCode.Unauthorized));
            Assert.Equal("dynamic-forever-eu", request.Headers.GetValues("Battlenet-Namespace").Single());
            if (request.Headers.IfModifiedSince >= at) return Task.FromResult(new HttpResponseMessage(HttpStatusCode.NotModified));
            return Answer(path.EndsWith("commodities")
                ? """{"auctions":[{"id":3,"item":{"id":8165},"quantity":4,"unit_price":500,"time_left":"MEDIUM"}]}"""
                : """{"id":111,"auctions":[{"id":1,"item":{"id":9777,"bonus_lists":[12725]},"buyout":3300,"quantity":2,"time_left":"LONG"},{"id":2,"item":{"id":5,"context":1,"modifiers":[{"type":28,"value":5240}]},"bid":10,"quantity":1,"time_left":"SHORT"}]}""");
        }

        private Task<HttpResponseMessage> Answer(string json)
        {
            var response = new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(json, new MediaTypeHeaderValue("application/json")) };
            response.Content.Headers.LastModified = at;
            return Task.FromResult(response);
        }
    }
}
