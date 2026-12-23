using AskBot.Planner.Service;

namespace AskBot.Planner.Tests;

public class TrayTests
{
    private static readonly BuildResult Good = new(true, null, 2000, 1, 1000);

    private static TrayStatus Of(bool building = false, BuildResult? last = null, long? savedAt = null, string? world = null, string? addon = null) =>
        TrayStatus.Of(building, last, savedAt, world, addon, TimeZoneInfo.Utc);

    [Fact]
    public void Says_how_old_the_data_is()
    {
        Assert.Equal("No data yet", Of().Text);
        Assert.Equal("Rebuilding the data…", Of(building: true, Good, 1000).Text);
        var status = Of(false, Good, 1798048435);
        Assert.EndsWith("17:53", status.Text);
        Assert.Null(status.Problem);
    }

    [Fact]
    public void Shows_the_worst_problem_first()
    {
        Assert.Equal("Rebuild failed: broken", Of(false, Good with { Ok = false, Error = "broken" }, 1000, "no mobs", "disk full").Problem);
        Assert.Equal("No farm data: no mobs", Of(false, Good, 1000, "no mobs", "disk full").Problem);
        Assert.Equal("Couldn't write AskBot_Data: disk full", Of(false, Good, 1000, null, "disk full").Problem);
    }

    [Fact]
    public void A_long_error_still_fits_the_tooltip() =>
        Assert.Equal(127, Of(false, Good with { Ok = false, Error = new string('x', 500) }).Tooltip.Length);
}
