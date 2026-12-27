using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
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

    private void Open(Entry entry)
    {
        if (entry.Private && !library.Entries.Contains(entry))
        {
            var current = entry.PortableId is < 0
                ? library.Entries.FirstOrDefault(e => e.Private && e.PortableId == entry.PortableId) : null;
            if (current == null) { Refresh(); return; }
            entry = current;
        }
        if (!entry.Private && entry.LibraryId > 0)
            entry = library.Entries.FirstOrDefault(e => e.LibraryId == entry.LibraryId) ?? entry;
        if (details == entry || details is { Private: false } open && open.LibraryId == entry.LibraryId ||
            details is { Private: true } prior && entry.Private && entry.PortableId is < 0 && prior.PortableId == entry.PortableId)
        {
            Refresh();
            return;
        }
        bool fromList = details == null && Listed(entry, place);
        parents.Add(CaptureVisit());
        details = entry;
        openedFromList = fromList;
        wasStored = library.Entries.Contains(entry);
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
            if (!entry.ApplyCatalogMetadata(show)) return;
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
