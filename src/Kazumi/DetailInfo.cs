using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private CancellationTokenSource? creditWork;
    private List<CatalogCredit> detailCast = [], detailStaff = [];
    private List<RelatedTitle> detailRelated = [];
    private bool creditsAttempted, creditsFailed;

    private void ResetDetailInfo()
    {
        creditWork?.Cancel();
        creditWork = null;
        creditsAttempted = creditsFailed = false;
        detailCast = [];
        detailStaff = [];
        detailRelated = [];
    }

    private async void LoadDetailInfo(Entry entry)
    {
        int id = entry.Show.Id;
        if (id <= 0 || !library.Online || creditsAttempted || creditWork != null) return;
        using var work = CancellationTokenSource.CreateLinkedTokenSource(network.Token);
        creditWork = work;
        creditsAttempted = true;
        bool failed = false;
        await Task.Yield();
        try
        {
            var cast = Read(catalog.CreditsAsync(id, false, work.Token), detailCast);
            var staff = Read(catalog.CreditsAsync(id, true, work.Token), detailStaff);
            var related = Read(catalog.RelatedAsync(id, work.Token), detailRelated);
            await Task.WhenAll(cast, staff, related);
            if (work.IsCancellationRequested || details != entry || entry.Show.Id != id || !library.Online) return;
            (detailCast, detailStaff, detailRelated) = (await cast, await staff, await related);
            creditsFailed = failed;
        }
        catch (OperationCanceledException)
        {
            if (creditWork != work || network.IsCancellationRequested || !IsLoaded) return;
            creditsAttempted = false;
        }
        finally
        {
            if (creditWork == work) creditWork = null;
        }
        Refresh();

        async Task<List<T>> Read<T>(Task<List<T>> task, List<T> fallback)
        {
            try { return await task; }
            catch (HttpRequestException) { failed = true; return fallback; }
        }
    }

    private static Button DetailLink(string icon, string caption, Action action)
    {
        var button = ButtonOf(Row(IconOf(icon, 16, Amber).Gap(r: 6), Text(caption, 13, Amber, true)), caption, action);
        button.Height = 32;
        button.HorizontalAlignment = HorizontalAlignment.Left;
        return button;
    }

    private void DetailShortcuts(Entry entry)
    {
        var links = new WrapPanel().Gap(Inset, 11, Inset);
        links.Children.Add(DetailLink("list", "加入片单", () => EditMembership(entry)).Gap(r: 22));
        if (entry.Show.Id > 0)
        {
            links.Children.Add(DetailLink("bell", "放送提醒", () => ReminderEditor(entry.Show)).Gap(r: 22));
            if (library.Online || library.TmdbEnabled)
                links.Children.Add(DetailLink("screen", "分集剧照", () => EditSeason(entry)).Gap(r: 22));
            links.Children.Add(DetailLink("link", "Bangumi", () =>
                OpenDetailPage($"https://bgm.tv/subject/{entry.Show.Id}")).Gap(r: 22));
        }
        AddDetailActions(entry, links);
        Page.Children.Add(links);
    }

    partial void AddDetailActions(Entry entry, WrapPanel actions);

    private void DetailPeople(Entry entry)
    {
        int id = entry.Show.Id;
        if (id <= 0 || !library.Online) return;
        if (detailCast.Count > 0)
            DetailGroup("角色与配音", detailCast, credit => CreditCell(credit, false));
        if (detailStaff.Count > 0)
            DetailGroup("制作人员", detailStaff, credit => CreditCell(credit, true));
        if (detailRelated.Count > 0)
            DetailGroup("关联作品", detailRelated, RelatedCell);

        bool stale = new[] { "subject", "characters", "persons", "related" }.Any(key => catalog.IsStale($"{key}-{id}")) ||
            catalog.IsStale($"episodes-{id}-0") || catalog.IsStale($"episodes-{id}-legacy");
        if ((creditsFailed || stale) && creditWork == null)
        {
            var note = creditsFailed ? "部分演职员或关联资料暂时无法加载。" : "部分资料来自上次缓存。";
            Page.Children.Add(Row(Text(note, 12, Muted), DetailLink("repeat", "重新加载", () =>
            {
                using var refresh = catalog.RefreshScope();
                creditsAttempted = false;
                LoadDetailInfo(entry);
                if (stale)
                {
                    LoadDetailEpisodes(entry);
                    Enrich(entry);
                }
                Refresh();
            }).Gap(l: 12)).Gap(Inset, 15, Inset));
        }
    }

    private void DetailGroup<T>(string title, IReadOnlyList<T> values, Func<T, FrameworkElement> cell)
    {
        int columns = Math.Clamp((int)(Interior / 215), 2, 5);
        int preview = 2 * columns;
        var header = new DockPanel().Gap(Inset, 25, Inset, 9);
        header.Children.Add(Text(title, 17, bold: true));
        if (values.Count > preview)
        {
            var all = ButtonOf(Row(Text($"全部 {values.Count}", 13, Amber), IconOf("right", 13, Amber).Gap(l: 6)),
                "全部" + title, () => Display(0));
            all.Height = 32;
            all.HorizontalAlignment = HorizontalAlignment.Right;
            header.Children.Add(all);
        }
        Page.Children.Add(header);
        var panel = new UniformGrid { Columns = columns }.Gap(Inset, 0, Inset - 16);
        foreach (var value in values.Take(preview)) panel.Children.Add(cell(value).Gap(r: 16, b: 10));
        Page.Children.Add(panel);

        void Display(int offset)
        {
            const int count = 18;
            ShowSheet(title);
            if (values.Count > count)
            {
                var back = Tool("left", "上一页", () => Display(offset - count));
                var next = Tool("right", "下一页", () => Display(offset + count));
                back.IsEnabled = offset > 0;
                next.IsEnabled = offset + count < values.Count;
                Dialog.Children.Add(Row(back, Text($"{1 + offset / count} / {(values.Count + count - 1) / count}",
                    13, Muted).Gap(10, 0, 10), next).Gap(b: 10));
            }
            foreach (var value in values.Skip(offset).Take(count)) Dialog.Children.Add(cell(value).Gap(b: 10));
        }
    }

    private Button CreditCell(CatalogCredit credit, bool staff) =>
        PeopleCell(credit.Name, credit.Job, credit.Image, false,
            () => OpenDetailPage($"https://bgm.tv/{(staff ? "person" : "character")}/{credit.Id}"));

    private Button RelatedCell(RelatedTitle title) =>
        PeopleCell(title.Show.Title, title.Relation, title.Show.Image, true, () =>
        {
            Dismiss();
            Open(library.Resolve(title.Show));
        });

    // Full-length character sheets and square portraits share this cell. Keep the top
    // of a portrait in the circle. A related work still uses a centred poster crop.
    internal static ImageBrush CreditBrush(System.Windows.Media.Imaging.BitmapSource bitmap, bool poster)
    {
        var brush = new ImageBrush(bitmap)
        {
            Stretch = Stretch.UniformToFill,
            AlignmentY = poster ? AlignmentY.Center : AlignmentY.Top
        };
        brush.Freeze();
        return brush;
    }

    private Button PeopleCell(string title, string note, string image, bool poster, Action action)
    {
        var avatar = new Border
        {
            Width = 50, Height = poster ? 70 : 50, CornerRadius = new(poster ? 7 : 25),
            Background = Ink(Fill), Child = IconOf(poster ? "screen" : "star", 18, Quiet)
        };
        if (image.Length > 0) Load();
        var line = new DockPanel();
        line.Children.Add(avatar.Gap(r: 12));
        var stack = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        stack.Children.Add(Text(title, 13, Pale, true));
        if (note.Length > 0) stack.Children.Add(Text(note, 12, Muted).Gap(t: 4));
        line.Children.Add(stack);
        var label = note.Length == 0 ? title : title + "  ·  " + note;
        var button = ButtonOf(line, label, action);
        button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        button.ToolTip = label;
        return button;

        async void Load()
        {
            if (await art.GetAsync(image, 152) is not { } bitmap) return;
            avatar.Background = CreditBrush(bitmap, poster);
            avatar.Child = null;
        }
    }

    private void TranslateSynopsis(string synopsis)
    {
        const string translator = "https://www.bing.com/translator?from=auto&to=zh-Hans";
        string encoded = synopsis.Length <= 1600 ? Uri.EscapeDataString(synopsis) : "";
        bool copy = encoded.Length is 0 or > 1600;
        Confirm("翻译简介", copy
            ? "简介较长。确认后会将本集简介复制到剪贴板并打开必应翻译，请在网页粘贴。"
            : "将用默认浏览器打开必应翻译。网址会包含本集的公开简介，浏览器可能保存这条记录。", () =>
        {
            if (copy)
            {
                try { Clipboard.SetText(synopsis); }
                catch (ExternalException) { Notify("剪贴板正在使用，请稍后重试。"); return; }
            }
            OpenDetailPage(copy ? translator : translator + "&text=" + encoded);
        });
    }

    private static void OpenDetailPage(string url)
    {
        if (!Uri.TryCreate(url, UriKind.Absolute, out var page) || page.Scheme != "https" || !page.IsDefaultPort ||
            page.UserInfo.Length > 0 || page.IdnHost is not ("bgm.tv" or "www.bing.com" or "www.themoviedb.org")) return;
        try { Process.Start(new ProcessStartInfo(page.AbsoluteUri) { UseShellExecute = true })?.Dispose(); }
        catch (Exception e) when (e is Win32Exception or InvalidOperationException)
        { MessageBox.Show("无法打开浏览器，请检查系统默认浏览器。", "Kazumi"); }
    }
}
