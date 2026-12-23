using System.Text;
using AskBot.Planner.Core;

namespace AskBot.Planner.Tests;

public class ChangeTrackerTests
{
    private static readonly DateTimeOffset Start = DateTimeOffset.UnixEpoch;
    private readonly ChangeTracker _tracker = new(TimeSpan.FromSeconds(5));

    private ChangeAction At(double seconds, string files) => _tracker.Observe(files, Start.AddSeconds(seconds));

    [Fact]
    public void Several_files_written_together_make_one_build()
    {
        Assert.Equal(ChangeAction.Wait, At(0, "a1 b0"));
        Assert.Equal(ChangeAction.Wait, At(4, "a1 b1"));
        Assert.Equal(ChangeAction.Wait, At(8, "a1 b1"));
        Assert.Equal(ChangeAction.Build, At(9, "a1 b1"));
        _tracker.Attempted("a1 b1");
        Assert.Equal(ChangeAction.None, At(10, "a1 b1"));
    }

    [Fact]
    public void Files_changed_during_a_build_are_built_again()
    {
        At(0, "1");
        _tracker.Attempted("1");
        Assert.Equal(ChangeAction.Wait, At(6, "2"));
        Assert.Equal(ChangeAction.Build, At(11, "2"));
    }

    [Fact]
    public void A_failed_build_is_retried_only_when_forgotten()
    {
        _tracker.Attempted("1");
        Assert.Equal(ChangeAction.None, At(300, "1"));
        _tracker.Forget();
        Assert.Equal(ChangeAction.Wait, At(300, "1"));
        Assert.Equal(ChangeAction.Build, At(305, "1"));
    }
}

public class PlannerDataTests
{
    private const string Data = "// x\nwindow.PLANNER_DATA={built:123,names:{}};\n";
    private const string Sales = "// x\nwindow.SALES_DATA={built:123,rows:[],\nlisted:[]};\n";

    [Theory]
    [InlineData(Data, Sales, true)]
    [InlineData("// x\nwindow.PLANNER_DATA={built:123,na", Sales, false)]
    [InlineData(Data, "// x\nwindow.SALES_DATA={built:123,rows:[", false)]
    [InlineData("", "", false)]
    public void Only_whole_files_are_accepted(string data, string sales, bool ok)
    {
        Assert.Equal(ok, PlannerData.TryCreate(Encoding.UTF8.GetBytes(data), Encoding.UTF8.GetBytes(sales), out var result, out var error));
        Assert.Equal(ok, error is null);
        Assert.Equal(ok ? 123 : null, result?.BuiltAt);
    }
}
