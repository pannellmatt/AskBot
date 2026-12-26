using System.Text.Json;

namespace AskBot.Planner.Core;

/// <summary>Your own kills at one mob and level, as AskBot timed them in game (Farming.lua).</summary>
/// <param name="Gaps">Kill-to-kill times in farming runs; GapSeconds adds up looting, running, resting and waiting too.</param>
/// <param name="Xp">Without the rested bonus.</param>
/// <param name="Buffed">With an extra buff on: food, elixirs, other players' or world buffs.</param>
public sealed record Kills(int Npc, int Level, int Fights, double FightSeconds, int Gaps, double GapSeconds, int XpKills, double Xp, bool Buffed = false);

/// <summary>What you looted from one kind of mob, on all your characters.</summary>
public sealed record Loot(int Corpses, double Copper, IReadOnlyDictionary<int, LootCount> Items);

public readonly record struct LootCount(int Times, int Count);

public sealed record Character(string Name, string? Class, int Level, long LastKill, IReadOnlyList<Kills> Kills)
{
    /// <summary>All kills of the mob (or of every mob) within a few levels of the one given: older ones were by a weaker you.</summary>
    /// <param name="buffed">Only kills with extra buffs on, or only those without; null: all.</param>
    public Kills Near(int level, int? npc = null, bool? buffed = null)
    {
        var near = Kills.Where(k => (npc is null || k.Npc == npc) && (buffed is null || k.Buffed == buffed) && Math.Abs(k.Level - level) <= Guesses.PaceLevels).ToList();
        return new Kills(npc ?? 0, level, near.Sum(k => k.Fights), near.Sum(k => k.FightSeconds), near.Sum(k => k.Gaps),
            near.Sum(k => k.GapSeconds), near.Sum(k => k.XpKills), near.Sum(k => k.Xp));
    }
}

/// <summary>One stretch of farming in one zone, breaks over 3 minutes left out of Seconds.</summary>
/// <param name="X">Middle of the kills, in percent of the zone; 0: not known.</param>
/// <param name="Xp">Without the rested bonus, which Rested has.</param>
/// <param name="Items">How many of each, skinned ones too.</param>
public sealed record Session(string Who, int Level, int Map, double X, double Y, long Start, long End, int Kills, double Seconds, double Coin,
    double Xp, double Rested, int Buffed, IReadOnlyDictionary<int, int> Mobs, IReadOnlyDictionary<int, int> Items);

/// <summary>Everything AskBot recorded of your own farming; empty until you've played with it.</summary>
public sealed class Played
{
    public static readonly Played None = new([], new Dictionary<int, Loot>(), new Dictionary<int, Loot>());

    private readonly Dictionary<int, double> _perDrop;

    public Played(IReadOnlyList<Character> characters, IReadOnlyDictionary<int, Loot> loot, IReadOnlyDictionary<int, Loot> skins,
        IReadOnlyList<Session>? sessions = null, IReadOnlyDictionary<int, string>? names = null)
    {
        Sessions = sessions ?? [];
        Names = names ?? new Dictionary<int, string>();
        Characters = characters.OrderByDescending(c => c.LastKill).ToList();
        Loot = loot;
        Skins = skins;
        _perDrop = loot.Values.SelectMany(l => l.Items).GroupBy(i => i.Key).ToDictionary(g => g.Key, g =>
            (Guesses.CountWeight + g.Sum(i => i.Value.Count)) / (Guesses.CountWeight + g.Sum(i => i.Value.Times)));
    }

    /// <summary>The last one to kill something first.</summary>
    public IReadOnlyList<Character> Characters { get; }

    public IReadOnlyDictionary<int, Loot> Loot { get; }
    public IReadOnlyDictionary<int, Loot> Skins { get; }

    /// <summary>Oldest first. AskBot 1.14.0 and newer record them.</summary>
    public IReadOnlyList<Session> Sessions { get; }

    /// <summary>Mobs' names, for those forever-db lacks.</summary>
    public IReadOnlyDictionary<int, string> Names { get; }

    /// <summary>How many come in one drop, from all your loot of it. forever-db doesn't say, so 1 until you've seen some.</summary>
    public double PerDrop(int item) => _perDrop.GetValueOrDefault(item, 1);

    /// <summary>The character asked for, else the last one played.</summary>
    public Character? Find(string? name) => Characters.FirstOrDefault(c => c.Name == name) ?? Characters.FirstOrDefault();

    internal static Played From(File? f) => f is null ? None : new Played(
        f.Chars.Select(c => new Character(c.Name, c.Class, c.Level, c.Last, c.Kills.Select(k =>
            new Kills((int)k[0], (int)k[1], (int)k[2], k[3], (int)k[4], k[5], (int)k[6], k[7], k.Length > 8 && k[8] != 0)).ToList())).ToList(),
        Read(f.Loot), Read(f.Skin),
        f.Sessions?.Select(s => new Session(s.Who, s.Level, s.Map, s.X, s.Y, s.Start, s.End, s.Kills, s.Seconds, s.Coin, s.Xp, s.Rested, s.Buffed,
            Pairs(s.Mobs), Pairs(s.Items))).ToList(), f.Names);

    private static Dictionary<int, int> Pairs(int[] row) => row.Chunk(2).ToDictionary(p => p[0], p => p[1]);

    private static Dictionary<int, Loot> Read(double[][] rows) => rows.ToDictionary(r => (int)r[0], r =>
        new Loot((int)r[1], r[2], r.Skip(3).Chunk(3).ToDictionary(i => (int)i[0], i => new LootCount((int)i[1], (int)i[2]))));

    /// <summary>Rows as build.lua writes them.</summary>
    internal sealed record File(List<CharacterFile> Chars, double[][] Loot, double[][] Skin, List<SessionFile>? Sessions = null, Dictionary<int, string>? Names = null);

    internal sealed record SessionFile(string Who, int Level, int Map, double X, double Y, long Start, long End, int Kills, double Seconds, double Coin,
        double Xp, double Rested, int Buffed, int[] Mobs, int[] Items);

    internal sealed record CharacterFile(string Name, string? Class, int Level, long Last, double[][] Kills);
}
