using System.Runtime.InteropServices;
using AskBot.Planner.Service;

// No arguments: run the service, or install it if this is the downloaded program outside its folder. Otherwise:
//   install <planner folder> [_forever_ folder]   from the source tree (service.cmd)
//   setup [_forever_ folder] [--quiet]            the downloaded program
//   uninstall [--quiet] | stop | run
var quiet = args.Contains("--quiet");
args = [.. args.Where(a => a != "--quiet")];
if (args.Length == 0 && BundledFiles.Any && !Setup.IsInstalledCopy) return Setup.Install(null, quiet);
if (args.Length > 0 && args is not ["run"])
{
    // A windowless program has no console of its own: write to the one it was started from.
    if (!Console.IsOutputRedirected) Native.AttachConsole(Native.ParentProcess);
    switch (args[0].ToLowerInvariant())
    {
        case "install" when args.Length is 2 or 3: return Installer.Install(args[1], args.Length == 3 ? args[2] : null);
        case "setup" when BundledFiles.Any && args.Length is 1 or 2: return Setup.Install(args.ElementAtOrDefault(1), quiet);
        case "uninstall" when BundledFiles.Any: return Setup.Uninstall(quiet);
        case "uninstall" when args.Length == 1: return Installer.Uninstall();
        case "stop" when args.Length == 1: return Installer.Stop();
        default:
            Console.Error.WriteLine("Use: install <planner folder> [_forever_ folder] | setup [_forever_ folder] [--quiet] | uninstall [--quiet] | stop | run");
            return 2;
    }
}

// Held until the process ends; "stop" waits for it.
using var single = new Mutex(true, Installer.MutexName, out var first);
if (!first) return 0;
using var stop = new EventWaitHandle(false, EventResetMode.AutoReset, Installer.StopEventName);

try
{
    await using var app = PlannerApp.Create();
    var wait = ThreadPool.RegisterWaitForSingleObject(stop, (_, _) => app.Lifetime.StopApplication(), null, Timeout.Infinite, true);
    await app.StartAsync(); // First, so a failed start (a taken port) shows no icon.
    using (TrayIcon.Show(app)) await app.WaitForShutdownAsync();
    wait.Unregister(null);
    return 0;
}
catch (Exception e)
{
    // Nobody sees a windowless program's errors (a taken port, a broken config.json), so leave a note.
    Directory.CreateDirectory(PlannerOptions.DefaultDataFolder);
    File.WriteAllText(Path.Combine(PlannerOptions.DefaultDataFolder, "startup-error.txt"), $"{DateTimeOffset.Now}\n{e}");
    return 1;
}

internal static partial class Native
{
    public const uint ParentProcess = 0xFFFFFFFF;

    [LibraryImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool AttachConsole(uint processId);
}
