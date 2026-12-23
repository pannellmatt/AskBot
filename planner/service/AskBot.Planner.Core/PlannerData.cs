using System.Text;
using System.Text.RegularExpressions;

namespace AskBot.Planner.Core;

/// <summary>One matching pair of generated files, as served to the pages.</summary>
public sealed partial record PlannerData(byte[] DataJs, byte[] SalesJs, long BuiltAt)
{
    /// <summary>Checks that both files are whole and are what build.lua writes.</summary>
    public static bool TryCreate(byte[] dataJs, byte[] salesJs, out PlannerData? data, out string? error)
    {
        data = null;
        var built = DataStart().Match(Head(dataJs));
        if (!built.Success || !EndsWith(dataJs, "}};"))
        {
            error = "data.js is incomplete";
            return false;
        }

        if (!SalesStart().IsMatch(Head(salesJs)) || !EndsWith(salesJs, "]};"))
        {
            error = "sales.js is incomplete";
            return false;
        }

        error = null;
        data = new PlannerData(dataJs, salesJs, long.Parse(built.Groups[1].ValueSpan, provider: null));
        return true;
    }

    private static string Head(byte[] file) => Encoding.UTF8.GetString(file, 0, Math.Min(file.Length, 1024));

    private static bool EndsWith(byte[] file, string end) =>
        file.AsSpan().TrimEnd("\r\n "u8).EndsWith(Encoding.UTF8.GetBytes(end));

    [GeneratedRegex(@"^window\.PLANNER_DATA=\{built:(\d{1,12}),", RegexOptions.Multiline)]
    private static partial Regex DataStart();

    [GeneratedRegex(@"^window\.SALES_DATA=\{built:\d{1,12},", RegexOptions.Multiline)]
    private static partial Regex SalesStart();
}
