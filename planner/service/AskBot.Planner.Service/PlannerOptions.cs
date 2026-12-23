namespace AskBot.Planner.Service;

/// <summary>The "Planner" section of config.json in the data folder.</summary>
public sealed class PlannerOptions
{
    public const string Section = "Planner";

    public static string DefaultDataFolder { get; } =
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "AskBotPlanner");

    /// <summary>The game's _forever_ folder.</summary>
    public string WowFolder { get; set; } = @"C:\Program Files (x86)\World of Warcraft\_forever_";

    /// <summary>The repository's planner folder: build.lua and the pages. "install" sets it.</summary>
    public string PlannerFolder { get; set; } = "";

    /// <summary>The WTF\Account folder to use. Empty: the one with the largest AuctionDB file.</summary>
    public string Account { get; set; } = "";

    /// <summary>Empty: the usual install folder, then the PATH.</summary>
    public string LuaJit { get; set; } = "";

    public string DataFolder { get; set; } = DefaultDataFolder;
    public int Port { get; set; } = 5187;
    public double BuildTimeoutSeconds { get; set; } = 60;
    public double SettleSeconds { get; set; } = 5;
    public double PollSeconds { get; set; } = 300;

    public string LuaJitPath
    {
        get
        {
            if (LuaJit.Length > 0) return LuaJit;
            var usual = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "Programs", "LuaJIT", "bin", "luajit.exe");
            return File.Exists(usual) ? usual : "luajit";
        }
    }

    /// <summary>For running from the source tree: the nearest folder above the program with a build.lua.</summary>
    public static string FindPlannerFolder()
    {
        for (var d = new DirectoryInfo(AppContext.BaseDirectory); d is not null; d = d.Parent)
        {
            if (File.Exists(Path.Combine(d.FullName, "build.lua"))) return d.FullName;
        }

        return "";
    }
}
