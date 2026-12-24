using System.Reflection;

namespace AskBot.Planner.Service;

/// <summary>
/// The pages, the Lua scripts and LuaJIT inside the downloaded program (built with Standalone=true). A build from the
/// source tree has none and uses the files of the planner folder.
/// </summary>
public static class BundledFiles
{
    private const string Prefix = "bundle/";
    private static readonly Assembly Program = typeof(BundledFiles).Assembly;

    public static IReadOnlyList<string> Names { get; } =
        [.. Program.GetManifestResourceNames().Where(n => n.StartsWith(Prefix, StringComparison.Ordinal)).Select(n => n[Prefix.Length..])];

    public static bool Any => Names.Count > 0;

    public static string Folder(string dataFolder) => Path.Combine(dataFolder, "program");

    /// <summary>Writes the files that are missing or differ, so an unchanged script doesn't cause a rebuild.</summary>
    public static string Extract(string dataFolder)
    {
        var folder = Folder(dataFolder);
        Directory.CreateDirectory(folder);
        foreach (var name in Names)
        {
            using var stream = Program.GetManifestResourceStream(Prefix + name)!;
            using var memory = new MemoryStream();
            stream.CopyTo(memory);
            var content = memory.ToArray();
            var path = Path.Combine(folder, name);
            if (!File.Exists(path) || !File.ReadAllBytes(path).AsSpan().SequenceEqual(content)) File.WriteAllBytes(path, content);
        }

        return folder;
    }
}
