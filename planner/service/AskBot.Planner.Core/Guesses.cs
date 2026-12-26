namespace AskBot.Planner.Core;

/// <summary>Numbers nobody has measured. Each is shown as a guess on the pages.</summary>
public static class Guesses
{
    /// <summary>Of the listings that disappear between scans, the part that sold (the rest expired).</summary>
    public const double SoldShare = 0.6;

    /// <summary>The part of an item's daily sales you can take.</summary>
    public const double MarketShare = 0.3;

    /// <summary>How far the price has fallen, by the time you've sold all the market takes.</summary>
    public const double Slide = 0.3;

    public const double AuctionCut = 0.05;
    /// <summary>Seconds a fight takes, and between fights besides the run to the next mob: only until AskBot has timed yours.</summary>
    public const double KillSeconds = 20;

    public const double LootSeconds = 4;

    /// <summary>Your own kills count this many levels either side: a much weaker you was slower.</summary>
    public const int PaceLevels = 3;

    /// <summary>Your average fight is used from this many timed kills.</summary>
    public const int MinTimedKills = 5;
    /// <summary>My Farms: fewer kills or corpses of a mob than this are marked as too few to go by.</summary>
    public const int EnoughKills = 10;
    /// <summary>My Farms: hours a day of a mob its loot is sold from, the Farm page's own default.</summary>
    public const double SessionHours = 2;

    /// <summary>
    /// Recorded XP per kill follows Classic's rule, but a tenth of forever-db's is double: the rested bonus left in. More
    /// than this many times the rule isn't believed.
    /// </summary>
    public const double MaxXpOverRule = 1.3;

    /// <summary>The estimate for a mob counts as this many of your own timed kills of it.</summary>
    public const double PaceWeight = 10;

    /// <summary>How many of an item come in a drop starts as this many drops of one.</summary>
    public const double CountWeight = 1;

    /// <summary>A drop forever-db lists without a believable chance counts from this many of your own corpses.</summary>
    public const int MinOwnCorpses = 30;

    public const double YardsPerSecond = 7;
    public const double RespawnSeconds = 300;

    /// <summary>Spawns closer than this are one farming spot.</summary>
    public const double LinkYards = 60;

    /// <summary>A drop chance or coin average counts as this many corpses of the usual one, plus what was looted.</summary>
    public const double ChanceWeight = 100;

    public const double CoinWeight = 10;

    /// <summary>With no usual chance to go by, a drop needs this many corpses looted in all, or it's left out.</summary>
    public const double MinCorpses = 30;

    /// <summary>
    /// The databases have a few impossible chances (an epic at 3% from an ordinary skeleton; 1 in 1,000 of their green
    /// chances is above 2.5%). A green or better above this that no player has counted is left out.
    /// </summary>
    public const double MaxUncountedChance = 0.05;

    /// <summary>Dropped by this many kinds of mob: a world drop, so its chance hardly depends on the mob.</summary>
    public const int WorldDropSources = 50;

    /// <summary>The most a world drop's uncounted chance may be, in times its usual one.</summary>
    public const double WorldDropSpread = 10;

    /// <summary>The cap holds for chances players counted too, until this many corpses.</summary>
    public const int WorldDropCorpses = 300;

    /// <summary>Fewer mobs than this at a spot is a named mob or a straggler, where RespawnSeconds means nothing.</summary>
    public const double MinSpawns = 3;

    /// <summary>forever-db gives skinning chances from 3 corpses up, without saying how many.</summary>
    public const double SkinnedCorpses = 10;

    /// <summary>Items without a required level, and rewards of quests whose level isn't known, are taken as had this far below their item level.</summary>
    public const int GearLevelBelowItem = 5;

    /// <summary>A quest can be done this many levels below its own level, if it can be taken by then.</summary>
    public const int QuestLevelsAhead = 3;

    /// <summary>A weapon in the off hand does this much of its damage: Classic's rule, talents aside.</summary>
    public const double OffHandDamage = 0.5;

    /// <summary>What damage of one school counts for, next to spell power: it may not be the school you use.</summary>
    public const double SchoolDamage = 0.5;

    /// <summary>Hours before the last AH scan that an item may have been seen and still count as listed.</summary>
    public const double ListedHours = 6;
}
