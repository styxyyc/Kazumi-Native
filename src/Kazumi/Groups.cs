using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private string? currentGroup => section.Group;
    private string fullShelfTitle = "";
    private List<Show> fullShelf = [];

    private string PageTitle() => place switch
    {
        Place.Home => "Kazumi",
        Place.Group => currentGroup ?? "片单",
        Place.Highlights => fullShelfTitle,
        _ => Menu[(int)place].Label
    };

    private void OpenGroup(string name)
    {
        if (!library.Groups.Contains(name)) { ManageGroups(); return; }
        SelectSection(new(Place.Group, name));
    }

    private void GroupNameSheet(string? oldName = null, Entry? member = null)
    {
        bool create = oldName == null;
        ShowSheet(create ? "新建片单" : "编辑片单");
        var name = Field("片单名称", oldName ?? "", true);
        name.MaxLength = 180;
        name.KeyDown += (_, e) => { if (e.Key == Key.Enter) { e.Handled = true; Commit(); } };
        var actions = Row(Pill(create ? "创建片单" : "保存片单", "check", Commit, true));
        if (oldName != null)
            actions.Children.Add(Pill("删除片单", "trash", () => RemoveGroup(oldName)).Gap(10));
        Dialog.Children.Add(actions);
        void Commit()
        {
            string value = name.Text.Trim();
            try
            {
                if (oldName != null)
                {
                    library.ChangeGroup(oldName, value);
                    if (parked.Remove(new(Place.Group, oldName), out var path)) parked[new(Place.Group, value)] = path;
                    if (currentGroup == oldName) section = new(Place.Group, value);
                    if (libraryFilters.Group == oldName) libraryFilters = libraryFilters with { Group = value };
                }
                else
                {
                    library.CreateGroup(value);
                    if (member != null) library.ToggleGroup(member, value);
                }
                Save();
                Dismiss();
                BuildRail();
                Refresh();
                if (member != null) EditMembership(member);
                else if (create) OpenGroup(value);
            }
            catch (InvalidDataException ex) { Notify(ex.Message); }
        }
    }

    private void RemoveGroup(string name) => Confirm("删除片单", $"删除「{name}」？作品的追番状态、喜爱、来源和记录都会保留。", () =>
    {
        if (!library.Groups.Contains(name)) return;
        library.ChangeGroup(name, null);
        Save();
        parked.Remove(new(Place.Group, name));
        if (libraryFilters.Group == name) libraryFilters = libraryFilters with { Group = null };
        if (section.Group == name) { Go(Place.Library); return; }
        BuildRail();
        Refresh();
    });

    private void EditMembership(Entry entry) => GroupList(entry);
    private void ManageGroups() => GroupList(null);

    private void GroupList(Entry? member)
    {
        ShowSheet(member == null ? "管理片单" : "加入片单");
        if (member != null) Dialog.Children.Add(Para(member.Show.Title).Gap(b: 10));
        var bar = Row(Pill("新建片单", "newList", () => GroupNameSheet(member: member), true));
        if (member != null) bar.Children.Add(Pill("完成", "check", Dismiss).Gap(9));
        Dialog.Children.Add(bar.Gap(b: 12));
        var field = library.Groups.Count > 12 ? Field("查找片单") : null;
        var list = new StackPanel();
        Dialog.Children.Add(list);
        var counts = library.Entries.SelectMany(e => e.Groups).CountBy(g => g).ToDictionary();
        if (field != null) field.TextChanged += (_, _) => Draw();
        Draw();

        void Draw()
        {
            list.Children.Clear();
            var query = field?.Text.Trim() ?? "";
            var names = library.Groups.Where(g => g.Contains(query,StringComparison.OrdinalIgnoreCase)).ToList();
            const int limit = 60;
            void PageOfNames(int page)
            {
                list.Children.Clear();
                if (names.Count > limit) PageSelect(list, names.Count, page, PageOfNames, limit);
                foreach (var name in names.Skip(page * limit).Take(limit))
                {
                    if (member != null)
                    {
                        bool selected = member.Groups.Contains(name);
                        var item = Choice(selected ? "check" : "plus", name, selected ? "已加入 · 点击移出" : "", () =>
                        {
                            library.ToggleGroup(member, name);
                            Save();
                            Refresh();
                            PageOfNames(page);
                        });
                        if (selected) item.Background = Ink(AccentFill);
                        list.Children.Add(item);
                    }
                    else
                    {
                        var row = new DockPanel();
                        var edit = Tool("more", $"编辑片单 {name}", () => GroupNameSheet(name));
                        DockPanel.SetDock(edit, Dock.Right);
                        row.Children.Add(edit.Gap(9));
                        row.Children.Add(Choice("list", name, $"{counts.GetValueOrDefault(name)} 部", () => OpenGroup(name)));
                        list.Children.Add(row);
                    }
                }
                if (names.Count == 0) list.Children.Add(Para(query.Length == 0 ? "还没有片单。" : "未找到片单。"));
            }
            PageOfNames(0);
        }
    }
}
