using Microsoft.Win32;

namespace AskBot.Planner.Service;

/// <summary>Finds the game's _forever_ folder.</summary>
public static class WowFolder
{
    public const string Name = "_forever_";

    /// <summary>The first real one: what Windows knows, then the usual places on each fixed drive.</summary>
    public static string? Find() => Candidates().FirstOrDefault(IsOne);

    public static bool IsOne(string folder) =>
        Directory.Exists(Path.Combine(folder, "Interface", "AddOns")) && Directory.Exists(Path.Combine(folder, "WTF"));

    /// <summary>What was picked, the _forever_ folder in it, or the one beside it; null if none is one.</summary>
    public static string? Near(string picked)
    {
        picked = Path.TrimEndingDirectorySeparator(picked);
        string[] tries =
        [
            picked, Path.Combine(picked, Name), Path.Combine(picked, "World of Warcraft", Name),
            Path.Combine(Path.GetDirectoryName(picked) ?? picked, Name),
        ];
        return tries.FirstOrDefault(f => Path.GetFileName(f).Equals(Name, StringComparison.OrdinalIgnoreCase) && IsOne(f));
    }

    private static IEnumerable<string> Candidates()
    {
        // It names the folder of whichever version of the game was installed last.
        using (var key = Registry.LocalMachine.OpenSubKey(@"SOFTWARE\WOW6432Node\Blizzard Entertainment\World of Warcraft"))
        {
            if (key?.GetValue("InstallPath") is string installed && installed.Length > 0 && Near(installed) is { } near) yield return near;
        }

        foreach (var drive in DriveInfo.GetDrives().Where(d => d.DriveType == DriveType.Fixed && d.IsReady))
        {
            foreach (var parent in (string[])["Program Files (x86)", "Program Files", "", "Games", "Battle.net", "Blizzard"])
            {
                yield return Path.Combine(drive.RootDirectory.FullName, parent, "World of Warcraft", Name);
            }
        }
    }
}
