using Kazumi;
using Kazumi.Core;
using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;

internal static class HomeWheelSmoke
{
    internal static Library Sample(int count = 16)
    {
        var library = new Library { Online = false, RotateFeatured = false, Theme = "Light" };
        for (int i=0; i<count; i++)
        {
            var entry = new Entry(new Show(-100-i,"滚轮测试 " + i))
            {
                Status = WatchStatus.Watching, Favorite = true, LastNumber = 1, Watched = DateTimeOffset.Now.AddDays(-i),
                Items = [new Episode(1,"分集", $"samples/wheel-{i}.mp4")]
            };
            library.Entries.Add(entry);
        }
        return library;
    }

    private static IEnumerable<T> All<T>(DependencyObject element)
    {
        if (element is T item) yield return item;
        for (int i=0; i<VisualTreeHelper.GetChildrenCount(element); i++)
            foreach (var child in All<T>(VisualTreeHelper.GetChild(element,i))) yield return child;
    }

    private static UIElement Target(MainWindow window,Point point) =>
        window.InputHitTest(point) as UIElement ?? throw new Exception("No hit at " + point);

    private static bool Wheel(MainWindow window,Point where,int delta)
    {
        var element = Target(window,where);
        var wheel = new MouseWheelEventArgs(Mouse.PrimaryDevice, Environment.TickCount,delta)
            { RoutedEvent = Mouse.PreviewMouseWheelEvent, Source = element };
        element.RaiseEvent(wheel);
        if (!wheel.Handled)
        {
            wheel.RoutedEvent = Mouse.MouseWheelEvent;
            element.RaiseEvent(wheel);
        }
        window.UpdateLayout();
        return wheel.Handled;
    }

    internal static async Task Run(MainWindow window)
    {
        int misses = 0, cases = 0;
        foreach (var (width,height) in new[] { (1180,780), (810,540) })
        {
            window.Width = width;
            window.Height = height;
            await Task.Delay(450);
            window.UpdateLayout();
            var page = window.Scroll;
            var shelves = All<ScrollViewer>(window.Page).Where(x => x.PanningMode == PanningMode.HorizontalOnly).ToArray();
            if (shelves.Length < 3 || page.ScrollableHeight < 200) throw new Exception("Home wheel fixture incomplete.");
            void At(double offset)
            {
                page.ScrollToVerticalOffset(offset);
                window.UpdateLayout();
            }
            void Check(Point hit,string scenario,int delta)
            {
                var target = Target(window,hit);
                var before = page.VerticalOffset;
                bool handled = Wheel(window,hit,delta);
                var after = page.VerticalOffset;
                cases++;
                if ((after - before) * delta >= 0)
                {
                    misses++;
                    if (misses < 9)
                        Console.WriteLine($"{scenario} {target.GetType().Name} handled={handled}, vertical {before:F1} -> {after:F1}, delta {delta}");
                }
            }
            At(0);
            Check(page.TranslatePoint(new Point(84,115),window),"hero",-120);
            var shelf = shelves.First(x => x.ScrollableWidth>0);
            At(shelf.TranslatePoint(new Point(0,0),window.Page).Y - 80);
            double reference = page.VerticalOffset;
            var point = shelf.TranslatePoint(new Point(90,72),window);
            var card = Target(window,point);
            if (!shelf.IsAncestorOf(card)) throw new Exception("Test point missed the first card.");
            if (!MainWindow.ScrollHorizontal(card,120)) throw new Exception("Horizontal scroll not routed to shelf");
            window.UpdateLayout();
            double side = shelf.HorizontalOffset;
            if (side <= 0 || Math.Abs(page.VerticalOffset-reference) > 1)
                throw new Exception("Horizontal wheel changed vertical position");
            Check(point,"poster down",-120);
            At(reference);
            Check(point,"poster up",120);
            At(reference);
            Check(shelf.TranslatePoint(new Point(90,-12),window),"heading margin",-120);
            At(reference);
            Check(page.TranslatePoint(new Point(6,130),window),"gutter",-120);
            if (Math.Abs(side - shelf.HorizontalOffset) > .1) throw new Exception("Vertical wheel moved shelf");
            if (misses > 0) continue;
            At(0);
            var watch = Stopwatch.StartNew();
            int moves = 0;
            foreach (int delta in new[]{-120,120})
            {
                for (int i=0;i<150;i++)
                {
                    if (delta<0 ? page.ScrollableHeight-page.VerticalOffset < .5 : page.VerticalOffset<.5) break;
                    Check(page.TranslatePoint(new Point(112,182),window),"through home",delta);
                    if (misses > 0) break;
                    moves++;
                }
                if (delta<0 ? page.ScrollableHeight-page.VerticalOffset > .5 : page.VerticalOffset>.5)
                    throw new Exception("Failed to scroll through all shelves.");
            }
            if (Math.Abs(side-shelf.HorizontalOffset) > .1 || !shelf.IsLoaded)
                throw new Exception("Shelf was rebuilt or lost its position during vertical scroll");
            Console.WriteLine($"{width}x{height}: {shelves.Length} shelves, {moves} wheel movements to bottom and back in {watch.ElapsedMilliseconds} ms.");
        }
        if (misses > 0) throw new Exception($"Home wheel stuck at {misses} of {cases} locations.");
        Console.WriteLine($"Home vertical and horizontal wheel routing passed {cases} movements.");
    }
}
