using Microsoft.Win32;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private PlayerWindow? activePlayer;
    private bool shuttingDown, writeFailed;

    private void RevealPlayer()
    {
        if (activePlayer == null) return;
        if (activePlayer.WindowState == WindowState.Minimized) activePlayer.WindowState = WindowState.Normal;
        activePlayer.Activate();
    }

    private void Play(Entry entry, Episode? request = null, IEnumerable<Episode>? confirmed = null)
    {
        var episode = request ?? entry.Suggested ?? new Episode(1, "第 1 集", "");
        var sources = new SourcePlayback(library, entry, dataRoot);
        if (!episode.HasSource && (!sources.Automatic || !SourceDiscovery.Enabled(library).Any()))
        { Sources(entry, episode.Number); return; }
        if (confirmed != null) sources.Confirmed(confirmed);
        Dismiss();
        if (activePlayer is { } previousPlayer)
        {
            if (previousPlayer.IsPlayingEntry(entry, episode.Number) && confirmed == null) { RevealPlayer(); return; }
            previousPlayer.Close();
            if (activePlayer != null) return;
        }
        var player = new PlayerWindow(entry, episode, library, Save) { Sources = sources, CanLeave = CanLeavePlayer };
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
            }
        };
        BuildRail();
        player.Show();
        player.Activate();
    }

    private void CloseSheet(object sender, RoutedEventArgs e) => Dismiss();
    private void Dismiss()
    {
        sheetWork.Cancel();
        Shade.Visibility = Visibility.Collapsed;
        Shell.IsEnabled = true;
        Dialog.Children.Clear();
        if (appearancePending) ApplyAppearance();
    }

    private CancellationToken ShowSheet(string title)
    {
        Dismiss();
        sheetWork.Dispose();
        sheetWork = new();
        SheetTitle.Text = title;
        Shell.IsEnabled = false;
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

    private void Sources(Entry? entry, int? targetNumber = null, IReadOnlyList<RuleHit>? suggestions = null)
    {
        int n = targetNumber ?? entry?.Suggested?.Number ?? 1;
        ShowSheet(entry == null ? "添加媒体" : $"选择来源 · {DetailEpisodeLabel(entry, n)}");
        if (entry != null)
        {
            Dialog.Children.Add(Para(entry.Show.Title).Gap(b:12));
            if (entry.Find(n) is { HasSource:true } ep)
                Dialog.Children.Add(Choice("repeat", $"本集的 {ep.Sources.Count} 个来源", "切换、设为首选或移除单个来源", () => ManageEpisode(entry, ep)));
            var enabled = SourceDiscovery.Enabled(library).ToList();
            if (enabled.Count != 0)
            {
                Dialog.Children.Add(Choice("search", "跨站搜索", $"按顺序检索 {enabled.Count} 个已启用的来源", () => ManualSearch(entry, n, enabled, suggestions)));
                if (!entry.Private)
                    Dialog.Children.Add(Choice("play", "尝试自动匹配", "仅使用能唯一确认片名和集号的线路", () =>
                    {
                        if (!library.AutoMatch) { Notify("请先在设置中打开自动匹配。"); return; }
                        Play(entry, new Episode(n, $"第 {n} 集", ""));
                    }));
            }
            Dialog.Children.Add(Choice("setup", "视频源规则", "导入、调整顺序或从仓库安装", () => ManageRules(() => Sources(entry, n))));
        }
        Dialog.Children.Add(Choice("file","选择视频","选择单个文件或多集视频",() => PickFiles(entry,targetNumber)));
        Dialog.Children.Add(Choice("folder","导入文件夹","读取这一层的剧集和同名字幕",() => PickFolder(entry)));
        Dialog.Children.Add(Choice("link","播放链接","使用你有权访问的 HTTPS 视频地址",() => Link(entry,n)));
        if (entry == null) Dialog.Children.Add(Choice("play","播放测试片","暮色湖畔  ·  40 秒  ·  静音",() => Play(demo)));
        if (entry != null && targetNumber == null && entry.Items.Count > 1)
            Dialog.Children.Add(Choice("repeat", "管理其他集", "逐集调整来源和首选项", () => PickEpisodeSource(entry)));
    }

    private void PickFiles(Entry? target, int? targetNumber = null)
    {
        var picker = new OpenFileDialog { Multiselect = true, Title = "选择视频",
            Filter = "视频文件|*.mp4;*.m4v;*.mkv;*.mov;*.avi;*.webm;*.ts;*.m2ts;*.mts;*.mpeg;*.mpg;*.wmv;*.flv;*.ogv;*.3gp;*.vob;*.m2v|所有文件|*.*" };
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
            if (items.Count == 0) { Dismiss(); Notify("没有找到视频，请直接选择包含视频的文件夹。"); return; }
            if (targetNumber.HasValue && items.Count == 1) items[0] = items[0] with { Number = targetNumber.Value };
            if (target == null && items.Count == 1)
            {
                var existing = library.Entries.FirstOrDefault(x => x.Items.Any(e =>
                    e.Sources.Any(s => string.Equals(s.Address,items[0].Path,StringComparison.OrdinalIgnoreCase))));
                if (existing != null) { Dismiss(); Open(existing); return; }
            }
            ShowSheet("核对剧集");
            var name = target == null ? Field("作品名称", MediaImport.SuggestTitle(items)) : null;
            if (target != null) Dialog.Children.Add(Text(target.Show.Title,16,bold:true).Gap(b:10));
            Dialog.Children.Add(Para($"共 {items.Count} 集，匹配 {items.Count(e => e.Subtitle != null)} 个字幕。只记录文件位置，请保留原文件。" +
                (target?.Items.Count > 0 ? " 同集已有的来源与观看进度会保留。" : "")).Gap(b:13));
            var list = new StackPanel();
            foreach (var item in items)
            {
                var row = new DockPanel();
                row.Children.Add(Text(item.Number.ToString("00"),14,Amber,true).Gap(2,0,13));
                if (item.Subtitle != null)
                {
                    var label = Text("字幕",12,Muted).Gap(10,0,6);
                    DockPanel.SetDock(label,Dock.Right);
                    row.Children.Add(label);
                }
                var file = Text(Path.GetFileName(item.Path));
                file.ToolTip = item.Path;
                row.Children.Add(file);
                list.Children.Add(row.Gap(0,6,0,6));
            }
            Dialog.Children.Add(new ScrollViewer { Content = list, MaxHeight = 210, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });
            Dialog.Children.Add(Row(Pill("导入并播放","play",() => Commit(true),true),Pill("仅入库",null,() => Commit(false)).Gap(10)).Gap(t:20));

            void Commit(bool play)
            {
                var title = name?.Text.Trim() ?? target!.Show.Title;
                if (title.Length == 0) { Notify("请填写作品名称。"); return; }
                Bind(target ?? library.Create(title),items.Select(x => new Episode(x.Number,x.Name,x.Path,x.Subtitle)), "本地视频",play);
            }
        }
        catch (OperationCanceledException) { }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or ArgumentException)
        { if (!ct.IsCancellationRequested) { Dismiss(); Notify("无法读取所选目录或视频。"); } }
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
