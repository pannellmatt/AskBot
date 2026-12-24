using System.Diagnostics;
using System.Text.Json;
using System.Text.Json.Nodes;
using Microsoft.Win32;

namespace AskBot.Planner.Service;

/// <summary>Start at login for the current user (HKCU Run key, no admin rights), and stopping the service.</summary>
public static class Installer
{
    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string RunValue = "AskBotPlanner";
    public const string MutexName = @"Local\AskBotPlanner";
    public const string StopEventName = @"Local\AskBotPlanner.Stop";

    public static string ConfigPath { get; } = Path.Combine(PlannerOptions.DefaultDataFolder, "config.json");

    public static int Install(string plannerFolder, string? wowFolder)
    {
        plannerFolder = Path.GetFullPath(plannerFolder);
        if (!File.Exists(Path.Combine(plannerFolder, "build.lua"))) return Fail($"No build.lua in {plannerFolder}");
        if (wowFolder is not null && !Directory.Exists(wowFolder)) return Fail($"No such folder: {wowFolder}");

        WriteConfig(ConfigPath, plannerFolder, wowFolder);
        var exe = Environment.ProcessPath!;
        StartAtLogin(exe);
        using var started = Process.Start(new ProcessStartInfo(exe) { UseShellExecute = true });
        Console.WriteLine("Installed: the planner starts when you log in to Windows, and is starting now.");
        return 0;
    }

    public static void StartAtLogin(string exe)
    {
        using var key = Registry.CurrentUser.CreateSubKey(RunKey);
        key.SetValue(RunValue, $"\"{exe}\"");
    }

    public static int Uninstall()
    {
        using (var key = Registry.CurrentUser.OpenSubKey(RunKey, writable: true)) key?.DeleteValue(RunValue, throwOnMissingValue: false);
        var code = Stop();
        Console.WriteLine($"The planner no longer starts at login. Its data and settings are still in {PlannerOptions.DefaultDataFolder}.");
        return code;
    }

    public static int Stop()
    {
        if (!EventWaitHandle.TryOpenExisting(StopEventName, out var stop))
        {
            Console.WriteLine("The planner service isn't running.");
            return 0;
        }

        using (stop) stop.Set();
        using var mutex = new Mutex(false, MutexName);
        try
        {
            if (!mutex.WaitOne(TimeSpan.FromSeconds(15))) return Fail("The planner service didn't stop.");
            mutex.ReleaseMutex();
        }
        catch (AbandonedMutexException)
        {
            mutex.ReleaseMutex(); // The service ended, which is what we waited for.
        }

        Console.WriteLine("Planner service stopped.");
        return 0;
    }

    /// <summary>The WowFolder in the file, if any.</summary>
    public static string? ConfiguredWowFolder(string path)
    {
        try
        {
            return File.Exists(path) ? (string?)JsonNode.Parse(File.ReadAllText(path))?[PlannerOptions.Section]?[nameof(PlannerOptions.WowFolder)] : null;
        }
        catch (Exception e) when (e is JsonException or InvalidOperationException)
        {
            return null;
        }
    }

    /// <summary>Sets the folders and keeps every other setting in the file. No planner folder: the files inside the program.</summary>
    public static void WriteConfig(string path, string? plannerFolder, string? wowFolder)
    {
        var root = File.Exists(path) ? JsonNode.Parse(File.ReadAllText(path)) as JsonObject ?? [] : [];
        if (root[PlannerOptions.Section] is not JsonObject section) root[PlannerOptions.Section] = section = [];
        if (plannerFolder is not null) section[nameof(PlannerOptions.PlannerFolder)] = plannerFolder;
        else section.Remove(nameof(PlannerOptions.PlannerFolder));
        if (wowFolder is not null) section[nameof(PlannerOptions.WowFolder)] = Path.GetFullPath(wowFolder);
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        File.WriteAllText(path, root.ToJsonString(new JsonSerializerOptions { WriteIndented = true }));
    }

    private static int Fail(string message)
    {
        Console.Error.WriteLine(message);
        return 1;
    }
}
