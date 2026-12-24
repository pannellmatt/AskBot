namespace AskBot.Planner.Core;

public enum Slot
{
    Head, Neck, Shoulders, Back, Chest, Wrists, Hands, Waist, Legs, Feet, Ring1, Ring2, Trinket1, Trinket2, MainHand, OffHand, Ranged,
}

/// <summary>White or grey gear, which gear.json doesn't list: only armour and weapon damage.</summary>
public sealed record PlainGear(string Name, bool TwoHand, double Armor, double Dps);

/// <param name="Worn">What the character wears, as "item" or "item:suffix" by the game's slot number.</param>
/// <param name="Skills">Weapon and armour skills trained; empty: not known, so what the class can learn.</param>
/// <param name="QuestsDone">Their rewards can't be had any more.</param>
public sealed record WornGear(string Name, string Class, char? Side, int Level, string? Spec, long SavedAt, IReadOnlyDictionary<int, string> Worn,
    IReadOnlyDictionary<int, PlainGear> Plain, IReadOnlySet<string> Skills, IReadOnlySet<int> QuestsDone, IReadOnlyDictionary<string, int>? Ranks = null);

/// <param name="Sources">The kinds of <see cref="GearSource"/> to look at.</param>
/// <param name="MaxPrice">The most copper to pay for one item; null: no limit.</param>
public sealed record UpgradeRequest(string Class, string? Spec, int Level, char? Side, IReadOnlySet<string> Sources, double? MaxPrice = null);

/// <summary>One item as it can be had: a random suffix makes it another one.</summary>
/// <param name="Score">Without hit, when the spec has a hit curve.</param>
/// <param name="Hit">In percent, for the curve; 0 when hit is in the score.</param>
/// <param name="Copies">How many of it can be worn: 1 if unique or a quest's reward.</param>
public sealed record Candidate(GearItem Item, int SuffixId, string Name, double Score, double OffHandScore, double Hit, double? Price, bool IsWorn,
    IReadOnlyList<GearSource> Sources, IReadOnlyDictionary<string, double> Stats, int Copies, string? Needs, int Level = 1, bool LevelGuessed = false);

public sealed record SlotResult(Slot Slot, Candidate? Now, Candidate? Best, double Gain, IReadOnlyList<(Candidate Item, double Gain)> Others);

public sealed record UpgradeResult(GearSpec Spec, double Now, double Best, IReadOnlyList<SlotResult> Slots, int Considered);

/// <summary>Finds the best whole set a character could wear, not only the best item for each slot.</summary>
/// <param name="quests">Quest levels from forever-db, if it is installed.</param>
public sealed class UpgradeFinder(GearData data, IReadOnlyDictionary<int, QuestLevel>? quests = null)
{
    private const int Starts = 20, Finals = 5;
    private static readonly int SlotCount = Enum.GetValues<Slot>().Length;

    /// <summary>The game's slot numbers.</summary>
    private static readonly Dictionary<int, Slot> GameSlots = new()
    {
        [1] = Slot.Head, [2] = Slot.Neck, [3] = Slot.Shoulders, [5] = Slot.Chest, [6] = Slot.Waist, [7] = Slot.Legs, [8] = Slot.Feet, [9] = Slot.Wrists,
        [10] = Slot.Hands, [11] = Slot.Ring1, [12] = Slot.Ring2, [13] = Slot.Trinket1, [14] = Slot.Trinket2, [15] = Slot.Back, [16] = Slot.MainHand,
        [17] = Slot.OffHand, [18] = Slot.Ranged,
    };

    private static readonly int[][] Pairs = [[(int)Slot.Ring1, (int)Slot.Ring2], [(int)Slot.Trinket1, (int)Slot.Trinket2], [(int)Slot.MainHand, (int)Slot.OffHand]];

    private static readonly int[][] AllPairs = [.. from a in Enumerable.Range(0, SlotCount) from b in Enumerable.Range(a + 1, SlotCount - a - 1) select new[] { a, b }];

    public UpgradeResult Find(UpgradeRequest request, WornGear? me, House? house)
    {
        if (!data.Classes.TryGetValue(request.Class, out var rules)) throw new ArgumentException($"Unknown class {request.Class}", nameof(request));
        var spec = data.SpecFor(rules, request.Spec, request.Level);
        var worn = new Candidate?[SlotCount];
        foreach (var (number, key) in me?.Worn ?? new Dictionary<int, string>())
        {
            if (GameSlots.TryGetValue(number, out var slot)) worn[(int)slot] = Worn(key, slot, me!.Plain.GetValueOrDefault(number), spec);
        }

        var pool = Pool(request, rules, spec, me, house);
        foreach (var c in worn) if (c is not null) pool.Add(c);
        var bySlot = Enum.GetValues<Slot>().Select(s => Prune(pool.Where(c => Fits(c.Item, s, rules)).ToList())).ToArray();
        // What is worn stays possible, whatever else is known about it.
        for (var s = 0; s < SlotCount; s++) if (worn[s] is { } w && !bySlot[s].Contains(w)) bySlot[s].Add(w);

        var best = Optimise(bySlot, worn, spec);
        KeepWorn(best, worn, spec);
        var bestValue = Value(best, spec);
        var slots = Enum.GetValues<Slot>().Select(s => Result(s, best, worn, bySlot[(int)s], spec)).ToList();
        return new UpgradeResult(spec, Value(worn, spec), bestValue, slots, pool.Count);
    }

    private static SlotResult Result(Slot slot, Candidate?[] best, Candidate?[] worn, List<Candidate> options, GearSpec spec)
    {
        // Each is judged on what you wear now: the one change's own gain, not that of the whole new set.
        double GainOf(Candidate? c)
        {
            var set = (Candidate?[])worn.Clone();
            set[(int)slot] = c;
            if (slot == Slot.MainHand && c?.Item.Hand == GearItem.TwoHand) set[(int)Slot.OffHand] = null;
            if (slot == Slot.OffHand && c is not null && set[(int)Slot.MainHand]?.Item.Hand == GearItem.TwoHand) set[(int)Slot.MainHand] = best[(int)Slot.MainHand];
            return Legal(set) ? Value(set, spec) - Value(worn, spec) : double.NaN;
        }

        var pick = best[(int)slot];
        var others = options.Where(c => !ReferenceEquals(c, pick) && !c.IsWorn).Select(c => (Item: c, Gain: GainOf(c)))
            .Where(x => x.Gain > 0).OrderByDescending(x => x.Gain).DistinctBy(x => x.Item.Item.Id).Take(5).ToList();
        var gain = pick is null || ReferenceEquals(pick, worn[(int)slot]) ? 0 : GainOf(pick);
        return new SlotResult(slot, worn[(int)slot], pick, double.IsNaN(gain) ? 0 : gain, others);
    }

    /// <summary>No change that gains nothing: what is worn stays, and an empty slot stays empty.</summary>
    private static void KeepWorn(Candidate?[] best, Candidate?[] worn, GearSpec spec)
    {
        for (var s = 0; s < SlotCount; s++)
        {
            if (ReferenceEquals(best[s], worn[s])) continue;
            var (value, pick) = (Value(best, spec), best[s]);
            best[s] = worn[s];
            if (!Legal(best) || Value(best, spec) < value - 1e-9) best[s] = pick;
        }
    }

    /// <summary>The set's score; with a hit curve, hit counts for the set as a whole.</summary>
    public static double Value(IReadOnlyList<Candidate?> set, GearSpec spec)
    {
        double sum = 0, hit = 0;
        for (var i = 0; i < set.Count; i++)
        {
            if (set[i] is not { } c) continue;
            sum += i == (int)Slot.OffHand ? c.OffHandScore : c.Score;
            hit += c.Hit;
        }

        return sum + HitValue(spec, hit);
    }

    public static double HitValue(GearSpec spec, double percent)
    {
        if (spec.Hit.Count == 0) return 0;
        for (var i = 1; i < spec.Hit.Count; i++)
        {
            var (a, b) = (spec.Hit[i - 1], spec.Hit[i]);
            if (percent <= b.Percent) return a.Value + (b.Value - a.Value) * Math.Max(0, percent - a.Percent) / (b.Percent - a.Percent);
        }

        return spec.Hit[^1].Value;
    }

    /// <summary>No off hand beside a two-hander, no unique item twice, and no more of a kind than may be worn at once.</summary>
    public static bool Legal(IReadOnlyList<Candidate?> set)
    {
        if (set[(int)Slot.MainHand]?.Item.Hand == GearItem.TwoHand && set[(int)Slot.OffHand] is not null) return false;
        for (var i = 0; i < set.Count; i++)
        {
            if (set[i] is not { } a) continue;
            int same = 1, category = 1;
            for (var j = 0; j < i; j++)
            {
                if (set[j] is not { } b) continue;
                if (b.Item.Id == a.Item.Id) same++;
                if (a.Item.LimitCategory != 0 && b.Item.LimitCategory == a.Item.LimitCategory) category++;
            }

            if (same > Math.Min(a.Copies, a.Item.Unique ? 1 : 2)) return false;
            if (a.Item.LimitCategory != 0 && category > Math.Max(1, a.Item.LimitQuantity)) return false;
        }

        return true;
    }

    /// <summary>
    /// Improves one slot, then one pair (rings, trinkets, weapons), at a time until nothing changes: from what is worn, from
    /// nothing, and from random sets, since one start can end at a set that no single change improves. Then every pair of slots
    /// for each different set that gave: less hit in one slot may only pay with more in another.
    /// </summary>
    public static Candidate?[] Optimise(IReadOnlyList<List<Candidate>> bySlot, Candidate?[] worn, GearSpec spec)
    {
        var random = new Random(60); // the same answer each time
        var found = new Dictionary<double, Candidate?[]>();
        for (var start = 0; start < Starts; start++)
        {
            var set = new Candidate?[SlotCount];
            if (start == 0 && Legal(worn)) worn.CopyTo(set, 0);
            else if (start > 1)
            {
                for (var s = 0; s < SlotCount; s++)
                {
                    if (bySlot[s].Count == 0) continue;
                    set[s] = bySlot[s][random.Next(bySlot[s].Count)];
                    if (!Legal(set)) set[s] = null;
                }
            }

            Improve(set, bySlot, spec, Pairs);
            found.TryAdd(Math.Round(Value(set, spec), 6), set); // on a tie the one that began with what is worn
        }

        var ends = found.OrderByDescending(f => f.Key).Take(Finals).Select(f => f.Value).ToList();
        foreach (var set in ends) Improve(set, bySlot, spec, AllPairs);
        return ends.MaxBy(set => Value(set, spec))!;
    }

    private static void Improve(Candidate?[] set, IReadOnlyList<List<Candidate>> bySlot, GearSpec spec, int[][] pairs)
    {
        for (var changed = true; changed;)
        {
            changed = false;
            for (var s = 0; s < SlotCount; s++) changed |= Try(set, [s], bySlot, spec);
            foreach (var pair in pairs) changed |= Try(set, pair, bySlot, spec);
        }
    }

    private static bool Try(Candidate?[] set, int[] slots, IReadOnlyList<List<Candidate>> bySlot, GearSpec spec)
    {
        var bestValue = Value(set, spec);
        var trial = (Candidate?[])set.Clone();
        var found = false;
        foreach (var a in bySlot[slots[0]].Prepend(null))
        {
            trial[slots[0]] = a;
            foreach (var b in slots.Length > 1 ? bySlot[slots[1]].Prepend(null) : [null])
            {
                if (slots.Length > 1) trial[slots[1]] = b;
                var value = Value(trial, spec);
                if (value <= bestValue + 1e-9 || !Legal(trial)) continue;
                bestValue = value;
                foreach (var s in slots) set[s] = trial[s];
                found = true;
            }
        }

        return found;
    }

    /// <summary>Leaves out what 8 other items beat in every way: more than a pair, unique items and the page's list of others need.</summary>
    private static List<Candidate> Prune(List<Candidate> list)
    {
        var kept = new List<Candidate>();
        foreach (var c in list.OrderByDescending(c => c.Score).ThenByDescending(c => c.Hit))
        {
            var better = kept.Where(k => k.Hit >= c.Hit && k.OffHandScore >= c.OffHandScore && k.Item.LimitCategory == 0
                && (k.Item.Hand == GearItem.TwoHand) == (c.Item.Hand == GearItem.TwoHand)).DistinctBy(k => k.Item.Id).Count();
            if (better < 8 || c.IsWorn) kept.Add(c);
        }

        return kept;
    }

    private List<Candidate> Pool(UpgradeRequest request, ClassRules rules, GearSpec spec, WornGear? me, House? house)
    {
        var pool = new List<Candidate>();
        var number = GearData.ClassNumber(rules.Name);
        foreach (var item in data.Items.Values)
        {
            if (item.RequiredLevel > request.Level || item.Quality < 2) continue;
            if (item.Profession is { } profession && (me?.Skills.Contains(profession) != true
                || (me.Ranks?.GetValueOrDefault(profession) ?? 0) < item.ProfessionRank)) continue;
            if (item.Classes.Count > 0 && !item.Classes.Contains(number)) continue;
            if (item.Side is { } side && request.Side is { } mine && side != mine) continue;
            if (!CanUse(item, rules, request.Level, me?.Skills, out var needs)) continue;

            var sources = item.Sources.Where(s => request.Sources.Contains(s.Kind) && (s.Side is null || request.Side is null || s.Side == request.Side)
                // Bound when made: only for who makes it. A crafted source's text is its profession.
                && !(s.Kind == "crafted" && item.Bind == 1 && me?.Skills.Contains(s.Text) != true)
                && !(s.Quest != 0 && me?.QuestsDone.Contains(s.Quest) == true) && item.LevelFrom(s, quests).Level <= request.Level).ToList();
            if (sources.Count > 0)
            {
                var (level, guessed) = sources.Select(s => item.LevelFrom(s, quests)).MinBy(l => l.Level);
                pool.Add(Make(item, 0, spec, null, sources, needs) with { Level = level, LevelGuessed = guessed });
            }

            if (house is null || !request.Sources.Contains("ah") || item.Bind == 1) continue;
            foreach (var (suffix, quote) in house.Listed(item.Id))
            {
                if (quote > request.MaxPrice) continue;
                pool.Add(Make(item, suffix, spec, quote, [new GearSource("ah", "Auction house")], needs) with { Level = Math.Max(1, item.RequiredLevel) });
            }
        }

        // The same item from more than one place: once, with every place.
        return pool.GroupBy(c => (c.Item.Id, c.SuffixId)).Select(g => g.First() with
        {
            Sources = g.SelectMany(c => c.Sources).ToList(),
            Price = g.Select(c => c.Price).FirstOrDefault(p => p is not null),
            Copies = g.Max(c => c.Copies),
        }).ToList();
    }

    private Candidate? Worn(string key, Slot slot, PlainGear? plain, GearSpec spec)
    {
        var parts = key.Split(':');
        if (!int.TryParse(parts[0], out var id)) return null;
        if (!data.Items.TryGetValue(id, out var item))
        {
            if (plain is null) return null;
            var type = slot switch { Slot.Ranged => GearItem.RangedSlot, Slot.MainHand or Slot.OffHand => GearItem.Weapons, _ => (int)slot + 1 };
            item = new GearItem(id, plain.Name, 1, type, 0, 0, plain.TwoHand ? GearItem.TwoHand : 2, 0, plain.Dps, 0, 0, false, 0, [], null, 0, 0, null, false,
                new Dictionary<string, double> { ["ARMOR"] = plain.Armor }, [], null);
        }

        // Everything after the item is a bonus; one of them can be its suffix.
        var suffix = parts.Skip(1).Select(p => int.TryParse(p, out var s) ? Math.Abs(s) : 0).FirstOrDefault(data.Suffixes.ContainsKey);
        return Make(item, suffix, spec, null, [], null) with { IsWorn = true, Copies = 2 };
    }

    private Candidate Make(GearItem item, int suffixId, GearSpec spec, double? price, IReadOnlyList<GearSource> sources, string? needs)
    {
        var stats = new Dictionary<string, double>(item.Stats);
        var name = item.Name;
        if (suffixId != 0 && data.Suffixes.TryGetValue(suffixId, out var suffix))
        {
            name += " " + suffix.Name;
            if (item.Points is { } p && suffix.ByPoints.TryGetValue(p, out var extra))
            {
                foreach (var (k, v) in extra) stats[k] = stats.GetValueOrDefault(k) + v;
            }
        }

        var hit = spec.Simulated ? stats.GetValueOrDefault("HIT") : 0;
        var score = Score(stats, spec);
        var dps = item.Type == GearItem.RangedSlot ? spec.Weights.GetValueOrDefault("RDPS") : spec.Weights.GetValueOrDefault("DPS");
        var onlyQuest = price is null && sources.Count > 0 && sources.All(s => s.Kind == "quest");
        return new Candidate(item, suffixId, name, score + dps * item.Dps, score + dps * item.Dps * Guesses.OffHandDamage, hit, price, false, sources, stats,
            item.Unique || onlyQuest ? 1 : 2, needs);
    }

    /// <summary>What a set of stats is worth, weapon damage and (with a curve) hit aside. In percent: hit, crit, haste, dodge and parry.</summary>
    public static double Score(IReadOnlyDictionary<string, double> stats, GearSpec spec)
    {
        var w = spec.Weights;
        double sum = 0;
        foreach (var (key, value) in stats)
        {
            sum += value * key switch
            {
                // One rating serves spells and weapons alike in Forever; AskBot's own weights have one or the other.
                "HIT" => spec.Simulated ? 0 : Math.Max(w.GetValueOrDefault("HIT"), w.GetValueOrDefault("SPELLHIT")),
                // The simulator's are per rating: 14 to a percent for crit, 10 for the others.
                "CRIT" => spec.Simulated ? w.GetValueOrDefault("CRIT") * 14 : Math.Max(w.GetValueOrDefault("CRIT"), w.GetValueOrDefault("SPELLCRIT")),
                "HASTE" or "EXP" when spec.Simulated => w.GetValueOrDefault(key) * 10,
                // Damage of one school, or without the healing: half, as in game, since it may be the wrong school.
                "SPX" => w.GetValueOrDefault("SP") * Guesses.SchoolDamage,
                _ => w.GetValueOrDefault(key),
            };
        }

        return sum;
    }

    private static readonly string[] WeaponSkills = ["Axes", "Two-Handed Axes", "Bows", "Guns", "Maces", "Two-Handed Maces", "Polearms", "Swords",
        "Two-Handed Swords", "Staves", "Fist Weapons", "Daggers", "Thrown", "Crossbows", "Wands"];

    /// <param name="needs">What it still takes: a skill to train.</param>
    public static bool CanUse(GearItem item, ClassRules rules, int level, IReadOnlySet<string>? skills, out string? needs)
    {
        needs = null;
        // Forever may give professions only, which says nothing about weapons and armour.
        var known = skills is not null && skills.Any(s => s is "Shield" or "Mail" or "Plate Mail" || Array.IndexOf(WeaponSkills, s) >= 0);
        if (item.Type == GearItem.Weapons && item.Weapon == GearItem.Shield)
        {
            if (!rules.Shield) return false;
            if (known && !skills!.Contains("Shield")) needs = "train Shield";
            return true;
        }

        if (item.Type is GearItem.Weapons or GearItem.RangedSlot)
        {
            if (item.Weapon == GearItem.Held) return true;
            switch (item.Ranged)
            {
                case 6: return rules.Name == "DRUID";
                case 7: return rules.Name == "PALADIN";
                case 8: return rules.Name == "SHAMAN";
            }

            if (SkillOf(item) is not { } skill) return false;
            var trained = known && skills!.Contains(skill);
            if (!trained && !rules.Weapons.Contains(skill)) return false;
            if (known && !trained) needs = $"train {skill}";
            return true;
        }

        if (item.Armor == 0 || item.Type == 4) return true; // jewellery, trinkets and cloaks
        if (item.Armor > (level >= 40 ? rules.Armor.From40 : rules.Armor.Before)) return false;
        if (item.Armor > rules.Armor.Before && known && !skills!.Contains(item.Armor == 4 ? "Plate Mail" : "Mail"))
        {
            needs = item.Armor == 4 ? "train Plate Mail" : "train Mail";
        }

        return true;
    }

    private static string? SkillOf(GearItem item) => (item.Ranged, item.Weapon, item.Hand == GearItem.TwoHand) switch
    {
        (1, _, _) => "Bows",
        (2, _, _) => "Crossbows",
        (3, _, _) => "Guns",
        (4, _, _) => "Thrown",
        (5, _, _) => "Wands",
        (_, 1, false) => "Axes",
        (_, 1, true) => "Two-Handed Axes",
        (_, 2, _) => "Daggers",
        (_, 3, _) => "Fist Weapons",
        (_, 4, false) => "Maces",
        (_, 4, true) => "Two-Handed Maces",
        (_, 6, _) => "Polearms",
        (_, 8, _) => "Staves",
        (_, 9, false) => "Swords",
        (_, 9, true) => "Two-Handed Swords",
        _ => null,
    };

    private static bool Fits(GearItem i, Slot slot, ClassRules rules) => slot switch
    {
        <= Slot.Feet => i.Type == (int)slot + 1,
        Slot.Ring1 or Slot.Ring2 => i.Type == 11,
        Slot.Trinket1 or Slot.Trinket2 => i.Type == 12,
        Slot.MainHand => i.Type == GearItem.Weapons && i.Hand is 1 or 2 or 4 && i.Weapon is not (GearItem.Shield or GearItem.Held),
        Slot.OffHand => i.Type == GearItem.Weapons && (i.Weapon is GearItem.Shield or GearItem.Held || (rules.DualWield && i.Hand is 2 or 3)),
        Slot.Ranged => i.Type == GearItem.RangedSlot,
        _ => false,
    };
}
