namespace AskBot.Planner.Core;

/// <summary>
/// The zones that belong to one side in Classic, by uiMapId: guards, towns and flights there are the other side's enemies.
/// Every other zone is contested or not known. The same list is in AskBot's FarmFinder.lua.
/// </summary>
public static class Territory
{
    // Elwynn Forest, Dun Morogh, Teldrassil, Westfall, Loch Modan, Darkshore, Stormwind, Ironforge, Darnassus
    private static readonly HashSet<int> Alliance = [1429, 1426, 1438, 1436, 1432, 1439, 1453, 1455, 1457];

    // Durotar, Mulgore, Tirisfal Glades, Silverpine Forest, The Barrens, Orgrimmar, Thunder Bluff, Undercity
    private static readonly HashSet<int> Horde = [1411, 1412, 1420, 1421, 1413, 1454, 1456, 1458];

    /// <param name="side">'A', 'H', or null when it isn't known: then nothing is hostile.</param>
    public static bool IsHostile(int zone, char? side) => side switch
    {
        'A' => Horde.Contains(zone),
        'H' => Alliance.Contains(zone),
        _ => false,
    };

    /// <summary>The side of an auction house, from its name: "eu-forever-pve Alliance".</summary>
    public static char? SideOf(string house) =>
        house.EndsWith("Alliance", StringComparison.Ordinal) ? 'A' : house.EndsWith("Horde", StringComparison.Ordinal) ? 'H' : null;
}
