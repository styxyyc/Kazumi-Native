using Microsoft.Win32;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private const string VideoFileFilter = "视频文件|*.mp4;*.m4v;*.mkv;*.mov;*.avi;*.webm;*.ts;*.m2ts;*.mts;*.mpeg;*.mpg;*.wmv;*.flv;*.ogv;*.3gp;*.vob;*.m2v;*.rmvb|所有文件|*.*";
    private PlayerWindow? activePlayer;
    private bool shuttingDown, writeFailed;
    private (Entry Work, int Number)? playFromStart;

    private void RevealPlayer()
    {
        if (activePlayer == null) return;
        if (activePlayer.WindowState == WindowState.Minimized) activePlayer.WindowState = WindowState.Normal;
        activePlayer.Activate();
    }

    private void SavePlayingPosition(Entry work,Episode current)
    {
        if (writeFailed) { Save(); return; }
        try { storage.SavePlayback(library,work,current); }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { Save(); }
    }

    private SourcePlayback PlaybackFor(Entry entry) => new(library, entry, dataRoot)
    {
        Directory = detailOwner == entry && detailSubject == entry.Show.Id
            ? CatalogEpisode.DirectoryFor(entry, detailCatalog) : []
    };

    private void Play(Entry entry, Episode? request = null, IEnumerable<Episode>? confirmed = null, bool fromStart = false, StreamChoice? verified = null)
    {
        var episode = request ?? entry.Suggested ?? new Episode(1, "第 1 集", "");
        fromStart |= playFromStart == (entry, episode.Number);
        playFromStart = null;
        var sources = PlaybackFor(entry);
        if (verified == null && !episode.HasSource && (!sources.Automatic || !SourceDiscovery.Enabled(library).Any()))
        {
            Sources(entry, episode.Number);
            if (fromStart) playFromStart = (entry, episode.Number);
            return;
        }
        if (confirmed != null) sources.Confirmed(confirmed);
        Dismiss();
        if (activePlayer is { } previousPlayer)
        {
            if (previousPlayer.IsPlayingEntry(entry, episode.Number) && confirmed == null && !fromStart)
            {
                if (verified != null) previousPlayer.PlayVerified(verified);
                RevealPlayer();
                return;
            }
            previousPlayer.Close();
            if (activePlayer != null) return;
        }
        var player = new PlayerWindow(entry, episode, library, Save)
        {
            Sources = sources, Checkpoint = SavePlayingPosition, CanLeave = CanLeavePlayer, DataRoot = dataRoot,
            FromStart = fromStart, InitialRoute = verified,
            MoreSources = current =>
            {
                if (WindowState == WindowState.Minimized) WindowState = WindowState.Normal;
                Activate();
                SourceTools(entry, current.Number, null, sources.Suggestions);
                if (activePlayer?.FromStart == true) playFromStart = (entry, current.Number);
            }
        };
        activePlayer = player;
        player.Closed += (_,_) =>
        {
            if (activePlayer != player) return;
            activePlayer = null;
            if (shuttingDown || !IsVisible) return;
            BuildRail();
            Refresh();
            if (player.ManualRequest is { } manual)
            {
                if (WindowState == WindowState.Minimized) WindowState = WindowState.Normal;
                Activate();
                Sources(entry, manual.Number, sources.Suggestions);
                if (player.FromStart) playFromStart = (entry, manual.Number);
            }
        };
        BuildRail();
        player.Show();
        player.Activate();
    }

    private UIElement? settingsSheetOrigin;

    private void CloseSheet(object sender, RoutedEventArgs e) => Dismiss();
    private void Dismiss() => DismissSheet(replacing: false);

    private void DismissSheet(bool replacing)
    {
        if (playFromStart is { } request)
            Dispatcher.InvokeAsync(() => { if (!Shade.IsVisible && playFromStart == request) playFromStart = null; });
        sheetWork.Cancel();
        Shade.Visibility = Visibility.Collapsed;
        Workspace.IsEnabled = true;
        Dialog.Children.Clear();
        if (appearancePending) ApplyAppearance();
        if (!replacing && settingsSheetOrigin is { } origin)
        {
            settingsSheetOrigin = null;
            if (IsActive && origin.IsVisible && origin.IsEnabled && SettingsHost.IsAncestorOf(origin))
                origin.Focus();
        }
    }

    private CancellationToken ShowSheet(string title)
    {
        if (!Shade.IsVisible && SettingsHost.IsKeyboardFocusWithin)
            settingsSheetOrigin = Keyboard.FocusedElement as UIElement;
        DismissSheet(replacing: true);
        toastTimer.Stop();
        Toast.Visibility = Visibility.Collapsed;
        sheetWork.Dispose();
        sheetWork = new();
        SheetTitle.Text = title;
        Workspace.IsEnabled = false;
        Shade.Visibility = Visibility.Visible;
        SheetScroll.ScrollToTop();
        return sheetWork.Token;
    }

    private void Confirm(string title, string message, Action ok)
    {
        ShowSheet(title);
        Dialog.Children.Add(Para(message));
        Dialog.Children.Add(Row(Pill("确认",null,() => { Dismiss(); ok(); },true),Pill("取消",null,Dismiss).Gap(10)).Gap(t:20));
    }

    private static Button Choice(string icon, string name, string note, Action action)
    {
        var line = new DockPanel();
        line.Children.Add(IconOf(icon,20,Amber).Gap(r:15));
        var end = IconOf("right",15,Quiet).Gap(9);
        DockPanel.SetDock(end,Dock.Right);
        line.Children.Add(end);
        var info = new StackPanel();
        info.Children.Add(Text(name,15,bold:true));
        if (!string.IsNullOrEmpty(note)) info.Children.Add(Text(note,13,Muted).Gap(t:4));
        line.Children.Add(info);
        var b = ButtonOf(line,name,action,"#0DFFFFFF");
        b.Padding = new(16,13,16,13);
        b.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        b.ToolTip = name;
        return b.Gap(b:7);
    }

    private TextBox Field(string label, string initial = "", bool focus = false)
    {
        Dialog.Children.Add(Text(label,13,Muted).Gap(0,4,0,6));
        var field = new TextBox { Text = initial };
        AutomationProperties.SetName(field,label);
        Dialog.Children.Add(field.Gap(b:13));
        if (focus) field.Loaded += (_,_) => { field.Focus(); field.SelectAll(); };
        return field;
    }

    internal void Sources(Entry? entry, int? targetNumber = null, IReadOnlyList<RuleHit>? suggestions = null)
    {
        if (entry == null)
        {
            ShowSheet("添加媒体");
            Dialog.Children.Add(Choice("file","选择视频","选择单个文件或多集视频",() => PickFiles(null)));
            Dialog.Children.Add(Choice("folder","导入文件夹","读取这一层的剧集和同名字幕",() => PickFolder(null)));
            Dialog.Children.Add(Choice("link","播放链接","使用你有权访问的 HTTPS 视频地址",() => Link(null)));
            Dialog.Children.Add(Choice("play","播放测试片","暮色湖畔  ·  40 秒  ·  静音",() => Play(demo)));
            return;
        }
        int number = targetNumber ?? entry.Suggested?.Number ?? 1;
        if (activePlayer?.IsPlayingEntry(entry, number) == true)
        {
            Dismiss();
            RevealPlayer();
            activePlayer?.OpenSources();
            return;
        }
        if (!entry.Private && library.AutoMatch && SourceDiscovery.Enabled(library).Any() ||
            entry.Find(number)?.HasSource == true)
            SourceList(entry, number, targetNumber, suggestions);
        else SourceTools(entry, number, targetNumber, suggestions);
    }

    private async void SourceList(Entry entry, int number, int? targetNumber, IReadOnlyList<RuleHit>? suggestions)
    {
        var ct = ShowSheet($"切换来源 · {DetailEpisodeLabel(entry, number)}");
        var target = entry.Find(number) ?? new Episode(number, $"第 {number} 集", "");
        var sources = PlaybackFor(entry);
        var summary = Text("正在检测可用来源…", 13, Muted);
        var heading = new DockPanel();
        var refresh = Tool("repeat", "重新检测", () => SourceList(entry, number, targetNumber, suggestions), 30, 15);
        DockPanel.SetDock(refresh, Dock.Right);
        heading.Children.Add(refresh);
        DockPanel.SetDock(summary, Dock.Right);
        heading.Children.Add(summary.Gap(8,0,6));
        heading.Children.Add(Text(entry.Show.Title, 14, Muted));
        Dialog.Children.Add(heading.Gap(b:10));
        var rows = new StackPanel();
        Dialog.Children.Add(rows);
        var tools = Pill("更多来源", null, () => SourceTools(entry, number, targetNumber, suggestions));
        Dialog.Children.Add(tools.Gap(t:14));
        int count = 0;
        using var limit = CancellationTokenSource.CreateLinkedTokenSource(ct);
        limit.CancelAfter(TimeSpan.FromSeconds(35));
        try
        {
            long point = library.Resume && playFromStart != (entry, number) ? target.Resume : 0;
            await foreach (var route in sources.Reachable(target, point, point > 0 ? target.Duration : 0,
                null, true, _ => { }, limit.Token))
            {
                if (limit.IsCancellationRequested) return;
                var selected = route.Choice.Source with { AutoMatched = false };
                var body = new DockPanel();
                var timing = Text(route.Timing, 13, Muted).Gap(14);
                DockPanel.SetDock(timing, Dock.Right);
                body.Children.Add(timing);
                var size = Text(route.Quality, 13, Muted).Gap(10);
                DockPanel.SetDock(size, Dock.Right);
                body.Children.Add(size);
                body.Children.Add(IconOf("play", 15, Amber).Gap(r:12));
                body.Children.Add(Text(selected.Description, 14, bold:true));
                var option = ButtonOf(body, $"播放 {selected.Description}  {route.Quality}  {route.Timing}",
                    () => Play(entry, target, verified: route.Choice with { Source = selected }));
                option.ToolTip = selected.Description;
                option.HorizontalContentAlignment = HorizontalAlignment.Stretch;
                option.Padding = new Thickness(10, 12, 12, 12);
                rows.Children.Add(option);
                summary.Text = $"已找到 {++count} 个 · 检测中";
            }
        }
        catch (Exception ex) when (SourceDiscovery.Recoverable(ex)) { }
        finally
        {
            if (!ct.IsCancellationRequested)
            {
                summary.Text = $"{count} 个可用";
                if (count == 0)
                {
                    rows.Children.Add(Para("暂时没有能出画的来源。可以手动搜索或添加本地视频。"));
                    var clients = SourceDiscovery.Enabled(library).ToList();
                    if (clients.Count > 0)
                        rows.Children.Add(Pill("手动搜索", "search", () => ManualSearch(entry, number, clients, suggestions), true).Gap(t:14));
                }
            }
        }
    }

    private void SourceTools(Entry entry, int n, int? targetNumber, IReadOnlyList<RuleHit>? suggestions)
    {
        ShowSheet($"更多来源 · {DetailEpisodeLabel(entry, n)}");
        var enabled = SourceDiscovery.Enabled(library).ToList();
        void Back() => SourceTools(entry, n, targetNumber, suggestions);
        if (enabled.Count != 0)
            Dialog.Children.Add(Choice("search", "手动搜索", "", () => ManualSearch(entry, n, enabled, suggestions)));
        if (!entry.Private && enabled.Count == 0)
        {
            Action? play = library.AutoMatch && entry.Find(n)?.HasSource != true
                ? () => Play(entry, entry.Find(n) ?? new Episode(n, $"第 {n} 集", "")) : null;
            Dialog.Children.Add(Choice("link", "直连规则", "安装后即可自动选源", () => QuickRules(Back, play)));
            Dialog.Children.Add(Choice("folder", "规则仓库", "浏览在线规则", () => OpenRuleCatalog(Back)));
        }
        Dialog.Children.Add(Choice("file", "选择视频", "", () => PickFiles(entry, targetNumber)));
        Dialog.Children.Add(Choice("folder", "导入文件夹", "", () => PickFolder(entry)));
        Dialog.Children.Add(Choice("link", "播放链接", "", () => Link(entry, n)));
        if (entry.Find(n) is { HasSource: true } ep)
            Dialog.Children.Add(Choice("repeat", "管理本集来源", "调整首选、重新定位或移除", () => ManageEpisode(entry, ep)));
        if (targetNumber == null && entry.Items.Count > 1)
            Dialog.Children.Add(Choice("repeat", "管理其他集", "", () => PickEpisodeSource(entry)));
        if (entry.Items.Any(x => x.Sources.Any(s => s.Online)))
            Dialog.Children.Add(Choice("download", "选集下载", "", () => DownloadEpisodes(entry, n)));
        Dialog.Children.Add(Choice("setup", "视频源规则", "", () => ManageRules(Back)));
        if (entry.Find(n)?.HasSource == true || enabled.Count > 0 && !entry.Private && library.AutoMatch)
            Dialog.Children.Add(Pill("返回选源", "back", () => Sources(entry, n, suggestions)).Gap(t:8));
    }

    private void PickFiles(Entry? target, int? targetNumber = null)
    {
        var picker = new OpenFileDialog { Multiselect = true, Title = "选择视频",
            Filter = VideoFileFilter };
        if (picker.ShowDialog(this) == true) Import(picker.FileNames,target,targetNumber);
    }

    private void PickFolder(Entry? target)
    {
        var picker = new OpenFolderDialog { Title = "选择单季视频文件夹" };
        if (picker.ShowDialog(this) == true) Import([picker.FolderName],target);
    }

    private async void Import(string[] paths, Entry? target, int? targetNumber = null)
    {
        var ct = ShowSheet("正在识别剧集");
        Dialog.Children.Add(Pill("取消",null,Dismiss));
        try
        {
            var items = await Task.Run(() => MediaImport.Scan(paths,ct),ct);
            if (ct.IsCancellationRequested) return;
            if (items.Any(item => Copies.ManagedPath(item.Path)))
            {
                Dismiss();
                Notify("请选择原文件。媒体库副本和离线文件请从空间管理打开。");
                return;
            }
            if (items.Count == 0) { Dismiss(); Notify("没有找到视频，请直接选择包含视频的文件夹。"); return; }
            if (target == null && items.Count == 1)
            {
                var existing = library.Entries.FirstOrDefault(x => x.Items.Any(e =>
                    e.Sources.Any(s => string.Equals(s.Address,items[0].Path,StringComparison.OrdinalIgnoreCase))));
                if (existing != null) { Dismiss(); Open(existing); return; }
            }
            ReviewImport(items, target, targetNumber);
        }
        catch (OperationCanceledException) { }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or ArgumentException)
        { if (!ct.IsCancellationRequested) { Dismiss(); Notify("无法读取所选目录或视频。"); } }
    }

    private static Button SubtitlePicker(ImportItem item, IDictionary<string, string?> selected, Action? changed = null)
    {
        var label = Text("", 12, Amber);
        label.MaxWidth = 124;
        var button = ButtonOf(Row(label, IconOf("down", 12, Amber).Gap(5)), $"第 {item.Number} 集字幕", null, AccentFill);
        button.Padding = new Thickness(9, 5, 9, 5);
        button.Margin = new Thickness(8, 0, 2, 0);
        button.Click += (_, _) =>
        {
            var list = new StackPanel();
            var popup = new System.Windows.Controls.Primitives.Popup
            {
                PlacementTarget = button, Placement = System.Windows.Controls.Primitives.PlacementMode.Bottom,
                StaysOpen = false, AllowsTransparency = true,
                Child = new Border
                {
                    Background = Ink(Surface), Padding = new(6), CornerRadius = new(10),
                    BorderBrush = Ink(Hairline), BorderThickness = new(1),
                    Child = new ScrollViewer
                    {
                        Content = list, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                        MaxHeight = 240, MaxWidth = 340
                    }
                }
            };
            foreach (string? file in item.SubtitleOptions.Cast<string?>().Prepend(null))
            {
                string title = file == null ? "不导入字幕" : Path.GetFileName(file);
                var option = ButtonOf(Text(title, 13), title, () =>
                {
                    selected[item.Path] = file;
                    Update();
                    popup.IsOpen = false;
                    button.Focus();
                    changed?.Invoke();
                }, selected[item.Path] == file ? AccentFill : "#00000000");
                option.Padding = new(10, 7, 10, 7);
                option.HorizontalContentAlignment = HorizontalAlignment.Left;
                option.ToolTip = title;
                list.Children.Add(option);
            }
            popup.PreviewKeyDown += (_, e) =>
            {
                if (e.Key == Key.Escape) { popup.IsOpen = false; button.Focus(); e.Handled = true; }
            };
            popup.IsOpen = true;
            list.Children[0].Focus();
        };
        Update();
        return button;
        void Update()
        {
            var path = selected[item.Path];
            label.Text = path == null ? "不导入字幕" : Path.GetFileName(path);
            button.ToolTip = path ?? label.Text;
            AutomationProperties.SetItemStatus(button, label.Text);
        }
    }

    private void Bind(Entry entry, IEnumerable<Episode> episodes, string source, bool play, int? requested = null)
    {
        var rows = episodes.ToList();
        try { entry.Bind(rows, source); }
        catch (InvalidDataException ex) { Notify(ex.Message); return; }
        library.Store(entry);
        Save();
        Dismiss();
        Open(entry);
        if (play) Play(entry, entry.Find(requested ?? rows[0].Number), rows);
    }

    private void Link(Entry? target, int number = 1)
    {
        ShowSheet("播放链接");
        var name = target == null ? Field("作品名称","网络视频") : null;
        var slot = Field("绑定到第几集",number.ToString());
        var address = Field("HTTPS 视频地址",focus:true);
        Dialog.Children.Add(Para("请使用可信来源。播放地址连同参数会保存在本机媒体库，请勿填入密码或其他敏感凭据。").Gap(b:18));
        Dialog.Children.Add(Pill("保存并播放","play",() =>
        {
            var title = name?.Text.Trim() ?? target!.Show.Title;
            if (string.IsNullOrWhiteSpace(title)) { Notify("请填写作品名称。"); return; }
            if (!int.TryParse(slot.Text, out var n) || n is < 1 or > 99999) { Notify("请核对集号。"); return; }
            if (!RuleClient.PublicHttps(address.Text.Trim(), out var uri) || uri == null)
            { Notify("请输入有效的 HTTPS 视频地址。"); return; }
            Bind(target ?? library.Create(title),[new(n,$"第 {n} 集",uri.AbsoluteUri)],"网络链接",true);
        },true));
    }

}
