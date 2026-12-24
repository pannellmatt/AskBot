using AskBot.Planner.Core;

namespace AskBot.Planner.Service;

/// <summary>GET /api/upgrades: the best set a character could wear.</summary>
public static class UpgradeEndpoint
{
    private static readonly string[] Kinds = ["quest", "dungeon", "raid", "mob", "world", "vendor", "crafted", "rep", "pvp", "ah"];

    /// <param name="Sources">Kinds with commas between; none given: all that you can go and get.</param>
    /// <param name="MaxGold">The most to pay for one item on the AH.</param>
    public sealed record Query(string? Character = null, string? Class = null, string? Spec = null, int? Level = null, string? Sources = null,
        double? MaxGold = null, string? House = null);

    public static void Map(WebApplication app) => app.MapGet("/api/upgrades", AnswerAsync);

    private static async Task<IResult> AnswerAsync([AsParameters] Query q, HttpContext context, BuildService builds, GearService gear, WorldService worlds)
    {
        context.Response.Headers.CacheControl = "no-store";
        if (q.Level is < 1 or > 60 || q.MaxGold is not (null or (>= 0 and <= 1_000_000)))
        {
            return Results.BadRequest(new { error = "Level must be 1-60, and the most to pay 0-1,000,000 gold" });
        }

        if (await gear.GetAsync(context.RequestAborted) is not { } data)
        {
            return Results.Json(new { error = "The item list (gear.json) couldn't be read" }, statusCode: StatusCodes.Status503ServiceUnavailable);
        }

        var market = builds.Market;
        var me = market?.Worn.FirstOrDefault(w => w.Name == q.Character) ?? market?.Worn.FirstOrDefault();
        // Another class was picked: nobody's gear to compare with.
        if (q.Class is { Length: > 0 } wanted && wanted != me?.Class) me = null;
        var played = me is null ? market?.Played.Find(q.Character) : null;
        var name = me?.Class ?? (q.Class is { Length: > 0 } ? q.Class : played?.Class) ?? "WARRIOR";
        if (!data.Classes.TryGetValue(name, out var rules)) return Results.BadRequest(new { error = "Unknown class" });
        var house = market?.Find(q.House);
        var level = q.Level ?? Math.Clamp(me?.Level ?? played?.Level ?? 20, 1, 60);
        var side = me?.Side ?? (house is null ? null : Territory.SideOf(house.Name));
        var sources = (q.Sources?.Split(',') ?? ["quest", "dungeon", "mob", "vendor", "crafted", "ah"]).Where(Kinds.Contains).ToHashSet();
        var spec = q.Spec is { Length: > 0 } ? q.Spec : me?.Spec;
        var result = new UpgradeFinder(data, worlds.Current?.Quests).Find(new UpgradeRequest(name, spec, level, side, sources, q.MaxGold * 10000), me, house);

        return Results.Ok(new
        {
            character = me?.Name,
            savedAt = me?.SavedAt,
            characters = (market?.Worn ?? []).Select(w => new { w.Name, w.Class, w.Level }),
            @class = name,
            classes = data.Classes.Keys.Order(),
            spec = result.Spec.Name,
            specs = rules.Specs.Select(s => s.Name),
            simulated = result.Spec.Simulated,
            weights = result.Spec.Weights.Where(w => w.Value > 0).OrderByDescending(w => w.Value).Select(w => new { stat = w.Key, weight = w.Value }),
            hitCap = result.Spec.Simulated ? Cap(result.Spec) : (double?)null,
            level,
            side = side?.ToString(),
            house = house?.Name,
            houses = market?.Houses.Keys.Order(),
            scan = house?.Scan,
            itemVersion = data.Version,
            simulatorVersion = data.SimulatorVersion,
            questLevels = worlds.Current is { Quests.Count: > 0 },
            considered = result.Considered,
            now = result.Now,
            best = result.Best,
            slots = result.Slots.Select(s => new
            {
                slot = s.Slot.ToString(),
                now = Show(s.Now, s.Slot),
                best = Show(s.Best, s.Slot),
                keep = s.Best is not null && ReferenceEquals(s.Best, s.Now),
                gain = s.Gain,
                others = s.Others.Select(o => new { item = Show(o.Item, s.Slot), gain = o.Gain }),
            }),
        });
    }

    /// <summary>Where the hit curve is as good as flat.</summary>
    private static double Cap(GearSpec spec) => spec.Hit.First(h => h.Value >= spec.Hit[^1].Value * 0.99).Percent;

    private static object? Show(Candidate? c, Slot slot) => c is null ? null : new
    {
        id = c.Item.Id,
        name = c.Name,
        quality = c.Item.Quality,
        level = c.Level,
        levelGuessed = c.LevelGuessed,
        dps = c.Item.Dps,
        twoHand = c.Item.Hand == GearItem.TwoHand,
        stats = c.Stats,
        score = slot == Slot.OffHand ? c.OffHandScore : c.Score,
        price = c.Price,
        sources = c.Sources.Select(s => new { s.Kind, s.Text }),
        needs = c.Needs,
        set = c.Item.Set,
        effect = c.Item.HasEffect,
        anySuffix = c.Item.Points is not null && c.SuffixId == 0,
        worn = c.IsWorn,
    };
}
