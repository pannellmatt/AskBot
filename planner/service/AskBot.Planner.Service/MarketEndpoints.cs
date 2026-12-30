using AskBot.Planner.Core;
using Microsoft.Extensions.Options;

namespace AskBot.Planner.Service;

/// <summary>For market.html: GET /api/market (search one of Blizzard's auction houses), /api/market/item (its price history) and the watchlist, /api/watch.</summary>
public static class MarketEndpoints
{
    private const int Most = 100, MostInGroup = 15;

    public static void Map(WebApplication app)
    {
        MapWatch(app);
        MapCrafts(app);
        app.MapGet("/api/market", async (int? house, string? q, string? sort, bool? up, string? view, string? prof, bool? group, HttpContext c, AuctionStore store, BuildService builds, UsualPrices usualPrices, DealFinder finder, WorldService w, GearService g,
            IOptions<PlannerOptions> o, CancellationToken ct) =>
        {
            c.Response.Headers.CacheControl = "no-store";
            var houses = o.Value.ApiHouses;
            if (houses.Count == 0) return Error("This planner doesn't collect Blizzard's auction prices: see ApiHouses in the README", StatusCodes.Status404NotFound);
            var id = house is { } h && houses.ContainsKey(h) ? h : houses.Keys.Min();
            if (w.Current is not { } world) return Error(w.Error, StatusCodes.Status503ServiceUnavailable);
            if (store.GetBoard(id) is not { } board) return Error("No prices collected yet: the first take a few minutes", StatusCodes.Status503ServiceUnavailable);
            var suffixes = (await g.GetAsync(ct))?.Suffixes;

            var usual = usualPrices.Of(id);
            var deals = finder.Of(id);
            var best = deals?.Found.Where(d => d.Value.Chance >= Guesses.WorthAChance).ToDictionary() ?? [];
            var words = (q ?? "").Split(' ', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries);
            var trades = builds.Market?.Trades;
            IReadOnlySet<string>? wanted = string.IsNullOrEmpty(prof) || trades is null ? null : prof == "mine" ? Mine(builds.Market!) : new HashSet<string> { prof };
            var found = board.Lines.Select(l => (Line: l, Name: NameOf(world, suffixes, l.Item, l.Variant)))
                .Where(x => words.All(word => x.Name.Contains(word, StringComparison.OrdinalIgnoreCase)))
                .Where(x => wanted is null || trades!.Any(x.Line.Item, wanted))
                .Where(x => view != "best" || best.ContainsKey((x.Line.Item, x.Line.Variant)))
                .Where(x => view is not ("below" or "above") || Stands(x.Line, usual) is { } r && (view == "below" ? r <= Guesses.BelowUsual : r >= Guesses.AboveUsual)).ToList();
            // The two lists start with what is furthest from its usual price.
            if (string.IsNullOrEmpty(sort) && view is "below" or "above") (sort, up) = ("usual", view == "below");
            if (string.IsNullOrEmpty(sort) && view == "best") sort = "chance";
            Func<(AuctionStore.Line Line, string Name), double?> key = sort switch
            {
                "price" => x => x.Line.Quantity > 0 ? x.Line.Min : null,
                "median" => x => x.Line.Quantity > 0 ? x.Line.Median : null,
                "usual" => x => x.Line.Quantity > 0 && usual.TryGetValue((x.Line.Item, x.Line.Variant), out var u) ? (double)x.Line.Min / u.Copper : null,
                "chance" => x => best.GetValueOrDefault((x.Line.Item, x.Line.Variant))?.Chance,
                "cost" => x => best.GetValueOrDefault((x.Line.Item, x.Line.Variant))?.Cost,
                "profit" => x => best.GetValueOrDefault((x.Line.Item, x.Line.Variant))?.Typical,
                "quantity" => x => x.Line.Quantity,
                "sold" => x => x.Line.SoldPerDay,
                "change" => x => x.Line is { Quantity: > 0, MinDayAgo: > 0 } l ? (double)l.Min / l.MinDayAgo : null,
                _ => x => x.Line.SoldPerDay * x.Line.Median,
            };
            // What has no value for it comes last either way.
            var sorted = sort == "name"
                ? (up ?? true ? found.OrderBy(x => x.Name, StringComparer.OrdinalIgnoreCase) : found.OrderByDescending(x => x.Name, StringComparer.OrdinalIgnoreCase))
                : up ?? false ? found.OrderBy(x => key(x) is null).ThenBy(key) : found.OrderBy(x => key(x) is null).ThenByDescending(key);
            // Grouped: the first few of each profession, in the order asked for.
            var groups = group == true && trades is not null ? found.GroupBy(x => trades.Group(x.Line.Item)).ToDictionary(x => x.Key, x => x.Count()) : null;
            var shown = groups is null ? sorted.Take(Most) : sorted.GroupBy(x => trades!.Group(x.Line.Item))
                .OrderBy(x => x.Key == Trades.Other ? 2 : x.Key == Trades.Materials ? 1 : 0).ThenBy(x => x.Key, StringComparer.Ordinal).SelectMany(x => x.Take(MostInGroup));
            return Results.Ok(new
            {
                professions = trades?.Names ?? [],
                groups,
                house = id,
                houses = houses.OrderBy(x => x.Key).Select(x => new { id = x.Key, name = x.Value }),
                at = board.At,
                hours = board.Hours,
                total = found.Count,
                usualReady = usual.Count > 0,
                tested = view == "best" ? deals?.Tested : null,
                dealsReady = deals is not null,
                items = shown.Select(x => Row(x.Line, x.Name, world, usual, view == "best" ? deals : null, groups is null ? null : trades!.Group(x.Line.Item))),
            });
        });

        app.MapGet("/api/market/item", async (int house, int item, int? variant, HttpContext c, AuctionStore store, UsualPrices usual, DealFinder deals, BuildService b, WorldService w, GearService g,
            IOptions<PlannerOptions> o, TimeProvider time, CancellationToken ct) =>
        {
            c.Response.Headers.CacheControl = "no-store";
            if (!o.Value.ApiHouses.TryGetValue(house, out var label)) return Error("No such auction house", StatusCodes.Status404NotFound);
            if (w.Current is not { } world) return Error(w.Error, StatusCodes.Status503ServiceUnavailable);
            var suffixes = (await g.GetAsync(ct))?.Suffixes;
            var v = variant ?? 0;
            var history = store.History(house, item, time.GetUtcNow().AddDays(-29).ToUnixTimeSeconds());
            var line = store.GetBoard(house)?.Lines.FirstOrDefault(l => l.Item == item && l.Variant == v);
            var mine = UsualPrices.MyScans(b.Market, label);
            var vendor = b.Market?.Vendor(item, world.Items.GetValueOrDefault(item)?.VendorSell);
            return Results.Ok(new
            {
                name = NameOf(world, suffixes, item, v),
                quality = world.Names.TryGetValue(item, out var n) ? n.Quality : 1,
                now = line is null ? null : Row(line, "", world, usual.Of(house), deals.Of(house)),
                vendor = vendor?.Copper,
                summary = store.Summarise(house),
                points = history.GetValueOrDefault(v) ?? [],
                scans = mine?.History(item, v) ?? [],
            });
        });
    }

    /// <summary>The professions your characters have.</summary>
    private static HashSet<string> Mine(Market market) => [.. market.Crafters.Select(c => c.Profession)];

    /// <summary>GET /api/crafts: every recipe your characters know that pays with its mats bought, or that you have some of.</summary>
    private static void MapCrafts(WebApplication app) => app.MapGet("/api/crafts", (int? house, HttpContext c, CraftFinder finder, AuctionStore store, BuildService b, WorldService w, IOptions<PlannerOptions> o) =>
    {
        c.Response.Headers.CacheControl = "no-store";
        if (house is not { } id || !o.Value.ApiHouses.ContainsKey(id)) return Error("No such auction house", StatusCodes.Status404NotFound);
        if (w.Current is not { } world) return Error(w.Error, StatusCodes.Status503ServiceUnavailable);
        var crafts = finder.Of(id);
        var hours = store.GetBoard(id)?.Hours;
        int Have(int item) => b.Market?.Holding(item)?.Count ?? 0;
        int Quality(int item) => world.Names.TryGetValue(item, out var n) ? n.Quality : 1;
        string Name(int item) => NameOf(world, null, item, 0);
        var vendor = finder.ForVendor(id) ?? [];
        var runs = vendor.ToDictionary(v => (v.Profession, v.Recipe.Item), v => v.Run);
        return Results.Ok(new
        {
            ready = crafts is not null,
            known = b.Market?.Crafters.Sum(x => x.Recipes.Count) ?? 0,
            hours,
            crafts = (crafts ?? []).Where(x => x.Offer.Pays || Have(x.Recipe.Item) > 0)
                .Select(x =>
                {
                    var have = Have(x.Recipe.Item);
                    var run = runs.GetValueOrDefault((x.Profession, x.Recipe.Item));
                    var advice = x.Offer.VendorAdvice(x.VendorPays, run, have) ?? x.Offer.AdviceFor(have, x.Recipe.Made, hours ?? 0);
                    return new
                    {
                        x.Recipe.Item, variant = 0, x.Recipe.Made, name = NameOf(world, null, x.Recipe.Item, 0), quality = world.Names.TryGetValue(x.Recipe.Item, out var n) ? n.Quality : 1,
                        x.Profession, x.Who, min = x.Lowest, x.Quantity, x.SoldPerDay, usual = x.Usual.Fair, usualListed = x.Usual.Listed,
                        make = x.Offer.Suggest(have, x.Recipe.Made, hours ?? 0), x.Offer.Pays, cost = x.Offer.Mats, x.Offer.Now, atUsual = x.Offer.Usual, x.Offer.Safe, x.Offer.Low, have,
                        advice = advice.Do, kind = advice.Kind.ToString().ToLowerInvariant(), why = advice.Why, x.Offer.Gap, demand = x.Offer.Low || x.Offer.Price >= Guesses.FarOver,
                        mats = x.Recipe.Mats.Select(m => new { name = NameOf(world, null, m.Item, 0), m.Count }),
                    };
                }).OrderByDescending(x => x.Safe * x.make),
            vendor = vendor.OrderByDescending(v => v.Run.Total).Select(v => new
            {
                v.Recipe.Item, v.Recipe.Made, name = Name(v.Recipe.Item), quality = Quality(v.Recipe.Item), v.Profession, who = new[] { v.Who }, have = Have(v.Recipe.Item),
                make = v.Run.Crafts, v.Run.Capped, cost = v.Run.Mats, v.Run.Pays, v.Run.Profit, v.Run.Total, v.Auction,
                limit = v.Run.Limit is { } l ? new { name = Name(l.Item), price = l.Price } : null,
                mats = v.Recipe.Mats.Select(m => new { name = Name(m.Item), m.Count }),
                buy = v.Run.Buy.Select(m => new { name = Name(m.Item), m.Count, m.Vendor }),
                first = v.Run.Make.Select(m => new { name = Name(m.Item), m.Count }),
            }),
        });
    });

    private static void MapWatch(WebApplication app)
    {
        app.MapGet("/api/watch", async (HttpContext c, WatchList list, AuctionStore store, UsualPrices usual, DealFinder deals, BuildService b, WorldService w, GearService g, IOptions<PlannerOptions> o, CancellationToken ct) =>
        {
            c.Response.Headers.CacheControl = "no-store";
            if (w.Current is not { } world) return Error(w.Error, StatusCodes.Status503ServiceUnavailable);
            var suffixes = (await g.GetAsync(ct))?.Suffixes;
            var boards = o.Value.ApiHouses.Keys.ToDictionary(h => h, h => store.GetBoard(h) is { } x ? (x.At, Lines: x.Lines.ToDictionary(l => (l.Item, l.Variant))) : default);
            return Results.Ok(list.Read().Where(x => o.Value.ApiHouses.ContainsKey(x.House)).Select(x =>
            {
                var (at, lines) = boards[x.House];
                var line = lines?.GetValueOrDefault((x.Item, x.Variant));
                var now = line is { Quantity: > 0 } ? line.Min : (long?)null;
                var full = x.Filled(b.Market?.Holding(x.Item));
                var advice = full.Advice(now, line is null ? null : Stands(line, usual.Of(x.House)), deals.Of(x.House)?.Found.GetValueOrDefault((x.Item, x.Variant))?.Chance,
                    full.BreakEven is { } even ? UsualPrice.ShareAtLeast(usual.Lows(x.House, x.Item, x.Variant, at), at, even) : null);
                return new
                {
                    advice = advice.Do, why = advice.Why,
                    x.House, houseName = o.Value.ApiHouses[x.House], x.Item, x.Variant, name = NameOf(world, suffixes, x.Item, x.Variant),
                    quality = world.Names.TryGetValue(x.Item, out var n) ? n.Quality : 1,
                    usual = usual.Of(x.House).TryGetValue((x.Item, x.Variant), out var u) ? u.Copper : (long?)null, min = now, quantity = line?.Quantity ?? 0, line?.SoldPerDay,
                    minDayAgo = LowestAt(store, b.Market, x, o.Value.ApiHouses[x.House], at - 86400), minWeekAgo = LowestAt(store, b.Market, x, o.Value.ApiHouses[x.House], at - 7 * 86400),
                    full.Bought, full.Paid, x.Target, typedBought = x.Bought, typedPaid = x.Paid, full.BreakEven, back = now is { } p && full.Bought is { } count ? count * p * (1 - Guesses.AuctionCut) : (double?)null, profit = now is { } price ? full.Profit(price) : null,
                };
            }));
        });

        app.MapPost("/api/watch", (Watch watch, WatchList list, WorldService w, IOptions<PlannerOptions> o) =>
            !watch.Valid || !o.Value.ApiHouses.ContainsKey(watch.House) || w.Current?.Names.ContainsKey(watch.Item) == false
                ? Error("Check the numbers", StatusCodes.Status400BadRequest)
                : list.Set(watch) ? Results.NoContent() : Error($"The watchlist is full ({WatchList.Most} items)", StatusCodes.Status409Conflict));

        app.MapPost("/api/watch/remove", (Watch watch, WatchList list) =>
        {
            list.Remove(watch);
            return Results.NoContent();
        });
    }

    /// <summary>The lowest price at a time, from Blizzard's data or, before that, your own last scan of the two days before it.</summary>
    private static long? LowestAt(AuctionStore store, Market? market, Watch x, string label, long at)
    {
        if (at >= store.Summarise(x.House).First)
        {
            return store.History(x.House, x.Item, at - 2 * 86400).GetValueOrDefault(x.Variant)?.LastOrDefault(p => p.At <= at) is { Quantity: > 0 } p ? p.Min : null;
        }

        return UsualPrices.MyScans(market, label)?.History(x.Item, x.Variant).LastOrDefault(p => p.Timestamp <= at && p.Timestamp > at - 2 * 86400) is { Quantity: > 0 } s ? s.Min : null;
    }

    /// <summary>The lowest price against the usual one, if that is steady and there are enough to go by. Else null.</summary>
    private static double? Stands(AuctionStore.Line l, IReadOnlyDictionary<(int Item, int Variant), UsualPrice> usual) =>
        l.Quantity >= Guesses.EnoughListed && usual.TryGetValue((l.Item, l.Variant), out var u) && u.Steady && Math.Max(u.Copper, l.Min) >= Guesses.WorthALook
            ? (double)l.Min / u.Copper : null;

    private static object Row(AuctionStore.Line l, string name, World world, IReadOnlyDictionary<(int Item, int Variant), UsualPrice> usual, DealFinder.Deals? deals, string? group = null) => new
    {
        l.Item, l.Variant, name, quality = world.Names.TryGetValue(l.Item, out var n) ? n.Quality : 1,
        l.Min, l.Median, l.Quantity, l.SoldPerDay, l.MinDayAgo,
        usual = usual.TryGetValue((l.Item, l.Variant), out var u) ? u.Copper : (long?)null,
        group,
        deal = deals?.Found.GetValueOrDefault((l.Item, l.Variant)),
    };

    private static string NameOf(World world, IReadOnlyDictionary<int, Suffix>? suffixes, int item, int variant)
    {
        var name = world.Names.TryGetValue(item, out var n) ? n.Name : $"Item {item}";
        return variant == 0 ? name : suffixes is not null && suffixes.TryGetValue(variant, out var s) ? $"{name} {s.Name}" : $"{name} (kind {variant})";
    }

    private static IResult Error(string? error, int status) => Results.Json(new { error }, statusCode: status);
}
