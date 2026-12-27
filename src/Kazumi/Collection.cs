using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private WatchStatus filterStatus;
    private string libraryQuery = "";
    private int sortColumn = -1;
    private bool sortDescending = true;
    private static readonly WatchStatus[] States =
        [WatchStatus.Watching, WatchStatus.Wish, WatchStatus.Finished, WatchStatus.Paused, WatchStatus.Dropped];
    private static string StatusName(WatchStatus status) => status switch
    {
        WatchStatus.Watching => "在看", WatchStatus.Wish => "想看", WatchStatus.Finished => "看完",
        WatchStatus.Paused => "搁置", WatchStatus.Dropped => "抛弃", _ => "未追番"
    };

    private void SetLibraryView(bool table)
    {
        library.TableView = table;
        Save();
        Render();
    }

    private void ChangeStatus(Entry entry)
    {
        ShowSheet("追番状态 · " + entry.Show.Title);
        foreach (var status in States.Append(WatchStatus.None))
        {
            var label = status == WatchStatus.None ? "取消追番" : StatusName(status);
            Dialog.Children.Add(Choice(entry.Status == status ? "check" : "bookmark",label,"",() =>
            {
                entry.Status = status;
                library.Store(entry);
                Save();
                Dismiss();
                Refresh();
            }));
        }
    }

    private void CollectionPage()
    {
        Header(Menu[(int)place].Label);
        var source = place switch
        {
            Place.History => library.History.ToList(),
            Place.Following => library.Entries.Where(x => x.Following).ToList(),
            Place.Favorites => library.Entries.Where(x => x.Favorite).ToList(),
            Place.Local => library.Entries.Where(x => x.HasLocal).ToList(),
            Place.Popular => popular.Select(library.Resolve).ToList(),
            _ => library.Entries
        };
        if (place == Place.Popular)
        {
            if (source.Count == 0) CatalogHint();
            else Wall(Page,source);
            return;
        }

        var target = new StackPanel();
        var row = new WrapPanel().Gap(Inset,11,Inset,4);
        var tabs = Row();
        foreach (var state in States.Prepend(WatchStatus.None))
        {
            bool active = state == filterStatus;
            string label = state == WatchStatus.None ? "全部" : StatusName(state);
            var tab = ButtonOf(Text(label,13,active ? OnAccent : Pale,active),label,() =>
            {
                filterStatus = state;
                Render();
            }, active ? Amber : "#00000000");
            tab.Padding = new(10,5,10,5);
            tabs.Children.Add(tab);
        }
        row.Children.Add(new Border { Child = tabs, CornerRadius = new(9), Background = Ink(Fill), Padding = new(2) }.Gap(b:6));
        var count = Text("",13,Muted).Gap(12,0,15,6);
        row.Children.Add(count);
        var filter = new TextBox { Width = Math.Clamp(Interior - 475,145,230), Height = 31,
            FontSize = 13, Padding = new(10,4,10,4), Text = libraryQuery };
        AutomationProperties.SetName(filter, "筛选作品");
        var hint = Text("筛选作品",13,Quiet).Gap(13);
        hint.IsHitTestVisible = false;
        var field = new Grid { Children = { filter,hint } };
        row.Children.Add(field.Gap(b:6));
        row.Children.Add(Tool("list","排序",SortSheet,30,14).Gap(7,0,0,6));
        Page.Children.Add(row);
        Page.Children.Add(target);
        filter.TextChanged += (_,_) => { libraryQuery = filter.Text; Draw(); };
        Draw();

        void SortSheet()
        {
            ShowSheet("媒体库排序");
            foreach (var (name,index) in new[] { ("最近更新",-1), ("作品名称",0), ("追番状态",1), ("最近观看",4) })
                Dialog.Children.Add(Choice(sortColumn == index ? "check" : "list",name,
                    sortColumn == index ? "再次选择可反转顺序" : "",() => { Dismiss(); Sort(index); }));
        }

        void Sort(int index)
        {
            sortDescending = sortColumn == index ? !sortDescending : index is 4 or -1;
            sortColumn = index;
            Draw();
        }

        void Draw()
        {
            target.Children.Clear();
            var query = libraryQuery.Trim();
            hint.Visibility = libraryQuery.Length > 0 ? Visibility.Collapsed : Visibility.Visible;
            var matches = source.Where(e => (filterStatus == WatchStatus.None || e.Status == filterStatus)
                && (e.Show.Title.Contains(query,StringComparison.OrdinalIgnoreCase) ||
                    e.Show.Original.Contains(query,StringComparison.OrdinalIgnoreCase)));
            Func<Entry,IComparable> order = sortColumn switch
            {
                0 => e => e.Show.Title, 1 => e => (int)e.Status, 2 => e => e.Items.Count(i => i.Finished),
                3 => e => e.Items.Count(i => i.Sources.Any(s => !s.Online)), 4 => e => e.Watched ?? DateTimeOffset.MinValue,
                _ when place == Place.History => e => e.Watched ?? DateTimeOffset.MinValue, _ => e => e.Modified
            };
            var selected = (sortDescending ? matches.OrderByDescending(order) : matches.OrderBy(order)).ToList();
            count.Text = $"{selected.Count} 部";
            if (selected.Count == 0)
            {
                bool narrowing = filterStatus != WatchStatus.None || query.Length != 0;
                string message = narrowing ? "没有符合条件的作品" : place switch
                {
                    Place.Favorites => "在作品详情页点心形按钮加入喜爱",
                    Place.History => "播放后，进度会保存在这里",
                    Place.Local => "拖放视频或文件夹到窗口",
                    _ => "添加视频或追番后，作品会保存在这里"
                };
                Empty(target, Menu[(int)place].Icon, message, narrowing ? "清除筛选" : "搜索番剧", () =>
                {
                    if (!narrowing) Go(Place.Search);
                    else { libraryQuery = ""; filterStatus = WatchStatus.None; Render(); }
                });
                return;
            }
            const int limit = 96;
            void Display(int index)
            {
                target.Children.Clear();
                if (selected.Count > limit)
                {
                    var paging = new StackPanel().Gap(Inset,10);
                    PageSelect(paging,selected.Count,index,Display,limit);
                    target.Children.Add(paging);
                }
                var slice = selected.Skip(index * limit).Take(limit).ToList();
                if (library.TableView) Table(target,slice,Sort);
                else Wall(target,slice,place == Place.History);
                if (place == Place.History)
                    target.Children.Add(Row(Pill("清空观看记录","trash",() => Confirm("清空观看记录",
                        "清除此设备所有作品的断点和已看标记，追番、喜爱和文件保留。", () =>
                        {
                            foreach (var e in library.Entries.ToArray()) { e.ClearHistory(); library.Store(e); }
                            Save(); Refresh();
                        }))).Gap(Inset,14,Inset));
            }
            Display(0);
        }
    }

    private void Table(Panel target, List<Entry> entries, Action<int> sort)
    {
        bool wide = Interior >= 710;
        Grid LineGrid()
        {
            var row = new Grid();
            row.ColumnDefinitions.Add(new() { Width = new(1,GridUnitType.Star) });
            foreach (var width in new[] { 84, wide ? 158 : 112, 70, wide ? 145 : 0, 35 })
                row.ColumnDefinitions.Add(new() { Width = new(width) });
            return row;
        }
        static void Cell(Grid row,int index,FrameworkElement element)
        {
            Grid.SetColumn(element,index);
            element.VerticalAlignment = VerticalAlignment.Center;
            row.Children.Add(element);
        }
        var top = LineGrid().Gap(Inset,0,Inset);
        var headers = new[] { "作品","状态","观看进度","本地","最近观看" };
        for (int i = 0; i < headers.Length; i++)
        {
            int index = i;
            if (!wide && i == 4) continue;
            var control = ButtonOf(Text(headers[i] + (sortColumn == i ? sortDescending ? "  ↓" : "  ↑" : ""),12,Muted,true),
                "按" + headers[i] + "排序",() => sort(index));
            control.Padding = new(5,6,5,6);
            control.HorizontalAlignment = HorizontalAlignment.Left;
            Cell(top,i,control);
        }
        target.Children.Add(Line());
        target.Children.Add(top);
        target.Children.Add(Line());
        for (int i=0;i<entries.Count;i++)
        {
            var e = entries[i];
            var row = LineGrid();
            var title = new DockPanel();
            var photo = new Border { Width = 34, Height = 47, Background = Ink(Fill), CornerRadius = new(5) };
            LoadCover(photo,e.Show,false);
            title.Children.Add(photo.Gap(5,0,11));
            title.Children.Add(Text(e.Show.Title,14,bold:true).Gap(r:10));
            Cell(row,0,title);
            var status = ButtonOf(Text(StatusName(e.Status),13,e.Following ? Pale : Muted),"追番状态 " + e.Show.Title,() => ChangeStatus(e));
            status.HorizontalAlignment = HorizontalAlignment.Left;
            status.Padding = new(5,7,5,7);
            Cell(row,1,status);
            Cell(row,2,Text(e.Watched == null ? "未观看" : Progress(e),13).Gap(5));
            int files = e.Items.Count(ep => ep.Sources.Any(s => !s.Online));
            Cell(row,3,Text(files == 0 ? "—" : $"{files} 集",13,Muted).Gap(5));
            if (wide) Cell(row,4,Text(e.Watched?.LocalDateTime.ToString("yyyy-MM-dd HH:mm") ?? "—",13,Muted).Gap(5));
            var play = Tool("play","播放 " + e.Show.Title,() => Play(e),24,11,OnAccent);
            play.Background = Ink(Amber);
            play.SetResourceReference(StyleProperty,"Rounded");
            Cell(row,5,play);
            var open = ButtonOf(row,e.Show.Title,() => Open(e),i%2 == 0 ? "#00000000" : Surface);
            open.Padding = new(Inset-10,8,Inset-10,8);
            open.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            open.PreviewMouseRightButtonUp += (_,ev) => { ev.Handled = true; ShowEntryActions(e); };
            target.Children.Add(open.Gap(10,2,10));
        }
    }
}
