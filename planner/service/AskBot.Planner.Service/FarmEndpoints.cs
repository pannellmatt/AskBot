using AskBot.Planner.Core;

namespace AskBot.Planner.Service;

/// <summary>GET /api/farms, /api/grind, /api/myfarms and /api/items.</summary>
public static class FarmEndpoints
{
    public sealed record Query(int? Level = null, double? KillSeconds = null, double HoursPerDay = 2, bool Skinning = false,
        bool Elites = false, int? Item = null, int? Zone = null, string? House = null, string? Character = null,
        bool EnemyZones = false, bool Buffed = false, bool VendorOnly = false,
        bool OnlyMine = false);

    public static void Map(WebApplication app)
    {
        MapItems(app);
        app.MapGet("/api/myfarms", (string? character, string? house, HttpContext c, BuildService b, WorldService w) =>
        {
            c.Response.Headers.CacheControl = "no-store";
            if (w.Current is not { } world) return Unavailable(w.Error);
            if (b.Market is not { } market || market.Find(house) is not { } ah) return Unavailable("There are no auction prices yet");
            var who = market.Played.Characters.FirstOrDefault(x => x.Name == character)?.Name;
            var mine = new MyFarms(world, market);
            var sessions = mine.Sessions(who, ah);
            return Results.Ok(new
            {
                house = ah.Name,
                scan = ah.Scan,
                houses = market.Houses.Keys.Order(),
                character = who,
                characters = market.Played.Characters.Select(x => new { x.Name, x.Class, x.Level }),
                mobs = mine.Mobs(who, ah),
                spots = MyFarms.Spots(sessions),
                sessions,
            });
        });
        app.MapGet("/api/farms", ([AsParameters] Query q, HttpContext c, BuildService b, WorldService w) =>
            Answer(c, q, b, w, (ranker, request, house) => new { farms = ranker.Farms(request, house, 100) }));

        app.MapGet("/api/grind", ([AsParameters] Query q, HttpContext c, BuildService b, WorldService w) =>
            Answer(c, q, b, w, (ranker, request, house) => new
            {
                gold = ranker.GoldGrind(request, house, 6),
                xp = ranker.XpGrind(request, house, 6),
            }));
    }

    private static void MapItems(WebApplication app) => app.MapGet("/api/items", (string q, WorldService w) =>
        Results.Ok((w.Current?.Items.Values ?? [])
            .Where(i => i.Name.Contains(q, StringComparison.OrdinalIgnoreCase))
            .OrderBy(i => !i.Name.StartsWith(q, StringComparison.OrdinalIgnoreCase)).ThenBy(i => i.Name.Length).ThenBy(i => i.Name)
            .Take(15).Select(i => new { i.Id, i.Name })));

    private static IResult Answer(HttpContext context, Query q, BuildService builds, WorldService worlds,
        Func<FarmRanker, FarmRequest, House, object> rank)
    {
        context.Response.Headers.CacheControl = "no-store";
        if (q.Level is < 1 or > 60 || q.KillSeconds is not (null or (>= 1 and <= 600)) || q.HoursPerDay is not (>= 0.25 and <= 24))
        {
            return Results.BadRequest(new { error = "Level must be 1-60, seconds per kill 1-600 and hours a day 0.25-24" });
        }

        if (worlds.Current is not { } world) return Unavailable(worlds.Error);
        if (builds.Market is not { } market || market.Find(q.House) is not { } house) return Unavailable("There are no auction prices yet");
        // No level given: the character's own, as of its last kill.
        var me = market.Played.Find(q.Character);
        var level = q.Level ?? (me is { Level: >= 1 and <= 60 } ? me.Level : 20);
        var request = new FarmRequest(level, q.KillSeconds, q.HoursPerDay, q.Skinning, q.Elites, q.Item, q.Zone, me?.Name,
            q.EnemyZones ? null : Territory.SideOf(house.Name), q.Buffed, q.VendorOnly, q.OnlyMine);
        var ranker = new FarmRanker(world, market);
        return Results.Ok(new
        {
            house = house.Name,
            side = Territory.SideOf(house.Name)?.ToString(),
            scan = house.Scan,
            houses = market.Houses.Keys.Order(),
            level,
            character = me?.Name,
            characters = market.Played.Characters.Select(x => new { x.Name, x.Class, x.Level }),
            pace = ranker.PaceOf(request),
            worldBuild = world.Build,
            worldError = worlds.Error,
            zones = world.Zones.OrderBy(z => z.Value).Select(z => new { id = z.Key, name = z.Value }),
            result = rank(ranker, request, house),
        });
    }

    private static IResult Unavailable(string? error) => Results.Json(new { error }, statusCode: StatusCodes.Status503ServiceUnavailable);
}
