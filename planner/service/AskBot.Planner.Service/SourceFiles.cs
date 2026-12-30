using System.Globalization;
using Microsoft.Extensions.Options;

namespace AskBot.Planner.Service;

/// <summary>State of the files a build reads. SavedAt: when the game last wrote saved variables.</summary>
public sealed record SourceState(string Fingerprint, long? SavedAt);

/// <summary>Finds the files build.lua reads and notes their size and time. Never opens them.</summary>
public sealed class SourceFiles(IOptions<PlannerOptions> options)
{
    private static readonly string[] SavedNames = ["AuctionDB.lua", "Auctionator.lua", "AskBot.lua"];

    private static readonly string[] RecipeNames =
        ["ForeverRecipes.toc", "Data/Recipes.lua", "Data/Sources.lua", "Data/Npcs.lua"];

    public string AccountRoot => Path.Combine(options.Value.WowFolder, "WTF", "Account");

    /// <summary>The state of the forever-db addon and the script that reads it.</summary>
    public string ReadWorld()
    {
        var o = options.Value;
        var addons = Path.Combine(o.WowFolder, "Interface", "AddOns");
        var files = new[] { "ForeverDB", "ForeverDB_Full" }.Select(n => new DirectoryInfo(Path.Combine(addons, n)))
            .SelectMany(d => d.Exists ? d.GetFiles("*.lua").Concat(d.GetFiles("*.toc")) : [])
            .Append(new FileInfo(Path.Combine(o.PlannerFolder, "build_world.lua")));
        return Fingerprint(files.OrderBy(f => f.FullName, StringComparer.Ordinal));
    }

    /// <summary>The account's saved files that a build reads; some may not exist.</summary>
    public IReadOnlyList<FileInfo> SavedFiles() => SavedFolder() is { } folder
        ? [.. SavedNames.Select(n => new FileInfo(Path.Combine(folder, n)))]
        : [];

    /// <summary>Each character's own AskBot file, with the recipes it knows.</summary>
    public IReadOnlyList<FileInfo> CharacterFiles() => SavedFolder() is { } folder && Directory.GetParent(folder) is { } account
        ? [.. account.EnumerateDirectories().Where(d => d.Name != "SavedVariables").SelectMany(realm => realm.EnumerateDirectories())
            .Select(c => new FileInfo(Path.Combine(c.FullName, "SavedVariables", "AskBot.lua"))).Where(f => f.Exists).OrderBy(f => f.FullName, StringComparer.Ordinal)]
        : [];

    public SourceState Read()
    {
        var o = options.Value;
        var saved = SavedFiles();
        var recipes = Path.Combine(o.WowFolder, "Interface", "AddOns", "ForeverRecipes");
        var disenchant = Path.Combine(o.WowFolder, "Interface", "AddOns", "AuctionFlip", "Data");
        var others = RecipeNames.Select(n => new FileInfo(Path.Combine(recipes, n)))
            .Append(new FileInfo(Path.Combine(disenchant, "DisenchantBands.lua"))).Append(new FileInfo(Path.Combine(disenchant, "NoDisenchant.lua")))
            .Append(new FileInfo(Path.Combine(o.PlannerFolder, "gear.json")))
            .Append(new FileInfo(Path.Combine(o.PlannerFolder, "build.lua")));

        var fingerprint = Fingerprint(saved.Concat(CharacterFiles()).Concat(others));
        var times = saved.Where(f => f.Exists)
            .Select(f => new DateTimeOffset(f.LastWriteTimeUtc).ToUnixTimeSeconds()).ToList();
        return new SourceState(fingerprint, times.Count > 0 ? times.Max() : null);
    }

    public static string Fingerprint(IEnumerable<FileInfo> files) => string.Join('\n', files.Select(f => f.Exists
        ? string.Create(CultureInfo.InvariantCulture, $"{f.FullName}|{f.Length}|{f.LastWriteTimeUtc.Ticks}")
        : $"{f.FullName}|missing"));

    /// <summary>The same choice as build.lua: the account set, else the one with the largest AuctionDB file.</summary>
    private string? SavedFolder()
    {
        var root = new DirectoryInfo(AccountRoot);
        if (!root.Exists) return null;
        var account = options.Value.Account;
        return root.EnumerateDirectories()
            .Where(d => account.Length == 0 || d.Name.Equals(account, StringComparison.OrdinalIgnoreCase))
            .Select(d => Path.Combine(d.FullName, "SavedVariables"))
            .Select(d => (Folder: d, Db: new FileInfo(Path.Combine(d, "AuctionDB.lua"))))
            .Where(x => x.Db.Exists && x.Db.Length > 0)
            .OrderByDescending(x => x.Db.Length)
            .Select(x => x.Folder)
            .FirstOrDefault();
    }
}
