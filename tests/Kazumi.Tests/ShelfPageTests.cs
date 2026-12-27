using Kazumi.Core;

namespace Kazumi.Tests;

public static class ShelfPageTests
{
    public static void Run()
    {
        static void Check(bool condition, string reason)
        {
            if (!condition) throw new InvalidOperationException("Shelf paging: " + reason);
        }

        static ShelfPage At(double offset, double viewport = 912) => ShelfPage.Measure(3387, viewport, offset, 157, 13);
        Check(At(0) == new ShelfPage(null, 850), "first page");
        Check(At(850) == new ShelfPage(0, 1700), "middle page");
        Check(At(1700) == new ShelfPage(850, 2475), "align short final page to the trailing edge");
        Check(At(2475) == new ShelfPage(1700, null), "return to a full card boundary");
        Check(At(0, 837).Next == 850 && At(0, 836).Next == 680, "five cards use only four gaps");
        double card = 236 / 1.5, gapAtScale = 20 / 1.5;
        double measured = card + 19 * (card + gapAtScale);
        double exact = 5 * card + 4 * gapAtScale;
        Check(ShelfPage.Measure(measured, exact, 0, card, gapAtScale).Next == 5 * (card + gapAtScale),
            "measured WPF width and gaps at 150% scaling");
        Check(At(913) == new ShelfPage(850, 1700), "manual scroll to partial card");
        Check(At(849.5) == At(850) && At(850.5) == At(850), "fractional layout rounding");
        Check(At(-10) == At(0) && At(2490) == At(2475), "clamp overscroll");
        Check(At(0, 3386.5) == default && At(0, 0) == default && At(double.NaN) == default
            && ShelfPage.Measure(double.PositiveInfinity, 700, 0, 157, 13) == default
            && ShelfPage.Measure(900, 100, 0, 157, -1) == default, "fitting or invalid geometry");

        foreach (var (width, gap) in new[] { (157, 13), (127, 13), (248, 13), (276, 14), (222, 14), (206, 12) })
        foreach (int count in new[] { 1, 2, 7, 20, 31 })
        foreach (int viewport in new[] { 434, 508, 634, 704, 820, 912, 1258, 1544 })
        {
            double content = count * (width + gap) - gap;
            ShelfPage Page(double position) => ShelfPage.Measure(content, viewport, position, width, gap);
            double current = 0;
            var seen = new Stack<double>();
            while (Page(current).Next is double next)
            {
                Check(next > current && next <= content - viewport && seen.Count < count, "forward progress");
                Check(next - current <= viewport + gap, "no omitted visible cards");
                Check(next == content - viewport || next % (width + gap) == 0, "whole cards");
                seen.Push(current);
                current = next;
            }
            Check(Math.Abs(current - Math.Max(0, content - viewport)) <= 1, "trailing edge within layout tolerance");
            while (seen.TryPop(out double previous))
            {
                Check(Page(current).Previous == previous, "retraces the same pages in reverse");
                current = previous;
            }
            Check(Page(current).Previous == null, "hide previous on first page");
        }
    }
}
