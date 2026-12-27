using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private string onlineQuery = "", submitted = "", localQuery = "";
    private bool localSearch;
    private CancellationTokenSource searchWork = new();
    private List<Show> results = [];
    private string resultKey = "";

    private void Header(string title, string note = "")
    {
        Page.Children.Add(new Border { Height = 52 });
        if (note.Length > 0) Page.Children.Add(Para(note).Gap(Inset,0,Inset,8));
    }

    private void Wall(Panel panel, IEnumerable<Entry> list, bool wide = false)
    {
        int count = wide ? Math.Clamp((int)(Interior/235), 2, 6) : Columns();
        double width = Math.Floor((Interior - 16*(count-1))/count);
        var wall = new UniformGrid { Columns = count }.Gap(Inset,20,Inset-16);
        foreach (var entry in list) wall.Children.Add(Card(entry,width,wide).Gap(r:16,b:24));
        panel.Children.Add(wall);
    }

    private static void Empty(Panel parent, string image, string msg, string label = "", Action? action = null)
    {
        var stack = new StackPanel { HorizontalAlignment = HorizontalAlignment.Center }.Gap(0,75);
        stack.Children.Add(IconOf(image, 36, Quiet));
        stack.Children.Add(Text(msg,16,Muted).Gap(0,16,0,21));
        if (action != null)
        {
            var b = Pill(label,null,action,true);
            b.HorizontalAlignment = HorizontalAlignment.Center;
            stack.Children.Add(b);
        }
        parent.Children.Add(stack);
    }

    private void CatalogHint()
    {
        if (busy) { Page.Children.Add(Text("正在加载…",14,Muted).Gap(Inset,20)); return; }
        Empty(Page, "date", library.Online ? "暂时无法获取番剧资料" : "已关闭在线资料",
            library.Online ? "重新加载" : "打开设置", () =>
            {
                if (library.Online) { FetchHome(); Refresh(); }
                else Go(Place.Settings);
            });
    }

    private void CalendarPage()
    {
        Header("放送时间表");
        var tabs = new UniformGrid { Columns = 7 }.Gap(Inset,18,Inset,6);
        for (int index = 1; index <= 7; index++)
        {
            int i = index;
            var date = DateTime.Today.AddDays(i-Today);
            var stack = new StackPanel();
            var t = Text(i == Today ? "今天" : "周"+"一二三四五六日"[i-1],15,i == day ? Amber : Pale,true);
            t.HorizontalAlignment = HorizontalAlignment.Center;
            stack.Children.Add(t);
            var d = Text(date.ToString("MM.dd"),12,i == day ? Amber : Muted);
            d.HorizontalAlignment = HorizontalAlignment.Center;
            stack.Children.Add(d.Gap(t:5));
            var b = ButtonOf(stack, t.Text, () => { day = i; Render(); }, i == day ? "#27FF994E" : "#0DFFFFFF");
            b.Height = 69;
            tabs.Children.Add(b.Gap(r:6));
        }
        Page.Children.Add(tabs);
        if (calendar.TryGetValue(day, out var list))
        {
            if (list.Count == 0) Empty(Page,"date","暂无放送安排");
            else Wall(Page,list.Select(library.Resolve));
        }
        else CatalogHint();
    }

    private void SearchPage()
    {
        bool local = localSearch || !library.Online;
        Header("搜索");
        var tabs = Row(Tab("在线番剧",!local, () => { localSearch = false; Render(); }),
            Tab("本机媒体",local, () => { localSearch = true; Render(); }));
        tabs.Children[0].IsEnabled = library.Online;
        Page.Children.Add(tabs.Gap(Inset,12));
        var field = new TextBox { Text = local ? localQuery : onlineQuery, MaxLength = 120, FontSize = 16, Height = 46 };
        string prompt = local ? "输入片名或文件名，仅在本机查找" : "输入番剧名称，按 Enter 搜索";
        AutomationProperties.SetName(field,prompt);
        var hint = Text(prompt,15,Quiet).Gap(17);
        hint.IsHitTestVisible = false;
        hint.Visibility = field.Text.Length > 0 ? Visibility.Hidden : Visibility.Visible;
        var line = new DockPanel().Gap(Inset,16,Inset);
        var panel = new StackPanel();
        var run = Pill("搜索","search",CommitSearch,true).Gap(12);
        DockPanel.SetDock(run,Dock.Right);
        line.Children.Add(run);
        line.Children.Add(new Grid { Children = { field,hint } });
        Page.Children.Add(line);
        Page.Children.Add(panel);
        field.TextChanged += (_,_) =>
        {
            hint.Visibility = field.Text.Length > 0 ? Visibility.Hidden : Visibility.Visible;
            if (local) { localQuery = field.Text; Submit(); }
            else onlineQuery = field.Text;
        };
        field.KeyDown += (_,e) => { if (e.Key == Key.Enter) { e.Handled = true; CommitSearch(); } };
        field.Loaded += (_,_) => { field.Focus(); field.CaretIndex = field.Text.Length; };
        Submit();

        void CommitSearch()
        {
            if (!local) submitted = field.Text.Trim();
            Submit();
        }

        async void Submit()
        {
            searchWork.Cancel();
            searchWork.Dispose();
            searchWork = CancellationTokenSource.CreateLinkedTokenSource(network.Token);
            var ct = searchWork.Token;
            panel.Children.Clear();
            var key = local ? field.Text.Trim() : submitted;
            if (local)
            {
                bool Match(string s) => s.Contains(key,StringComparison.OrdinalIgnoreCase);
                var found = library.Entries.Where(e => Match(e.Show.Title) || Match(e.Show.Original) ||
                    e.Items.Any(x => Match(x.Name) || x.Sources.Any(s => !s.Online && Match(Path.GetFileName(s.Address))))).ToList();
                if (found.Count > 0) Wall(panel,found);
                else Empty(panel,"folder","没有匹配的本机条目","添加媒体",() => Sources(null));
                return;
            }
            if (key.Length == 0)
            {
                if (popular.Count > 0)
                {
                    panel.Children.Add(Text("人气番剧",20,bold:true).Gap(Inset,27));
                    Wall(panel,popular.Select(library.Resolve));
                }
                else Empty(panel,"search","搜索 Bangumi 公开动画资料");
                return;
            }
            try
            {
                if (resultKey != key)
                {
                    panel.Children.Add(Text("正在搜索…",14,Muted).Gap(Inset,20));
                    var data = await catalog.SearchAsync(key, ct);
                    if (ct.IsCancellationRequested) return;
                    results = data;
                    resultKey = key;
                    panel.Children.Clear();
                }
                if (results.Count == 0) Empty(panel,"search","没有找到这部番剧，试试原名或更短的关键词");
                else Wall(panel,results.Select(library.Resolve));
            }
            catch (OperationCanceledException) { }
            catch (HttpRequestException)
            {
                panel.Children.Clear();
                Empty(panel,"search","网络不可用，仍可搜索本机媒体","重试",Submit);
            }
        }
    }

    private void Open(Entry entry)
    {
        if (details == null) offsets[place] = Scroll.VerticalOffset;
        details = entry;
        Render();
        Enrich(entry);
    }

    private async void Enrich(Entry entry)
    {
        if (entry.Show.Id <= 0 || !library.Online) return;
        try
        {
            var show = await catalog.DetailAsync(entry.Show.Id,network.Token);
            if (details != entry) return;
            entry.Show = show;
            if (library.Entries.Contains(entry)) Save();
            Refresh();
        }
        catch (Exception ex) when (ex is HttpRequestException or OperationCanceledException) { }
    }

    private void Follow(Entry entry)
    {
        entry.Following = !entry.Following;
        library.Store(entry); Save(); Refresh();
        Notify(entry.Following ? "已加入我的追番" : "已取消追番");
    }
}
