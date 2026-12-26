namespace AskBot.Planner.Core;

public sealed record HaulItem(int ItemId, string Name, int Quality, double Count, double Copper);

/// <summary>One kind of mob as it went for you, next to what the Farm page would say had you never fought it.</summary>
/// <param name="SecondsPerKill">From kill to kill; null: never enough in a row.</param>
/// <param name="CopperPerHour">Coin and loot from your corpses at your pace; null: no pace or no corpses.</param>
/// <param name="Few">Too few kills or corpses to say much.</param>
/// <param name="Drops">A kill's worth, best first.</param>
public sealed record MobResult(int NpcId, string Name, int MinLevel, int MaxLevel, bool Elite, int Kills, double? FightSeconds, double? SecondsPerKill,
    int Corpses, double? CopperPerKill, double? CopperPerHour, double? XpPerKill, double? XpPerHour, double? ExpectedCopperPerHour,
    double? ExpectedXpPerHour, bool Few, IReadOnlyList<HaulItem> Drops);

public sealed record MobCount(string Name, int Kills);

public sealed record SessionResult(string Character, int Level, int ZoneId, string Zone, double MapX, double MapY, long Start, long End, int Kills,
    double Seconds, double Coin, double Copper, double CopperPerHour, double Xp, double XpPerHour, double RestedXp, int BuffedKills,
    IReadOnlyList<MobCount> Mobs, IReadOnlyList<HaulItem> Items);

/// <summary>All sessions in one zone on mostly the same mob.</summary>
public sealed record SpotResult(string Zone, string Mob, int Sessions, int Kills, double Seconds, double CopperPerHour, double XpPerHour, int MinLevel, int MaxLevel, long Last);

/// <summary>What your own farming brought in, from what AskBot recorded, at today's prices.</summary>
public sealed class MyFarms(World world, Market market)
{
    private readonly Dictionary<int, Mob> _mobs = world.Mobs.ToDictionary(m => m.Id);

    /// <param name="character">Null: all of them. Loot is always from all: AskBot doesn't keep it apart.</param>
    public List<MobResult> Mobs(string? character, House house)
    {
        var played = market.Played;
        var ranker = new FarmRanker(world, market);
        return played.Characters.Where(c => character is null || c.Name == character)
            .SelectMany(c => c.Kills.Select(k => (Who: c.Name, Kills: k)))
            .GroupBy(x => x.Kills.Npc)
            .Select(g => Of(g.Key, g.ToList()))
            .OrderByDescending(m => !m.Few).ThenByDescending(m => m.CopperPerHour ?? -1).ThenByDescending(m => m.Kills)
            .ToList();

        MobResult Of(int npc, List<(string Who, Kills Kills)> all)
        {
            var mob = _mobs.GetValueOrDefault(npc);
            int fights = all.Sum(x => x.Kills.Fights), gaps = all.Sum(x => x.Kills.Gaps), xpKills = all.Sum(x => x.Kills.XpKills);
            double? pace = gaps > 0 ? all.Sum(x => x.Kills.GapSeconds) / gaps : null;
            double? xp = xpKills > 0 ? all.Sum(x => x.Kills.Xp) / xpKills : null;

            var loot = played.Loot.GetValueOrDefault(npc);
            var skins = played.Skins.GetValueOrDefault(npc);
            var corpses = loot?.Corpses ?? 0;
            var drops = new List<HaulItem>();
            double? copper = null;
            if (corpses > 0)
            {
                // Two hours a day of it, as on the Farm page: the AH takes only so many.
                var perDay = Guesses.SessionHours * 3600 / (pace ?? Guesses.KillSeconds + Guesses.LootSeconds);
                drops = loot!.Items.Concat(skins?.Items ?? new Dictionary<int, LootCount>()).GroupBy(i => i.Key, i => i.Value.Count)
                    .Select(i => Worth(i.Key, (double)i.Sum() / corpses, perDay, house)).OrderByDescending(i => i.Copper).ToList();
                copper = loot.Copper / corpses + drops.Sum(d => d.Copper);
            }

            // Expected at the level, and by the character, that did most of the killing.
            var main = all.GroupBy(x => (x.Who, x.Kills.Level)).MaxBy(g => g.Sum(x => x.Kills.Fights))!.Key;
            var expected = mob is { Rank: 0 } && main.Level is >= 1 and <= 60
                ? ranker.Expected(mob, new FarmRequest(main.Level, null, Guesses.SessionHours, skins is not null, false, Character: main.Who), house) : null;
            return new MobResult(npc, Name(npc), mob?.MinLevel ?? 0, mob?.MaxLevel ?? 0, mob is { Rank: not 0 }, Math.Max(fights, xpKills),
                fights > 0 ? all.Sum(x => x.Kills.FightSeconds) / fights : null, pace, corpses, copper, copper * 3600 / pace, xp, xp * 3600 / pace,
                expected?.CopperPerHour, expected?.XpPerHour, gaps < Guesses.EnoughKills || corpses < Guesses.EnoughKills, drops);
        }
    }

    /// <summary>Newest first.</summary>
    public List<SessionResult> Sessions(string? character, House house) => market.Played.Sessions
        .Where(s => character is null || s.Who == character)
        .OrderByDescending(s => s.Start)
        .Select(s =>
        {
            var items = s.Items.Select(i => Worth(i.Key, i.Value, 1, house)).OrderByDescending(i => i.Copper).ToList();
            var copper = s.Coin + items.Sum(i => i.Copper);
            var hours = Math.Max(s.Seconds, 1) / 3600;
            return new SessionResult(s.Who, s.Level, s.Map, world.Zones.GetValueOrDefault(s.Map, "Unknown zone"), Math.Round(s.X, 1), Math.Round(s.Y, 1), s.Start, s.End,
                s.Kills, s.Seconds, s.Coin, copper, copper / hours, s.Xp, s.Xp / hours, s.Rested, s.Buffed,
                s.Mobs.OrderByDescending(m => m.Value).Select(m => new MobCount(Name(m.Key), m.Value)).ToList(), items);
        }).ToList();

    /// <summary>Best gold an hour first.</summary>
    public static List<SpotResult> Spots(IEnumerable<SessionResult> sessions) => sessions
        .GroupBy(s => (s.ZoneId, s.Zone, Mob: s.Mobs.Count > 0 ? s.Mobs[0].Name : "?"))
        .Select(g =>
        {
            var hours = Math.Max(g.Sum(s => s.Seconds), 1) / 3600;
            return new SpotResult(g.Key.Zone, g.Key.Mob, g.Count(), g.Sum(s => s.Kills), g.Sum(s => s.Seconds), g.Sum(s => s.Copper) / hours,
                g.Sum(s => s.Xp) / hours, g.Min(s => s.Level), g.Max(s => s.Level), g.Max(s => s.End));
        }).OrderByDescending(s => s.CopperPerHour).ToList();

    private string Name(int npc) => _mobs.GetValueOrDefault(npc)?.Name ?? market.Played.Names.GetValueOrDefault(npc) ?? $"Mob {npc}";

    /// <summary>What `each` of an item are worth when `times` as many are sold in a day.</summary>
    private HaulItem Worth(int id, double each, double times, House house)
    {
        var item = world.Items.GetValueOrDefault(id);
        var sale = item is { VendorOnly: false } ? house.Price(id) : null;
        var outcome = FarmMath.ValueDrop(times, new DropInput(each, sale, market.Vendor(id, item?.VendorSell).Copper));
        return new HaulItem(id, item?.Name ?? $"Item {id}", item?.Quality ?? 1, each, outcome.Copper / times);
    }
}
