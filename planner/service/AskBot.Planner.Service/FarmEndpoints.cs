using AskBot.Planner.Core;

namespace AskBot.Planner.Service;

/// <summary>GET /api/farms, /api/grind and /api/items.</summary>
public static class FarmEndpoints
{
    public sealed record Query(int Level = 20, double KillSeconds = 20, double HoursPerDay = 2, bool Skinning = false,
        bool Elites = false, int? Item = null, int? Zone = null, string? House = null);

    public static void Map(WebApplication app)
    {
        MapItems(app);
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
        if (q.Level is < 1 or > 60 || q.KillSeconds is not (>= 1 and <= 600) || q.HoursPerDay is not (>= 0.25 and <= 24))
        {
            return Results.BadRequest(new { error = "Level must be 1-60, seconds per kill 1-600 and hours a day 0.25-24" });
        }

        if (worlds.Current is not { } world) return Unavailable(worlds.Error);
        if (builds.Market is not { } market || market.Find(q.House) is not { } house) return Unavailable("There are no auction prices yet");
        var request = new FarmRequest(q.Level, q.KillSeconds, q.HoursPerDay, q.Skinning, q.Elites, q.Item, q.Zone);
        return Results.Ok(new
        {
            house = house.Name,
            scan = house.Scan,
            houses = market.Houses.Keys.Order(),
            worldBuild = world.Build,
            worldError = worlds.Error,
            zones = world.Zones.OrderBy(z => z.Value).Select(z => new { id = z.Key, name = z.Value }),
            result = rank(new FarmRanker(world, market), request, house),
        });

        static IResult Unavailable(string? error) => Results.Json(new { error }, statusCode: StatusCodes.Status503ServiceUnavailable);
    }
}
