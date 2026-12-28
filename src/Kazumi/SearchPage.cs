using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private SearchFilters catalogFilters = new(), libraryFilters = new();
    private int? searchNext;
    private string searchCacheKey = "";
    private static readonly string[] SearchGenres =
    [
        "TV", "剧场版", "OVA", "WEB", "奇幻", "科幻", "日常", "恋爱", "搞笑", "治愈", "悬疑", "冒险", "运动", "音乐", "机战"
    ];
    private static readonly string[] SearchOrders = ["相关度", "热度", "排名", "评分"];

    private CancellationToken BeginBrowseRequest()
    {
        searchWork.Cancel();
        searchWork.Dispose();
        searchWork = CancellationTokenSource.CreateLinkedTokenSource(network.Token);
        return searchWork.Token;
    }

    private static Button SearchChip(string title, bool active, Action open)
    {
        string color = active ? Amber : Pale;
        var button = ButtonOf(Row(Text(title, 13, color, active), IconOf("down", 12, color).Gap(l: 7)), title, open,
            active ? AccentFill : Fill);
        button.SetResourceReference(StyleProperty, "Rounded");
        button.Height = 33;
        button.Padding = new(13, 0, 13, 0);
        return button.Gap(r: 8, b: 6);
    }

    private void SearchPage()
    {
        bool local = localSearch || !library.Online;
        if (libraryFilters.Group is { } group && !library.Groups.Contains(group))
        {
            libraryFilters = libraryFilters with { Group = null };
            listPage = 0;
        }
        var filters = local ? libraryFilters : catalogFilters;
        Header("搜索");
        var tabs = Row(Tab("在线番剧", !local, () => { localSearch = false; listPage = 0; Render(); }),
            Tab("本机媒体", local, () => { localSearch = true; listPage = 0; Render(); }));
        tabs.Children[0].IsEnabled = library.Online;
        Page.Children.Add(tabs.Gap(Inset, 14));

        var field = new TextBox
        {
            Text = local ? localQuery : onlineQuery, MaxLength = 180, FontSize = 15, Height = 40,
            Padding = new(38, 8, 40, 8)
        };
        string prompt = local ? "输入片名或文件名，仅在本机查找" : "输入番剧名称，按 Enter 搜索";
        AutomationProperties.SetName(field, prompt);
        var hint = Text(prompt, 14, Quiet).Gap(38, 0, 38);
        hint.IsHitTestVisible = false;
        var clear = Tool("close", "清除关键词", () => { field.Clear(); field.Focus(); }, 30, 14, Muted);
        clear.HorizontalAlignment = HorizontalAlignment.Right;
        var icon = IconOf("search", 17, Muted).Gap(l: 12);
        icon.HorizontalAlignment = HorizontalAlignment.Left;
        icon.IsHitTestVisible = false;
        var line = new DockPanel().Gap(Inset, 15, Inset);
        var body = new StackPanel();
        var submit = Pill("搜索", null, Commit, true);
        submit.Height = 40;
        DockPanel.SetDock(submit, Dock.Right);
        line.Children.Add(submit.Gap(l: 10));
        var image = SearchImageButton(() => SearchImage(local, title =>
        {
            listPage = 0;
            if (local) { localQuery = title; libraryFilters = new(); }
            else
            {
                onlineQuery = submitted = title;
                catalogFilters = new();
                library.RememberSearch(title);
                Save();
            }
            Render();
        }));
        DockPanel.SetDock(image, Dock.Right);
        line.Children.Add(image.Gap(l: 10));
        line.Children.Add(new Grid { Children = { field, hint, icon, clear.Gap(r: 5) } });
        Page.Children.Add(line);
        SearchFilterBar(filters, local, selected =>
        {
            listPage = 0;
            if (local) libraryFilters = selected;
            else catalogFilters = selected;
            Render();
        });
        Page.Children.Add(body);
        field.TextChanged += (_, _) =>
        {
            Prompt();
            if (local) { localQuery = field.Text; listPage = 0; Draw(); }
            else
            {
                onlineQuery = field.Text;
                if (onlineQuery.Length == 0 && submitted.Length != 0) { submitted = ""; Draw(); }
            }
        };
        field.KeyDown += (_, e) =>
        {
            if (e.Key != Key.Enter) return;
            e.Handled = true;
            Commit();
        };
        field.Loaded += (_, _) => { field.Focus(); field.CaretIndex = field.Text.Length; };
        Prompt();
        Draw();

        void Prompt()
        {
            hint.Visibility = field.Text.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
            clear.Visibility = field.Text.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
        }

        void Commit()
        {
            listPage = 0;
            if (!local)
            {
                submitted = field.Text.Trim();
                if (submitted.Length > 0) { library.RememberSearch(submitted); Save(); }
            }
            Draw();
            Scroll.ScrollToTop();
        }

        async void Draw(bool append = false, bool force = false)
        {
            var ct = BeginBrowseRequest();
            body.Children.Clear();
            if (local)
            {
                var list = (filters with { Keyword = localQuery }).MatchLocal(library.Entries);
                if (list.Count == 0)
                {
                    listPage = 0;
                    Empty(body, "folder", "没有匹配的本机条目", "添加媒体", () => Sources(null));
                }
                else
                {
                    void Display(int page)
                    {
                        listPage = page;
                        body.Children.Clear();
                        if (list.Count > 96)
                        {
                            var picker = new StackPanel().Gap(Inset, 12, Inset);
                            PageSelect(picker, list.Count, page, Display, 96);
                            body.Children.Add(picker);
                        }
                        Wall(body, list.Skip(page * 96).Take(96));
                    }
                    Display(Math.Clamp(listPage, 0, (list.Count - 1) / 96));
                }
                return;
            }

            if (submitted.Length == 0 && !filters.HasFilters)
            {
                results.Clear();
                resultKey = "";
                searchNext = null;
                SearchLanding(body, word => { field.Text = word; Commit(); });
                return;
            }

            var query = filters with { Keyword = submitted };
            var key = System.Text.Json.JsonSerializer.Serialize(query);
            if (resultKey != key)
            {
                resultKey = "";
                results.Clear();
                searchNext = null;
                searchCacheKey = "";
            }
            if (!force && !append && resultKey == key) { DisplayHits(); return; }
            int offset = append ? searchNext ?? 0 : 0;
            if (results.Count > 0) Wall(body, results.Select(library.Resolve));
            var loading = Text(append ? "正在加载更多作品…" : "正在搜索…", 14, Muted).Gap(Inset, 14);
            body.Children.Add(loading);
            try
            {
                using var refresh = force ? catalog.RefreshScope() : null;
                var page = await catalog.SearchPageAsync(query, offset, ct: ct);
                if (ct.IsCancellationRequested) return;
                results = append ? results.Concat(page.Items).DistinctBy(s => s.Id).ToList() : page.Items;
                searchNext = page.Next;
                searchCacheKey = page.CacheKey;
                resultKey = key;
                DisplayHits();
            }
            catch (OperationCanceledException) { }
            catch (Exception ex) when (ex is HttpRequestException or ArgumentException)
            {
                if (ct.IsCancellationRequested) return;
                body.Children.Remove(loading);
                var note = ex is ArgumentException ? "请检查输入的片名。" : "暂时无法获取结果，仍可搜索本机媒体";
                Empty(body, "search", note, "重试", () => Draw(append, true));
            }
        }

        void DisplayHits()
        {
            body.Children.Clear();
            if (searchCacheKey == Catalog.LocalTitlesKey)
                body.Children.Add(Row(Text("原站暂不可用 · 已在备用片名索引中查找", 13, Muted),
                    ButtonOf(Text("重试原站", 13, Amber, true), "重试原站", () => Draw(false, true)).Gap(l: 12)).Gap(Inset, 12));
            else if (catalog.IsStale(searchCacheKey))
                body.Children.Add(Row(Text("正在显示本机缓存", 13, Muted),
                    ButtonOf(Text("刷新", 13, Amber, true), "刷新搜索结果", () => Draw(false, true)).Gap(l: 12)).Gap(Inset, 12));
            if (results.Count > 0) Wall(body, results.Select(library.Resolve));
            else if (searchNext == null) Empty(body, "search", "没有找到这部番剧，试试原名或更短的关键词");
            if (searchNext != null) body.Children.Add(Pill("加载更多", "down", () => Draw(true))
                .Gap(Inset, 8, Inset));
        }
    }

    private void SearchFilterBar(SearchFilters current, bool local, Action<SearchFilters> apply)
    {
        var filter = new WrapPanel().Gap(Inset, 14, Inset);
        filter.Children.Add(SearchChip(current.Tag ?? "类型", current.Tag != null, () =>
            Select("类型", ["不限类型", .. SearchGenres], current.Tag, 4,
                (_, text) => apply(current with { Tag = text }))));
        filter.Children.Add(SearchChip(current.Year?.ToString() ?? "年份", current.Year != null, () =>
        {
            int last = DateTime.Today.Year + 1;
            Select("年份", ["不限年份", .. Enumerable.Range(1960, last - 1959).Reverse().Select(y => y.ToString())],
                current.Year?.ToString(), 4,
                (_, text) => apply(current with { Year = text == null ? null : int.Parse(text) }));
        }));
        filter.Children.Add(SearchChip(SearchOrders[(int)current.Order], current.Order != SearchOrder.Match, () =>
            Select("排序", SearchOrders, SearchOrders[(int)current.Order], 2,
                (index, _) => apply(current with { Order = (SearchOrder)index }))));
        if (local && library.Groups.Count > 0)
        {
            var button = SearchChip(current.Group ?? "片单", current.Group != null, () =>
                Select("片单", ["全部片单", .. library.Groups], current.Group, 2,
                    (_, text) => apply(current with { Group = text })));
            button.MaxWidth = 180;
            filter.Children.Add(button);
        }
        if (current.HasFilters)
            filter.Children.Add(ButtonOf(Text("重置", 13, Amber), "重置筛选", () => apply(new())).Gap(l: 5, t: 7));
        Page.Children.Add(filter);

        void Select(string title, string[] values, string? selected, int columns, Action<int, string?> change)
        {
            ShowSheet(title);
            var choices = new UniformGrid { Columns = columns };
            foreach (var (index, item) in values.Index())
            {
                var option = Tab(item, selected == item || index == 0 && selected == null,
                    () => { Dismiss(); change(index, index == 0 ? null : item); });
                option.ToolTip = item;
                choices.Children.Add(option.Gap(r: 6, b: 6));
            }
            Dialog.Children.Add(choices);
        }
    }

    private void SearchLanding(StackPanel body, Action<string> repeat)
    {
        if (library.RecentSearches.Count > 0)
        {
            var heading = new DockPanel();
            heading.Children.Add(Text("最近搜索", 17, bold: true));
            var clear = ButtonOf(Text("清空", 13, Amber), "清空最近搜索", () => Remove(null));
            clear.HorizontalAlignment = HorizontalAlignment.Right;
            heading.Children.Add(clear);
            body.Children.Add(heading.Gap(Inset, 18, Inset, 8));
            foreach (var term in library.RecentSearches.Where(t => !string.IsNullOrWhiteSpace(t)).Take(6))
            {
                var line = new DockPanel { Height = 39 };
                var remove = Tool("close", "移除 " + term, () => Remove(term), 30, 13, Muted);
                DockPanel.SetDock(remove, Dock.Right);
                line.Children.Add(remove);
                var label = new DockPanel();
                label.Children.Add(IconOf("history", 16, Muted).Gap(r: 12));
                label.Children.Add(Text(term, 14));
                var fill = ButtonOf(label, "搜索 " + term, () => repeat(term));
                fill.HorizontalContentAlignment = HorizontalAlignment.Stretch;
                line.Children.Add(fill);
                body.Children.Add(line.Gap(Inset, 0, Inset));
            }
        }
        if (popular.Count > 0)
        {
            body.Children.Add(Text("大家在看", 18, bold: true).Gap(Inset, 23));
            Wall(body, popular.Select(library.Resolve));
        }
        else if (library.RecentSearches.Count == 0) Empty(body, "search", "搜索 Bangumi 公开动画资料");

        void Remove(string? term)
        {
            Confirm(term == null ? "清空最近搜索" : "移除搜索记录",
                term == null ? "删除此设备上的所有在线搜索记录和搜索结果缓存？媒体库不受影响。" :
                $"移除“{term}”和这个关键词的搜索结果缓存？其他记录不受影响。", () =>
                {
                    if (term == null) library.RecentSearches.Clear();
                    else library.RecentSearches.Remove(term);
                    Save();
                    try { catalog.ClearSearchCache(term); }
                    catch (Exception e) when (e is IOException or UnauthorizedAccessException)
                    { Notify("记录已移除，部分缓存未能清理。"); }
                    Refresh();
                });
        }
    }
}
