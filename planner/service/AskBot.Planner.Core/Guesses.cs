namespace AskBot.Planner.Core;

/// <summary>Numbers nobody has measured. Each is shown as a guess on the pages.</summary>
public static class Guesses
{
    /// <summary>Of the listings that disappear between scans, the part that sold (the rest expired).</summary>
    public const double SoldShare = 0.6;

    /// <summary>Of auctions that left before they could expire: the share cancelled, not sold.</summary>
    public const double CancelShare = 0.2;

    /// <summary>A usual price is steady if the upper quarter of the month's lowest prices is under this many times the lower quarter.</summary>
    public const double SteadySwing = 1.35;

    /// <summary>Auction Prices' lists of what is well below and well above its usual price, with at least this many listed.</summary>
    public const double BelowUsual = 0.8, AboveUsual = 1.3;
    public const int EnoughListed = 10;

    /// <summary>And worth at least this: on cheap things the profit isn't worth the clicks.</summary>
    public const long WorthALook = 5000;

    /// <summary>Best buys: at most this share of the usual price, with at least this many listed.</summary>
    public const double DipUnder = 0.85;
    public const int DipListed = 5;

    /// <summary>And at least this many leaving the auction house a day: else you may never resell it.</summary>
    public const double DipLeaves = 2;

    /// <summary>The least chance of a profit to list it as a best buy.</summary>
    public const double WorthAChance = 0.5;

    /// <summary>What costs up to this many times the lowest price still counts as the bargain.</summary>
    public const double DipReach = 1.05;

    /// <summary>You resell this much under the lowest price of the time.</summary>
    public const double Undercut = 0.01;

    /// <summary>The part of an item's daily sales you can take.</summary>
    public const double MarketShare = 0.3;

    /// <summary>How far the price has fallen, by the time you've sold all the market takes.</summary>
    public const double Slide = 0.3;

    /// <summary>My crafts: low supply is at most this share of what is usually listed, for what usually has at least so many.</summary>
    public const double LowSupply = 0.5, UsuallyListed = 4;

    /// <summary>A profit under this share of the mats' cost goes with one undercut or lost deposit.</summary>
    public const double CraftMargin = 0.1;

    /// <summary>Less profit than this on all you'd make isn't worth listing: 10 silver.</summary>
    public const long WorthCrafting = 1000;

    /// <summary>
    /// A craft's price, or its mats', against usual: when to sell, make or wait. From scans of 24 November to 30 December: at 1.3 or more, 6 to 8 in 10
    /// crafts were 5% or more cheaper a day or two later; at 1.1 to 1.3 half were; under 0.9, 6 in 10 were 5% or more dearer within a week.
    /// </summary>
    public const double FarOver = 1.3, Over = 1.1, Under = 0.9;

    /// <summary>With this many times the usual number listed, a low price came back only half the time.</summary>
    public const double Crowded = 1.5;

    /// <summary>With at most this share of the usual number left, of an item with at least so many, a jump in price is a gap between sellers.</summary>
    public const double GapSupply = 0.05, GapListed = 20;

    /// <summary>Selling crafts to a vendor: stop when the next one's profit is under this share of its mats (listings move while you buy).</summary>
    public const double VendorMargin = 0.05;

    /// <summary>The most crafts counted for a vendor, and the least profit on all of them to list it: 1 silver.</summary>
    public const int MostVendored = 100;
    public const long WorthVendoring = 100;

    /// <summary>More of one item than this isn't suggested, however many sell.</summary>
    public const int MostCrafts = 20;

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
