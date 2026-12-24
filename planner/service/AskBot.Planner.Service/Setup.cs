using System.Diagnostics;
using System.Reflection;
using System.Windows.Forms;
using Microsoft.Win32;

namespace AskBot.Planner.Service;

/// <summary>
/// Installing and removing the downloaded program: for the current user, no admin rights. It copies itself to the app
/// folder, starts at login and is listed in Windows' Apps. Quiet asks nothing.
/// </summary>
public static class Setup
{
    private const string Title = "AskBot Planner";
    private const string AppsKey = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\AskBotPlanner";

    public static string InstalledExe { get; } = Path.Combine(PlannerOptions.DefaultDataFolder, "app", "AskBotPlanner.exe");

    public static bool IsInstalledCopy =>
        string.Equals(Environment.ProcessPath, InstalledExe, StringComparison.OrdinalIgnoreCase);

    public static int Install(string? wowFolder, bool quiet)
    {
        var configured = Installer.ConfiguredWowFolder(Installer.ConfigPath);
        var wow = wowFolder is not null ? WowFolder.Near(Path.GetFullPath(wowFolder))
            : configured is not null && WowFolder.IsOne(configured) ? configured
            : WowFolder.Find();
        if (!quiet)
        {
            wow ??= AskForFolder();
            if (wow is null) return 1;
            var answer = Show($"Install AskBot Planner?\n\nIt starts with Windows, shows an icon by the clock and opens its pages in your browser. "
                + $"It answers only this PC.\n\nWoW Forever: {wow}", MessageBoxButtons.OKCancel, MessageBoxIcon.Question);
            if (answer != DialogResult.OK) return 1;
        }
        else if (wow is null)
        {
            Console.Error.WriteLine("The game's _forever_ folder wasn't found: give it after setup.");
            return 1;
        }

        try
        {
            if (Installer.Stop() != 0) return Fail("The planner that is running didn't stop. Stop it from its icon by the clock and try again.", quiet);
            Directory.CreateDirectory(Path.GetDirectoryName(InstalledExe)!);
            CopyOver(Environment.ProcessPath!, InstalledExe);
            Installer.WriteConfig(Installer.ConfigPath, null, wow);
            Installer.StartAtLogin(InstalledExe);
            ListInApps();
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            return Fail($"Couldn't install: {e.Message}", quiet);
        }

        using var started = Process.Start(new ProcessStartInfo(InstalledExe) { UseShellExecute = true });
        Console.WriteLine($"Installed for {wow}, and starting now.");
        if (!quiet) Show("Installed. Right-click the AskBot icon by the clock for the pages.\n\nThe first data takes a few seconds.", MessageBoxButtons.OK, MessageBoxIcon.Information);
        return 0;
    }

    public static int Uninstall(bool quiet)
    {
        var deleteData = false;
        if (!quiet)
        {
            var answer = Show("Remove AskBot Planner?\n\nYes: remove it, and its data and settings too.\nNo: remove it and keep them.\n\n"
                + "The game and AskBot's own records aren't touched.", MessageBoxButtons.YesNoCancel, MessageBoxIcon.Question);
            if (answer is not (DialogResult.Yes or DialogResult.No)) return 1;
            deleteData = answer == DialogResult.Yes;
        }

        if (Installer.Uninstall() != 0) return Fail("The planner didn't stop. Stop it from its icon by the clock and try again.", quiet);
        Registry.CurrentUser.DeleteSubKeyTree(AppsKey, throwOnMissingSubKey: false);
        try
        {
            DeleteFiles(PlannerOptions.DefaultDataFolder, deleteData);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            return Fail($"Removed, but some files are still in {PlannerOptions.DefaultDataFolder}: {e.Message}", quiet);
        }

        if (!quiet) Show("AskBot Planner is removed.", MessageBoxButtons.OK, MessageBoxIcon.Information);
        if (IsInstalledCopy) DeleteSelfLater();
        return 0;
    }

    /// <summary>Only what the planner itself makes, by name: never the whole folder.</summary>
    public static void DeleteFiles(string folder, bool dataToo)
    {
        DeleteFolder(BundledFiles.Folder(folder));
        if (!dataToo) return;
        DeleteFolder(Path.Combine(folder, "data"));
        DeleteFolder(Path.Combine(folder, "logs"));
        foreach (var name in (string[])["world.json", "world.json.key", "world.json.new", "config.json", "startup-error.txt"])
        {
            File.Delete(Path.Combine(folder, name));
        }
    }

    /// <summary>The old program lets go of its file a moment after it has stopped.</summary>
    public static void CopyOver(string from, string to)
    {
        for (var tries = 0; ; tries++)
        {
            try
            {
                File.Copy(from, to, overwrite: true);
                return;
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException && tries < 40)
            {
                Thread.Sleep(250);
            }
        }
    }

    private static void DeleteFolder(string folder)
    {
        if (Directory.Exists(folder)) Directory.Delete(folder, recursive: true);
    }

    /// <summary>A running program can't delete itself, so Windows' command line does it a moment later.</summary>
    private static void DeleteSelfLater()
    {
        var app = Path.GetDirectoryName(InstalledExe)!;
        var info = new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, "cmd.exe"))
        {
            // Through variables, so nothing in a folder's name can be read as a command. rmdir: only if they are empty.
            Arguments = "/v:on /d /c \"ping -n 3 127.0.0.1 >nul & del \"!ASKBOT_EXE!\" & rmdir \"!ASKBOT_APP!\" & rmdir \"!ASKBOT_DATA!\"\"",
            CreateNoWindow = true,
            UseShellExecute = false,
            WorkingDirectory = Environment.SystemDirectory,
        };
        info.Environment["ASKBOT_EXE"] = InstalledExe;
        info.Environment["ASKBOT_APP"] = app;
        info.Environment["ASKBOT_DATA"] = PlannerOptions.DefaultDataFolder;
        using var started = Process.Start(info);
    }

    private static void ListInApps()
    {
        using var key = Registry.CurrentUser.CreateSubKey(AppsKey);
        key.SetValue("DisplayName", Title);
        key.SetValue("DisplayVersion", typeof(Setup).Assembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion ?? "?");
        key.SetValue("Publisher", "AskBot");
        key.SetValue("DisplayIcon", InstalledExe);
        key.SetValue("UninstallString", $"\"{InstalledExe}\" uninstall");
        key.SetValue("QuietUninstallString", $"\"{InstalledExe}\" uninstall --quiet");
        key.SetValue("URLInfoAbout", TrayIcon.DownloadPage);
        key.SetValue("EstimatedSize", (int)(new FileInfo(InstalledExe).Length / 1024), RegistryValueKind.DWord);
        key.SetValue("NoModify", 1, RegistryValueKind.DWord);
        key.SetValue("NoRepair", 1, RegistryValueKind.DWord);
    }

    private static string? AskForFolder()
    {
        while (true)
        {
            string? picked = null;
            OnUiThread(() =>
            {
                using var dialog = new FolderBrowserDialog
                {
                    Description = "Choose WoW's _forever_ folder", UseDescriptionForTitle = true, ShowNewFolderButton = false,
                };
                if (dialog.ShowDialog() == DialogResult.OK) picked = dialog.SelectedPath;
            });
            if (picked is null) return null;
            if (WowFolder.Near(picked) is { } found) return found;
            if (Show("That isn't WoW Forever's folder. It is called _forever_ and has the folders Interface and WTF in it.",
                MessageBoxButtons.RetryCancel, MessageBoxIcon.Warning) != DialogResult.Retry) return null;
        }
    }

    private static int Fail(string message, bool quiet)
    {
        Console.Error.WriteLine(message);
        if (!quiet) Show(message, MessageBoxButtons.OK, MessageBoxIcon.Error);
        return 1;
    }

    private static DialogResult Show(string text, MessageBoxButtons buttons, MessageBoxIcon icon)
    {
        var result = DialogResult.None;
        OnUiThread(() => result = MessageBox.Show(text, Title, buttons, icon, MessageBoxDefaultButton.Button1, MessageBoxOptions.DefaultDesktopOnly));
        return result;
    }

    /// <summary>Windows' dialogs need a thread of this kind.</summary>
    private static void OnUiThread(Action action)
    {
        var thread = new Thread(() => action());
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        thread.Join();
    }
}
