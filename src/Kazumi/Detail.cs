using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media.Effects;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private Entry? detailOwner;
    private int detailSubject, detailPageIndex = -1, detailPreferred;
    private bool detailExpanded, detailReversed, detailGrid;
    private bool detailAttempted, detailFailed, detailWasOnline;
    private CancellationTokenSource? detailWork;
    private IReadOnlyList<CatalogEpisode> detailCatalog = [];

    private string DetailEpisodeLabel(Entry entry, int number) =>
        detailOwner == entry && detailSubject == entry.Show.Id &&
        CatalogEpisode.DirectoryFor(entry, detailCatalog).FirstOrDefault(ep => ep.Number == number) is { } ep
            ? ep.FullLabel : $"第 {number} 集";

    private void ResetDetail()
    {
        if (detailOwner == null) return;
        detailOwner = null;
        ResetDetailInfo();
        ResetDetailArtwork();
        detailWork?.Cancel();
        detailWork = null;
        detailAttempted = detailFailed = detailExpanded = detailReversed = false;
        detailPageIndex = -1;
        detailCatalog = [];
    }

    private async void LoadDetailEpisodes(Entry entry)
    {
        if (entry.Show.Id <= 0 || !library.Online || detailWork != null) return;
        using var work = CancellationTokenSource.CreateLinkedTokenSource(network.Token);
        detailWork = work;
        detailAttempted = true;
        detailFailed = false;
        int subject = entry.Show.Id;
        // Leave the current render pass before applying even a warm disk cache.
        await Task.Yield();
        try
        {
            var episodes = await catalog.EpisodesAsync(subject, work.Token);
            if (work.IsCancellationRequested || details != entry || entry.Show.Id != subject) return;
            detailCatalog = episodes;
        }
        catch (OperationCanceledException)
        {
            // A full refresh (F5) swaps the network token without leaving this entry.
            if (detailWork != work || network.IsCancellationRequested || !IsLoaded) return;
            detailAttempted = false;
        }
        catch (HttpRequestException)
        {
            if (work.IsCancellationRequested || details != entry || entry.Show.Id != subject) return;
            detailFailed = true;
        }
        finally
        {
            if (detailWork == work) detailWork = null;
        }
        Refresh();
    }

    private void DetailPage(Entry entry)
    {
        var show = entry.Show;
        if (entry != detailOwner || show.Id != detailSubject || detailWasOnline != library.Online)
        {
            ResetDetail();
            detailOwner = entry;
            detailSubject = show.Id;
            detailWasOnline = library.Online;
        }
        if (!detailAttempted) LoadDetailEpisodes(entry);
        LoadDetailInfo(entry);
        LoadDetailArtwork(entry);

        var episodes = CatalogEpisode.DirectoryFor(entry, detailCatalog);
        var preferred = entry.PreferredNumber(episodes);
        var current = episodes.FirstOrDefault(x => x.Number == preferred) ?? new(preferred, preferred.ToString());
        if (detailPreferred != preferred)
        {
            detailPreferred = preferred;
            detailPageIndex = -1;
        }

        Page.Children.Add(DetailHero(entry, current, episodes.Count));
        if (!string.IsNullOrWhiteSpace(show.Summary)) Page.Children.Add(DetailSynopsis(show.Summary));
        if (show.Id == 0) return;
        DetailShortcuts(entry);

        var section = new StackPanel().Gap(Inset, 25, Inset);
        Page.Children.Add(section);
        DetailEpisodes(section, entry, episodes, current);
        DetailPeople(entry);

        var actions = new WrapPanel().Gap(Inset, 26, Inset);
        if (entry.Private)
            actions.Children.Add(Pill("整理本地作品", "folder", () => ManageLocal(entry)).Gap(r: 12, b: 6));
        if (entry.HasSources)
            actions.Children.Add(Pill("移除播放来源", "trash", () => Confirm("移除播放来源",
                "移除所有播放来源，保留进度、追番及磁盘上的原文件。", () =>
                {
                    entry.Unbind();
                    library.Store(entry);
                    Save();
                    Back();
                })));
        if (actions.Children.Count > 0) Page.Children.Add(actions);
    }

    private Grid DetailHero(Entry entry, CatalogEpisode current, int count)
    {
        var show = entry.Show;
        bool wide = Interior >= 675;
        var hero = new Grid
        {
            UseLayoutRounding = true,
            SnapsToDevicePixels = true,
            MinHeight = wide ? Math.Clamp(ActualHeight * .46, 332, 410) : Math.Clamp(ActualHeight * .45, 260, 330)
        };
        Backdrop(hero, show);
        hero.Children.Add(new Border { Background = Ink("#27000000") });
        hero.Children.Add(new Border
        {
            Height = wide ? 137 : 115,
            Margin = new(0, 0, 0, -1),
            VerticalAlignment = VerticalAlignment.Bottom,
            Background = Ink(Base),
            OpacityMask = Fade(false, (0, "#00000000"), (.15, "#14000000"), (.55, "#BD000000"), (.94, "#FF000000"), (1, "#FF000000"))
        });

        var content = new StackPanel { VerticalAlignment = VerticalAlignment.Bottom }.Gap(Inset, 55, Inset, 12);
        var header = new DockPanel();
        if (show.Image.Length > 0 && show.Id != 0)
        {
            var cover = new Border
            {
                Width = wide ? 150 : 96,
                Height = wide ? 215 : 138,
                CornerRadius = new(11),
                VerticalAlignment = VerticalAlignment.Bottom,
                Background = Ink("#33282D35"),
                Effect = new DropShadowEffect { BlurRadius = 22, ShadowDepth = 6, Direction = 270, Opacity = .34 }
            };
            LoadCover(cover, show, false);
            header.Children.Add(cover.Gap(r: wide ? 25 : 16));
        }

        var titleGroup = new StackPanel
        {
            VerticalAlignment = VerticalAlignment.Bottom,
            Effect = new DropShadowEffect { BlurRadius = 7, ShadowDepth = 1, Direction = 270, Opacity = .68 }
        };
        var title = Para(show.Title, wide ? 26 : 21, "#FFFFFF");
        title.FontWeight = FontWeights.Bold;
        title.LineHeight = wide ? 34 : 28;
        title.MaxHeight = 3 * title.LineHeight;
        title.ToolTip = show.Title;
        titleGroup.Children.Add(title);
        if (show.Original.Length > 0 && show.Original != show.Title)
            titleGroup.Children.Add(Text(show.Original, 13, "#DEFFFFFF").Gap(t: 7));
        if (show.Id < 0 && entry.Current is { } item)
        {
            var kind = !item.HasSource ? "待绑定" : item.Online ? "网络视频" :
                Path.GetExtension(item.Source).TrimStart('.').ToUpperInvariant();
            titleGroup.Children.Add(Text($"{kind}   ·   {entry.Items.Count} 集", 13, "#EEFFFFFF", true).Gap(t: 9));
        }
        else
        {
            titleGroup.Children.Add(Meta(show).Gap(t: 9));
            var facts = new List<string>();
            if (show.Rank > 0) facts.Add($"排名 #{show.Rank}");
            if (show.Votes > 0) facts.Add($"{show.Votes:N0} 人评分");
            if (show.Studio.Length > 0) facts.Add(show.Studio);
            if (facts.Count > 0)
            {
                var note = Text(string.Join("   ·   ", facts), 12, "#EEFFFFFF");
                note.ToolTip = note.Text;
                titleGroup.Children.Add(note.Gap(t: 8));
            }
        }
        header.Children.Add(titleGroup);
        content.Children.Add(header);
        content.Children.Add(DetailActions(entry, current, count).Gap(t: wide ? 34 : 25));
        hero.Children.Add(content);
        return hero;
    }

    private DockPanel DetailActions(Entry entry, CatalogEpisode current, int count)
    {
        var bar = new DockPanel { Width = Math.Min(530, Interior), HorizontalAlignment = HorizontalAlignment.Left };
        if (entry.Show.Id != 0)
        {
            var source = Tool("screen", entry.HasSources ? "换源" : "选择来源", () => Sources(entry), 50, 21);
            source.SetResourceReference(StyleProperty, "Rounded");
            source.Background = Ink(Dark ? "#EC38393C" : "#EFFFFFFF");
            source.ToolTip = "选择或更换视频源";
            DockPanel.SetDock(source, Dock.Right);
            bar.Children.Add(source.Gap(l: 12));
            var follow = Pill(entry.Following ? "已追番" : "追番", entry.Following ? "check" : "plus",
                () => Follow(entry), active: entry.Following);
            follow.Background = source.Background;
            follow.Height = 50;
            follow.Padding = new(16, 0, 16, 0);
            DockPanel.SetDock(follow, Dock.Right);
            bar.Children.Add(follow.Gap(l: 12));
        }
        var ep = entry.Find(current.Number);
        var resume = ep?.Resume > 0 && library.Resume;
        var caption = resume ? "续播" + current.Label : count > 1 ? "播放" + current.Label : "播放";
        var play = Pill(caption, "play", () => PlayDetailEpisode(entry, current), true);
        AutomationProperties.SetName(play, "播放");
        play.Height = 50;
        play.Padding = new(6, 0, 6, 0);
        play.ToolTip = current.FullLabel + (resume ? "  ·  " + Clock(ep!.Resume) : "");
        bar.Children.Add(play);
        return bar;
    }

    private void PlayDetailEpisode(Entry entry, CatalogEpisode episode, bool fromStart = false)
    {
        // Keep the underlying Episode instance for any existing progress, file, binding or subtitle.
        var item = entry.Find(episode.Number) ?? new Episode(episode.Number,
            episode.Title.Length != 0 ? episode.Title : episode.Label, "");
        Play(entry, item, fromStart: fromStart);
    }

    private FrameworkElement DetailSynopsis(string text)
    {
        var summary = Para(string.Join("\n", text.Split('\n', StringSplitOptions.TrimEntries |
            StringSplitOptions.RemoveEmptyEntries)), 13, Pale);
        summary.LineHeight = 21;
        var container = new DockPanel();
        var toggle = Text("", 12, Amber, true).Gap(l: 15);
        toggle.VerticalAlignment = VerticalAlignment.Bottom;
        DockPanel.SetDock(toggle, Dock.Right);
        container.Children.Add(toggle);
        container.Children.Add(summary);
        var button = ButtonOf(container, "展开简介", null);
        button.Click += (_, _) => { detailExpanded = !detailExpanded; Display(); };
        button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        button.HorizontalAlignment = HorizontalAlignment.Left;
        button.MaxWidth = Math.Min(875, Interior);
        Display();
        return button.Gap(Inset, 20, Inset);

        void Display()
        {
            var expandable = text.Length > 60 || text.Count(c => c == '\n') > 1;
            toggle.Visibility = expandable ? Visibility.Visible : Visibility.Collapsed;
            toggle.Text = detailExpanded ? "收起简介" : "展开简介";
            summary.MaxHeight = detailExpanded || !expandable ? double.PositiveInfinity :
                summary.LineHeight * (Interior >= 675 ? 2 : 3);
            AutomationProperties.SetName(button, expandable ? toggle.Text : summary.Text);
            button.IsHitTestVisible = button.Focusable = expandable;
        }
    }
}
