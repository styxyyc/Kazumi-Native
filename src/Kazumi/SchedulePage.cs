using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private DateOnly? selectedQuarter;
    private bool trackingOnly, requestedWeek;

    private static string QuarterName(DateOnly start) =>
        $"{start.Year} 年 {"冬春夏秋"[(start.Month - 1) / 3]}季";

    private void CalendarPage()
    {
        Header("放送时间表");
        var controls = new DockPanel().Gap(Inset, 14, Inset, 7);
        var choice = SearchChip(selectedQuarter is { } date ? QuarterName(date) : "本周放送",
            selectedQuarter.HasValue, ChooseQuarter);
        choice.IsEnabled = library.Online;
        controls.Children.Add(choice);
        controls.Children.Add(Tab("只看追番", trackingOnly, () => { trackingOnly = !trackingOnly; Render(); })
            .Gap(b: 6));
        var refresh = Tool("repeat", "刷新时间表", () =>
        {
            using var force = catalog.RefreshScope();
            if (selectedQuarter == null) FetchHome("calendar");
            Refresh();
        }, 33, 17, Amber);
        refresh.IsEnabled = library.Online;
        refresh.HorizontalAlignment = HorizontalAlignment.Right;
        controls.Children.Add(refresh.Gap(b: 6));
        Page.Children.Add(controls);
        if (!library.Online) { CatalogHint(); return; }

        if (selectedQuarter is { } start)
        {
            var panel = new StackPanel();
            Page.Children.Add(panel);
            LoadQuarter(panel, start);
            return;
        }

        var weekdays = new UniformGrid { Columns = 7 }.Gap(Inset, 0, Inset - 7, 0);
        for (int i = 1; i <= 7; i++)
        {
            int index = i;
            bool selected = index == day;
            var content = new StackPanel();
            var title = Text(index == Today ? "今天" : "周" + "一二三四五六日"[index - 1], 14, selected ? OnAccent : Pale, true);
            title.HorizontalAlignment = HorizontalAlignment.Center;
            content.Children.Add(title);
            var label = Text(DateTime.Today.AddDays(index - Today).ToString("MM.dd"), 12, selected ? OnAccent : Muted);
            label.HorizontalAlignment = HorizontalAlignment.Center;
            content.Children.Add(label.Gap(t: 4));
            var tab = ButtonOf(content, title.Text, () => { day = index; Render(); }, selected ? Amber : Fill);
            tab.Height = 60;
            weekdays.Children.Add(tab.Gap(r: 7));
        }
        Page.Children.Add(weekdays);
        if (calendar.TryGetValue(day, out var list))
        {
            if (catalog.IsStale("calendar"))
                Page.Children.Add(Text("网络不可用，正在显示本机缓存", 13, Muted).Gap(Inset, 14));
            ScheduleWall(Page, list, day);
        }
        else if (calendar.Count > 0) Empty(Page, "date", "暂无放送安排");
        else
        {
            if (!busy && !requestedWeek && !homeIssues.ContainsKey("calendar"))
            {
                requestedWeek = true;
                Dispatcher.InvokeAsync(() =>
                {
                    if (library.Online && !busy && place == Place.Calendar && details == null &&
                        selectedQuarter == null && calendar.Count == 0) FetchHome("calendar");
                });
                Page.Children.Add(Text("正在加载放送安排…", 14, Muted).Gap(Inset, 15));
            }
            else CatalogHint();
        }
    }

    private void ChooseQuarter()
    {
        ShowSheet("选择季度");
        var today = DateTime.Today;
        var current = new DateOnly(today.Year, (today.Month - 1) / 3 * 3 + 1, 1);
        Dialog.Children.Add(Tab("本周放送", selectedQuarter == null, () => Select(null)).Gap(b: 12));
        var options = new UniformGrid { Columns = 3 };
        for (int i = 1; i >= -10; i--)
        {
            var start = current.AddMonths(i * 3);
            options.Children.Add(Tab(QuarterName(start), start == selectedQuarter, () => Select(start)).Gap(r: 6, b: 6));
        }
        Dialog.Children.Add(options);

        void Select(DateOnly? value)
        {
            Dismiss();
            selectedQuarter = value;
            Render();
        }
    }

    private async void LoadQuarter(Panel target, DateOnly start)
    {
        var ct = BeginBrowseRequest();
        target.Children.Add(Text("正在加载季度资料…", 14, Muted).Gap(Inset, 12));
        try
        {
            var page = await catalog.SeasonAsync(start.Year, (start.Month - 1) / 3 + 1, ct);
            if (ct.IsCancellationRequested || selectedQuarter != start) return;
            target.Children.Clear();
            if (page.Limited || catalog.IsStale(page.CacheKey))
                target.Children.Add(Text(page.Limited ? "季度资料暂不完整，已按月份或本周放送补充。" :
                    "网络不可用，正在显示本机缓存", 13, Muted).Gap(Inset, 10));
            ScheduleWall(target, page.Items, null);
        }
        catch (OperationCanceledException) { }
        catch (HttpRequestException)
        {
            if (ct.IsCancellationRequested) return;
            target.Children.Clear();
            Empty(target, "date", "暂时无法获取这个季度的作品", "重新加载", () =>
            {
                using var force = catalog.RefreshScope();
                Refresh();
            });
        }
    }

    private void ScheduleWall(Panel target, IEnumerable<Show> shows, int? weekday)
    {
        var items = shows.Select(library.Resolve).Where(entry => !trackingOnly || entry.Following).ToList();
        if (items.Count == 0)
        {
            if (trackingOnly) Empty(target, "bookmark", "没有符合条件的追番", "显示全部", () =>
            { trackingOnly = false; Render(); });
            else Empty(target, "date", "暂无放送安排");
            return;
        }
        int columns = Columns();
        double width = Math.Floor((Interior - 16 * (columns - 1)) / columns);
        var wall = new UniformGrid { Columns = columns }.Gap(Inset, 20, Inset - 16);
        foreach (var entry in items)
        {
            var show = entry.Show;
            bool active = library.Reminders.Any(r => r.Subject == show.Id);
            var cell = new Grid { Width = width, VerticalAlignment = VerticalAlignment.Top };
            var card = Card(entry, width);
            card.VerticalAlignment = VerticalAlignment.Top;
            cell.Children.Add(card);
            var reminder = Tool("bell", "放送提醒 " + show.Title, () => ReminderEditor(show, weekday),
                30, 16, active ? OnAccent : "#FFFFFF");
            reminder.Background = Ink(active ? Amber : "#AE101014");
            reminder.SetResourceReference(StyleProperty, "Rounded");
            reminder.VerticalAlignment = VerticalAlignment.Top;
            reminder.HorizontalAlignment = HorizontalAlignment.Right;
            cell.Children.Add(reminder.Gap(t: Math.Round(width * 1.43) - 38, r: 8));
            if (!active) HoverOnly(cell, reminder);
            wall.Children.Add(cell.Gap(r: 16, b: 24));
        }
        target.Children.Add(wall);
    }
}
