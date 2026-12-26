using System.Diagnostics;
using System.Drawing;
using System.Windows.Forms;
using Microsoft.Extensions.Options;

namespace AskBot.Planner.Service;

/// <summary>
/// The icon by the clock: how old the data is, a menu, and a note when something fails. On its own thread, since Windows
/// sends it messages; the service works the same without it.
/// </summary>
public sealed class TrayIcon : IDisposable
{
    public const string DownloadPage = "https://github.com/pannellmatt/AskBot/releases";

    private readonly WebApplication _app;
    private readonly BuildService _builds;
    private readonly WorldService _worlds;
    private readonly PlannerOptions _options;
    private readonly ILogger<TrayIcon> _log;
    private readonly Thread _thread;
    private readonly ManualResetEventSlim _ready = new();
    private SynchronizationContext? _ui;
    private string? _shownProblem;

    private TrayIcon(WebApplication app)
    {
        _app = app;
        _builds = app.Services.GetRequiredService<BuildService>();
        _worlds = app.Services.GetRequiredService<WorldService>();
        _options = app.Services.GetRequiredService<IOptions<PlannerOptions>>().Value;
        _log = app.Services.GetRequiredService<ILogger<TrayIcon>>();
        _thread = new Thread(Run) { IsBackground = true, Name = "Tray icon" };
        _thread.SetApartmentState(ApartmentState.STA);
    }

    public static TrayIcon Show(WebApplication app)
    {
        var tray = new TrayIcon(app);
        tray._thread.Start();
        return tray;
    }

    private void Run()
    {
        try
        {
            // An error in a menu or timer ends this thread and is logged below, not shown in a box.
            Application.SetUnhandledExceptionMode(UnhandledExceptionMode.ThrowException, threadScope: true);
            using var normal = LoadIcon();
            using var alert = WithDot(normal);
            using var menu = new ContextMenuStrip();
            var status = menu.Items.Add("Starting…");
            status.Enabled = false;
            menu.Items.Add(new ToolStripSeparator());
            var first = menu.Items.Add("Farm Planner", null, (_, _) => OpenPage("farm.html"));
            first.Font = new Font(first.Font, FontStyle.Bold); // What a double click opens.
            menu.Items.Add("Recommended Grind", null, (_, _) => OpenPage("grind.html"));
            menu.Items.Add("My Farms", null, (_, _) => OpenPage("myfarms.html"));
            menu.Items.Add("Upgrade Finder", null, (_, _) => OpenPage("upgrades.html"));
            menu.Items.Add("Profession Planner", null, (_, _) => OpenPage("index.html"));
            menu.Items.Add("My Sales", null, (_, _) => OpenPage("sales.html"));
            menu.Items.Add(new ToolStripSeparator());
            var rebuild = menu.Items.Add("Rebuild now", null, (_, _) => Rebuild());
            menu.Items.Add("Open logs", null, (_, _) => Open(Path.Combine(_options.DataFolder, "logs")));
            menu.Items.Add("Look for a new version", null, (_, _) => Open(DownloadPage));
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add("Stop until next login", null, (_, _) => _app.Lifetime.StopApplication());

            using var icon = new NotifyIcon { Icon = normal, Text = "AskBot Planner", ContextMenuStrip = menu, Visible = true };
            icon.DoubleClick += (_, _) => OpenPage("farm.html");
            icon.BalloonTipClicked += (_, _) => OpenPage("index.html"); // It shows the whole error.

            using var timer = new System.Windows.Forms.Timer { Interval = 2000 };
            timer.Tick += (_, _) => Refresh();
            timer.Start();
            _ui = SynchronizationContext.Current;
            _ready.Set();
            Application.Run();
            icon.Visible = false; // Otherwise it stays until the mouse passes over it.

            void Refresh()
            {
                // The world data's error is "not read yet" until the first try, which comes after the first build.
                var worldError = _worlds.Tried ? _worlds.Error : null;
                var now = TrayStatus.Of(_builds.Building, _builds.Last, _builds.LastGood?.SavedAt, worldError, TimeZoneInfo.Local);
                if (icon.Text != now.Tooltip) icon.Text = now.Tooltip;
                status.Text = (now.Problem is null ? now.Text : "Something failed: see the Profession Planner").Replace("&", "&&");
                rebuild.Enabled = !_builds.Building;
                icon.Icon = now.Problem is null ? normal : alert;
                // Once per problem, not at every retry.
                if (now.Problem is { } problem && problem != _shownProblem) icon.ShowBalloonTip(10_000, "AskBot Planner", problem, ToolTipIcon.Warning);
                _shownProblem = now.Problem;
            }
        }
        catch (Exception e)
        {
            _log.LogError(e, "The tray icon failed; the service carries on without it");
        }
        finally
        {
            _ready.Set();
        }
    }

    private async void Rebuild()
    {
        try
        {
            await _builds.TryBuildAsync(_app.Lifetime.ApplicationStopping);
        }
        catch (OperationCanceledException)
        {
            // Stopping.
        }
    }

    private void OpenPage(string page) => Open($"http://127.0.0.1:{_options.Port}/{page}");

    private void Open(string target)
    {
        try
        {
            using var started = Process.Start(new ProcessStartInfo(target) { UseShellExecute = true });
        }
        catch (Exception e) when (e is System.ComponentModel.Win32Exception or FileNotFoundException)
        {
            _log.LogWarning(e, "Couldn't open {Target}", target);
        }
    }

    private static Icon LoadIcon()
    {
        using var stream = typeof(TrayIcon).Assembly.GetManifestResourceStream("planner.ico")!;
        return new Icon(stream, SystemInformation.SmallIconSize);
    }

    /// <summary>The same icon with a red dot in the corner.</summary>
    private static Icon WithDot(Icon icon)
    {
        using var image = icon.ToBitmap();
        using (var g = Graphics.FromImage(image))
        {
            var size = image.Width / 2f;
            g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
            g.FillEllipse(Brushes.Red, image.Width - size - 1, image.Height - size - 1, size, size);
        }

        return Icon.FromHandle(image.GetHicon()); // One, for as long as the program runs.
    }

    /// <summary>Takes the icon away.</summary>
    public void Dispose()
    {
        _ready.Wait();
        _ui?.Post(_ => Application.ExitThread(), null);
        _thread.Join(TimeSpan.FromSeconds(3));
        _ready.Dispose();
    }
}
