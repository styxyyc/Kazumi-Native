using Microsoft.Win32;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private void Play(Entry entry, Episode? request = null)
    {
        var ep = request ?? entry.Suggested;
        if (ep == null) { Sources(entry); return; }
        Dismiss();
        new PlayerWindow(entry,ep,library,Save) { Owner = this }.ShowDialog();
        Refresh();
    }

    private void CloseSheet(object sender, RoutedEventArgs e) => Dismiss();
    private void Dismiss()
    {
        sheetWork.Cancel();
        Shade.Visibility = Visibility.Collapsed;
        Shell.IsEnabled = true;
        Dialog.Children.Clear();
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

    private void Sources(Entry? entry)
    {
        ShowSheet(entry == null ? "添加媒体" : "选择来源 · " + entry.Show.Title);
        if (entry?.Items.Count > 0) Dialog.Children.Add(Para("确认后替换当前来源，按集号保留进度。原文件不受影响。").Gap(b:12));
        Dialog.Children.Add(Choice("file","选择视频","选择单个文件或多集视频",() => PickFiles(entry)));
        Dialog.Children.Add(Choice("folder","导入文件夹","读取这一层的剧集和同名字幕",() => PickFolder(entry)));
        Dialog.Children.Add(Choice("link","播放链接","使用你有权访问的 HTTPS 视频地址",() => Link(entry)));
        if (entry != null)
        {
            var client = InstalledRule();
            Dialog.Children.Add(Choice("search",client?.Name ?? "导入视频源规则",client != null ? "用这个规则搜索片名" : "支持 API 10 JSON 直链规则",() =>
            {
                if (client != null) RuleSearch(entry,client);
                else AddRule(() => Sources(entry));
            }));
        }
        else Dialog.Children.Add(Choice("play","播放测试片","暮色湖畔  ·  40 秒  ·  静音",() => Play(demo)));
    }

    private void PickFiles(Entry? target)
    {
        var picker = new OpenFileDialog { Multiselect = true, Title = "选择视频",
            Filter = "视频文件|*.mp4;*.m4v;*.mkv;*.mov;*.avi;*.webm;*.ts;*.m2ts;*.mts;*.mpeg;*.mpg;*.wmv;*.flv;*.ogv;*.3gp;*.vob;*.m2v|所有文件|*.*" };
        if (picker.ShowDialog(this) == true) Import(picker.FileNames,target);
    }

    private void PickFolder(Entry? target)
    {
        var picker = new OpenFolderDialog { Title = "选择单季视频文件夹" };
        if (picker.ShowDialog(this) == true) Import([picker.FolderName],target);
    }

    private async void Import(string[] paths, Entry? target)
    {
        var ct = ShowSheet("正在识别剧集");
        Dialog.Children.Add(Pill("取消",null,Dismiss));
        try
        {
            var items = await Task.Run(() => MediaImport.Scan(paths,ct),ct);
            if (ct.IsCancellationRequested) return;
            if (items.Count == 0) { Dismiss(); Notify("没有找到视频，请直接选择包含视频的文件夹。"); return; }
            if (target == null && items.Count == 1)
            {
                var existing = library.Entries.FirstOrDefault(x => x.Items.Any(e =>
                    string.Equals(e.Source,items[0].Path,StringComparison.OrdinalIgnoreCase)));
                if (existing != null) { Dismiss(); Open(existing); return; }
            }
            ShowSheet("核对剧集");
            var name = target == null ? Field("作品名称", MediaImport.SuggestTitle(items)) : null;
            if (target != null) Dialog.Children.Add(Text(target.Show.Title,16,bold:true).Gap(b:10));
            Dialog.Children.Add(Para($"共 {items.Count} 集，匹配 {items.Count(e => e.Subtitle != null)} 个字幕。只记录文件位置，请保留原文件。" +
                (target?.Items.Count > 0 ? " 确认后将替换原有来源。" : "")).Gap(b:13));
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

    private void Bind(Entry entry, IEnumerable<Episode> episodes, string source, bool play)
    {
        entry.Bind(episodes,source);
        library.Store(entry);
        Save();
        Dismiss();
        Open(entry);
        if (play) Play(entry);
    }

    private void Link(Entry? target)
    {
        ShowSheet("播放链接");
        var name = target == null ? Field("作品名称","网络视频") : null;
        var address = Field("HTTPS 视频地址",focus:true);
        Dialog.Children.Add(Para("请使用可信来源。播放地址连同参数会保存在本机媒体库，请勿填入密码或其他敏感凭据。").Gap(b:18));
        Dialog.Children.Add(Pill("保存并播放","play",() =>
        {
            var title = name?.Text.Trim() ?? target!.Show.Title;
            if (string.IsNullOrWhiteSpace(title)) { Notify("请填写作品名称。"); return; }
            if (!Uri.TryCreate(address.Text.Trim(), UriKind.Absolute, out var uri) || uri.Scheme != "https" || uri.UserInfo != "")
            { Notify("请输入有效的 HTTPS 视频地址。"); return; }
            Bind(target ?? library.Create(title),[new(1,title,uri.AbsoluteUri)],"网络链接",true);
        },true));
    }

    private RuleClient? InstalledRule()
    {
        try { return library.Rule == null ? null : new RuleClient(library.Rule); }
        catch (InvalidDataException) { return null; }
    }

    private void AddRule(Action complete)
    {
        var picker = new OpenFileDialog { Title = "选择 Kazumi 直链规则",Filter = "JSON 规则|*.json" };
        if (picker.ShowDialog(this) != true) return;
        try
        {
            if (new FileInfo(picker.FileName).Length > 256*1024) throw new InvalidDataException("规则文件过大。");
            var json = File.ReadAllText(picker.FileName);
            var rule = new RuleClient(json);
            Confirm("导入 " + rule.Name, "请仅使用可信规则。导入后会替换已安装的规则。搜索时会把你确认的关键词发送给规则指定的网站，播放时将访问对方提供的地址。", () =>
            {
                library.Rule = json;
                Save();
                complete();
            });
        }
        catch (InvalidDataException ex) { Notify(ex.Message); }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { Notify("无法读取此规则文件。"); }
    }

    private void RuleSearch(Entry entry, RuleClient client)
    {
        ShowSheet(client.Name);
        var key = Field("搜索关键词",entry.Show.Id > 0 ? entry.Show.Title : "",true);
        Dialog.Children.Add(Para("仅将输入的关键词发送给此规则对应的站点。").Gap(b:12));
        Dialog.Children.Add(Pill("搜索","search",Submit,true));
        key.KeyDown += (_,e) => { if (e.Key == Key.Enter) Submit(); };

        void Submit()
        {
            var term = key.Text.Trim();
            if (term.Length == 0) { Notify("请输入关键词。"); return; }
            WithRule("选择匹配结果",async ct =>
            {
                var found = await client.SearchAsync(term,ct);
                if (ct.IsCancellationRequested) return;
                Dialog.Children.Clear();
                if (found.Count == 0) Dialog.Children.Add(Para("没有找到匹配的结果。").Gap(b:12));
                Dialog.Children.Add(Choice("back","修改关键词","",() => RuleSearch(entry,client)));
                foreach (var match in found)
                    Dialog.Children.Add(Choice("screen",match.Title,"",() => Lines(match)));
            });
        }

        void Lines(MatchResult match) => WithRule("选择线路",async ct =>
        {
            var lines = await client.EpisodesAsync(match.Key,ct);
            if (ct.IsCancellationRequested) return;
            Dialog.Children.Clear();
            if (lines.Count == 0) Dialog.Children.Add(Para("没有可用的 HTTPS 直链。"));
            foreach (var line in lines.Where(x => x.Episodes.Count > 0))
                Dialog.Children.Add(Choice("link",line.Title, $"{line.Episodes.Count} 集 · {match.Title}", () =>
                    Confirm("绑定播放线路", $"将 {line.Episodes.Count} 集绑定到《{entry.Show.Title}》，按线路顺序编号，替换旧来源。请确认你有权访问。", () =>
                        Bind(entry,line.Episodes.Select((e,i) => new Episode(i+1,e.Title,e.Url)),client.Name,false))));
        });
    }

    private async void WithRule(string title,Func<CancellationToken,Task> work)
    {
        var ct = ShowSheet(title);
        Dialog.Children.Add(Para("正在请求来源…"));
        try { await work(ct); }
        catch (Exception ex) when (ex is InvalidDataException or HttpRequestException or TimeoutException or OperationCanceledException or ArgumentException)
        {
            if (ct.IsCancellationRequested) return;
            Dialog.Children.Clear();
            Dialog.Children.Add(Para("无法读取来源，请检查网络或规则格式。").Gap(b:16));
            Dialog.Children.Add(Pill("重试","repeat",() => WithRule(title,work)));
        }
    }

    private void Settings()
    {
        Header("设置");
        var content = new StackPanel { MaxWidth = 880, Width = Math.Min(Interior,880), HorizontalAlignment = HorizontalAlignment.Left }.Gap(Inset,14);
        Page.Children.Add(content);
        Label("播放");
        Toggle("退出后继续上次进度",library.Resume, v => library.Resume = v);
        Toggle("自动播放下一集",library.AutoNext,v => library.AutoNext = v);
        content.Children.Add(Choice("play","播放测试片","暮色湖畔 · 40 秒静音短片，不写入观看历史",() => Play(demo)));
        Label("资料和来源");
        Toggle("在线番剧资料与海报",library.Online,v =>
        {
            library.Online = v;
            if (v) FetchHome();
            else { network.Cancel(); popular.Clear(); calendar.Clear(); busy = false; }
        });
        var rule = InstalledRule();
        content.Children.Add(Choice("file",rule == null ? "导入视频源规则" : "替换规则 · " + rule.Name,"Kazumi API 10 · JSON 直链，不执行网页脚本",() => AddRule(Refresh)));
        if (rule != null) content.Children.Add(Choice("trash","移除规则","保留已绑定的剧集",() => Confirm("移除规则","移除已安装的视频源规则？",() =>
        { library.Rule = null; Save(); Refresh(); })));
        Label("关于 Kazumi");
        content.Children.Add(Para("Windows 预览版 0.1.0   ·   x64   ·   GPL v3\nKazumi Native 独立客户端。番剧资料来自 Bangumi，部分横幅来自 AniList。播放器使用 LibVLC。应用不提供番剧正片。"));
        content.Children.Add(Para("Ctrl + O 打开视频，Ctrl + K 搜索，Ctrl + 1 至 4 切换页面。播放时按空格暂停，左右键跳转 10 秒，F 全屏，Esc 返回。").Gap(t:12));
        void Label(string text) => content.Children.Add(Text(text,18,bold:true).Gap(0,12,0,13));
        void Toggle(string name,bool enabled,Action<bool> update)
        {
            var grid = new Grid();
            grid.Children.Add(Text(name,15));
            var toggle = new Border { CornerRadius = new(13), Width = 42, Height = 23, HorizontalAlignment = HorizontalAlignment.Right,
                Background = Ink(enabled ? Amber : "#52545B"),
                Child = new Border { Background = Ink(enabled ? "#18191F" : Pale), Width = 17, Height = 17,
                    CornerRadius = new(10), HorizontalAlignment = enabled ? HorizontalAlignment.Right : HorizontalAlignment.Left, Margin = new(3) } };
            grid.Children.Add(toggle);
            var b = ButtonOf(grid,name + (enabled ? " 已开启" : " 已关闭"),() => { update(!enabled); Save(); Refresh(); },"#0DFFFFFF");
            b.Padding = new(16,15,16,15);
            b.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            content.Children.Add(b.Gap(b:7));
        }
    }
}
