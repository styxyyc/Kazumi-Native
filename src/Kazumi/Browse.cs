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
        Page.Children.Add(Text(title, 30, bold:true).Gap(Inset,77,Inset,8));
        if (note.Length > 0) Page.Children.Add(Para(note).Gap(Inset,0,Inset,8));
    }

    private void CollectionPage()
    {
        var list = place switch
        {
            Place.History => library.History.ToList(),
            Place.Following => library.Entries.Where(x => x.Following).ToList(),
            Place.Local => library.Entries.Where(x => x.HasLocal).ToList(),
            Place.Popular => popular.Select(library.Resolve).ToList(),
            _ => library.Entries
        };
        Header(Menu[(int)place].Label);
        if (place != Place.Popular)
            Page.Children.Add(Row(new[] { Place.Library, Place.Following, Place.History, Place.Local }.Select(p =>
                Tab(p == Place.Library ? "全部" : Menu[(int)p].Label, p == place, () => Go(p))).ToArray()).Gap(Inset,12,0,10));
        if (list.Count > 0)
        {
            Wall(Page, list, place == Place.History);
            if (place == Place.History)
                Page.Children.Add(Pill("清空观看记录","trash",() => Confirm("清空观看记录", "所有集数的播放进度都会清除。视频文件和追番不受影响。", () =>
                {
                    foreach (var e in library.Entries) e.ClearHistory();
                    Save(); Refresh();
                })).Gap(Inset,14,Inset));
            return;
        }
        if (place == Place.Popular) { CatalogHint(); return; }
        bool follows = place == Place.Following;
        Empty(Page, Menu[(int)place].Icon, place switch
        {
            Place.Following => "还没有追番",
            Place.History => "播放后，进度会保存在这里",
            Place.Local => "拖放视频或文件夹到窗口",
            _ => "把第一部作品加入媒体库"
        }, follows ? "搜索番剧" : "添加媒体", () => { if (follows) Go(Place.Search); else Sources(null); });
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

    private void DetailPage(Entry entry)
    {
        var s = entry.Show;
        var hero = new Grid { MinHeight = 350 };
        Backdrop(hero,s);
        hero.Children.Add(new Border { Background = Ink("#7208090C") });
        var sheet = new DockPanel().Gap(Inset,82,Inset,34);
        if (s.Image.Length > 0 && Main.ActualWidth >= 740 && s.Id != 0)
        {
            var poster = new Border { Width = 171, Height = 241, CornerRadius = new(12), Background = Ink("#36363E") }.Gap(r:29);
            LoadCover(poster,s,false);
            sheet.Children.Add(poster);
        }
        var content = new StackPanel { VerticalAlignment = VerticalAlignment.Bottom };
        var title = Para(s.Title, 30, Pale);
        title.FontWeight = FontWeights.Bold;
        title.LineHeight = 42;
        content.Children.Add(title);
        if (s.Original.Length != 0 && s.Original != s.Title) content.Children.Add(Text(s.Original,15,"#D5D6DE").Gap(t:3));
        if (s.Id < 0 && entry.Current is { } current)
        {
            var format = !current.HasSource ? "待绑定" : current.Online ? "网络视频" : Path.GetExtension(current.Source).TrimStart('.').ToUpperInvariant();
            content.Children.Add(Text($"{format}    ·    {entry.Items.Count} 集",14,"#DBDBE3").Gap(t:15,b:17));
        }
        else content.Children.Add(Meta(s).Gap(t:15,b:17));
        var buttons = new WrapPanel();
        var ep = entry.Suggested;
        string playText = ep == null && (!library.AutoMatch || !SourceDiscovery.Enabled(library).Any()) ? "选择来源" : ep?.Resume > 0 && library.Resume ? "续播  " + Clock(ep.Resume) : "播放";
        buttons.Children.Add(Pill(playText, "play", () => Play(entry),true).Gap(0,0,10,6));
        if (s.Id != 0)
        {
            buttons.Children.Add(Pill(entry.Following ? "已追番" : "追番","heart",() => Follow(entry),active:entry.Following).Gap(0,0,10,6));
            if (playText != "选择来源") buttons.Children.Add(Pill("换源","repeat",() => Sources(entry)).Gap(b:6));
        }
        content.Children.Add(buttons);
        sheet.Children.Add(content);
        hero.Children.Add(sheet);
        Page.Children.Add(hero);

        if (entry.Items.Count > 0 && s.Id != 0)
        {
            Page.Children.Add(Row(Text("剧集",21,bold:true), Text(entry.SourceName + "   ·   " + entry.Items.Count + " 集",13,Muted).Gap(14,4)).Gap(Inset,7,Inset,16));
            var episodes = new UniformGrid { Columns = Interior < 720 ? 1 : 2 }.Gap(Inset,0,Inset-12);
            foreach (var item in entry.Items)
            {
                var line = new DockPanel();
                var progress = item.Finished ? "已看完" : item.Resume > 0 ? Clock(item.Resume) : "";
                var state = Text(progress,12,Muted).Gap(10);
                DockPanel.SetDock(state,Dock.Right);
                line.Children.Add(state);
                line.Children.Add(Text(item.Number.ToString("00"),16,ep == item ? Amber : Muted,true).Gap(0,0,14));
                line.Children.Add(Text(item.Name,14,ep == item ? Amber : Pale));
                var b = ButtonOf(line,"播放第 " + item.Number + " 集",() => Play(entry,item),ep == item ? "#20FF994E" : "#0EFFFFFF");
                b.HorizontalContentAlignment = HorizontalAlignment.Stretch;
                b.Padding = new(17,14,17,14);
                b.ToolTip = item.Name + " · 右键选择本集来源";
                b.PreviewMouseRightButtonUp += (_, e) => { e.Handled = true; Sources(entry, item.Number); };
                episodes.Children.Add(b.Gap(0,0,12,11));
            }
            Page.Children.Add(episodes);
            if (s.Id < 0 && library.Online)
                Page.Children.Add(Row(Pill("匹配番剧资料","search",() => MatchMetadata(entry))).Gap(Inset,12));
        }
        else if (s.Id != 0) Page.Children.Add(Para("Bangumi 提供作品资料。选择本地文件、播放链接或已导入的规则即可观看。").Gap(Inset,8,Inset));
        if (s.Summary.Length > 0)
        {
            Page.Children.Add(Text("简介",20,bold:true).Gap(Inset,23,0,11));
            Page.Children.Add(Para(string.Join("\n",s.Summary.Split('\n',StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries)),15,"#C4C5CF").Gap(Inset,0,Inset));
        }
        if (s.Id != 0 && entry.HasSources)
            Page.Children.Add(Row(Pill("移除播放来源","trash",() => Confirm("移除播放来源","移除所有播放来源，保留进度、追番及磁盘上的原文件。",() =>
            {
                entry.Unbind(); library.Store(entry); Save(); Back();
            }))).Gap(Inset,30));
    }

    private void Follow(Entry entry)
    {
        entry.Following = !entry.Following;
        library.Store(entry); Save(); Refresh();
        Notify(entry.Following ? "已加入我的追番" : "已取消追番");
    }
}
