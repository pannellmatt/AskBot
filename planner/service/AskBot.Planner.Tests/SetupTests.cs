using AskBot.Planner.Service;

namespace AskBot.Planner.Tests;

public sealed class SetupTests : IDisposable
{
    private readonly string _root = Directory.CreateTempSubdirectory("askbot-setup-").FullName;

    public void Dispose() => Directory.Delete(_root, recursive: true);

    private string At(params string[] parts) => Path.Combine([_root, .. parts]);

    [Fact]
    public void Finds_the_game_from_whatever_was_picked()
    {
        var forever = At("World of Warcraft", "_forever_");
        Directory.CreateDirectory(Path.Combine(forever, "Interface", "AddOns"));
        Assert.Null(WowFolder.Near(forever)); // never started: no saved files to read
        Directory.CreateDirectory(Path.Combine(forever, "WTF"));
        Directory.CreateDirectory(At("World of Warcraft", "_retail_", "Interface", "AddOns"));
        Directory.CreateDirectory(At("World of Warcraft", "_retail_", "WTF"));

        string[] picks = [forever, forever + "\\", At("World of Warcraft"), At("World of Warcraft", "_retail_") + "\\", _root];
        Assert.All(picks, p => Assert.Equal(forever, WowFolder.Near(p)));
        Assert.Null(WowFolder.Near(At("World of Warcraft", "_forever_", "Interface")));
    }

    [Fact]
    public void Installing_the_download_keeps_settings_but_drops_the_source_folder()
    {
        var config = At("config.json");
        Assert.Null(Installer.ConfiguredWowFolder(config));
        File.WriteAllText(config, """{"Planner":{"PlannerFolder":"C:\\src","Account":"ME"}}""");
        Installer.WriteConfig(config, null, _root);
        var text = File.ReadAllText(config);
        Assert.Contains("ME", text);
        Assert.DoesNotContain("PlannerFolder", text);
        Assert.Equal(_root, Installer.ConfiguredWowFolder(config));
        File.WriteAllText(config, "{broken");
        Assert.Null(Installer.ConfiguredWowFolder(config));
    }

    [Fact]
    public async Task Waits_for_the_old_program_to_let_go_of_its_file()
    {
        await File.WriteAllTextAsync(At("new.exe"), "new");
        await File.WriteAllTextAsync(At("old.exe"), "old");
        var held = new FileStream(At("old.exe"), FileMode.Open, FileAccess.Read, FileShare.None);
        var copy = Task.Run(() => Setup.CopyOver(At("new.exe"), At("old.exe")));
        await Task.Delay(400);
        Assert.False(copy.IsCompleted);
        await held.DisposeAsync();
        await copy;
        Assert.Equal("new", await File.ReadAllTextAsync(At("old.exe")));
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void Removing_deletes_only_the_planners_own_files(bool dataToo)
    {
        foreach (var folder in (string[])["program", "data", "logs", "mine"]) Directory.CreateDirectory(At(folder));
        foreach (var file in (string[])["program/build.lua", "data/data.js", "logs/a.log", "mine/x", "config.json", "world.json", "notes.txt"])
        {
            File.WriteAllText(At(file), "x");
        }

        Setup.DeleteFiles(_root, dataToo);
        var left = Directory.GetFiles(_root, "*", SearchOption.AllDirectories).Select(f => Path.GetRelativePath(_root, f).Replace('\\', '/')).Order(StringComparer.Ordinal);
        Assert.Equal(dataToo ? ["mine/x", "notes.txt"] : ["config.json", "data/data.js", "logs/a.log", "mine/x", "notes.txt", "world.json"], left);
    }
}
