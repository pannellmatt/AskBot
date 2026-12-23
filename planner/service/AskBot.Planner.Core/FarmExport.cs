using System.Globalization;
using System.Text;

namespace AskBot.Planner.Core;

/// <summary>AskBot_Data/Farms.lua: what AskBot's FarmFinder.lua needs to rank farms in game with your live kill times.</summary>
public static class FarmExport
{
    public const int Version = 1;

    /// <summary>Hours a day the auction house's daily sales are shared over; the pages ask, the game can't.</summary>
    private const double HoursPerDay = 2;

    public static string Lua(World world, Market market, House house, long now)
    {
        var level = market.Played.Find(null) is { Level: >= 1 and <= 60 } me ? me.Level : 20;
        var request = new FarmRequest(level, null, HoursPerDay, Skinning: true, IncludeElites: false);
        var s = new StringBuilder();
        s.Append("-- Written by the AskBot planner service on this PC, again after each save; don't edit.\n")
            .Append("-- Mobs, drops and spawns are from forever-db by Fatedfr (GPL-3.0; loot counts by Drop Tables contributors, CC BY-SA 4.0).\n")
            .Append("-- For your own use: don't share this folder.\n")
            .Append("AskBotServiceData = {\n")
            .Append(CultureInfo.InvariantCulture, $"version = {Version}, built = {now}, scan = {house.Scan},\n")
            .Append($"house = {Quote(house.Name)}, forever = {Quote(world.Build)},\nfarms = {{\n");
        // Each side's best spot: the game leaves out those in the other's home zones, whichever character is on.
        var ranker = new FarmRanker(world, market);
        var both = ((char[])['A', 'H']).SelectMany(side => ranker.AllFarms(request with { Side = side }, house))
            .DistinctBy(f => (f.Mob.Id, f.Farm.ZoneId, f.Farm.MapX, f.Farm.MapY));
        foreach (var (mob, farm) in both)
        {
            var perKill = 1 / farm.KillsPerHour;
            var skin = farm.Drops.Where(d => d.Skinned).Sum(d => d.CopperPerHour) * perKill;
            var best = farm.Drops.Where(d => !d.Skinned && d.CopperPerHour > 0).Take(3).Select(d => d.ItemId);
            var drops = farm.Drops.Where(d => !d.Skinned && d.Chance >= 0.01)
                .Select(d => string.Create(CultureInfo.InvariantCulture, $"{d.ItemId}:{d.UnitsPerHour * perKill * 10000:0}"));
            var xp = mob.Xp.Where(x => FarmMath.Believable(x.Value, x.Key, mob.MaxLevel)).OrderBy(x => x.Key).Select(x => string.Create(CultureInfo.InvariantCulture, $"{x.Key}:{x.Value:0.#}"));
            s.Append(Quote(string.Create(CultureInfo.InvariantCulture,
                $"{mob.Id}|{mob.Name.Replace('|', ' ')}|{mob.MinLevel}|{mob.MaxLevel}|{farm.ZoneId}|{farm.MapX}|{farm.MapY}|{farm.Spawns}|{farm.WalkSeconds:0.##}|{mob.Respawn ?? Guesses.RespawnSeconds:0}|{farm.CopperPerHour * perKill - skin:0.##}|{skin:0.##}|{string.Join(',', xp)}|{string.Join(',', best)}|,{string.Join(',', drops)},")))
                .Append(",\n");
        }

        return s.Append("}}\n").ToString();
    }

    private static string Quote(string text)
    {
        var s = new StringBuilder("\"");
        foreach (var c in text)
        {
            if (c is '"' or '\\') s.Append('\\').Append(c);
            else s.Append(char.IsControl(c) ? ' ' : c);
        }

        return s.Append('"').ToString();
    }
}
