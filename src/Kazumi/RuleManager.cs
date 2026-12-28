using Microsoft.Win32;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private RuleBook Book => library.Rules;

    private static Button BookButton(string title, Action? action, bool accent = false)
    {
        var button = ButtonOf(Text(title, 13, accent ? Amber : Pale, accent), title, action,
            accent ? "#22FF994E" : "#12FFFFFF");
        button.Padding = new(11,8,11,8);
        return button.Gap(r:6,b:7);
    }

    private static WrapPanel BookBar(params UIElement[] buttons)
    {
        var bar = new WrapPanel();
        foreach (var item in buttons) bar.Children.Add(item);
        return bar;
    }

    private static TextBox RuleBox(string title, string initial, double height = 150)
    {
        var field = new TextBox
        {
            Text = initial, MaxLength = RuleDraft.MaxInputBytes, TextWrapping = TextWrapping.Wrap, AcceptsReturn = true,
            FontFamily = new("Consolas, Microsoft YaHei UI"), FontSize = 13, VerticalContentAlignment = VerticalAlignment.Top,
            Height = height, VerticalScrollBarVisibility = ScrollBarVisibility.Auto
        };
        AutomationProperties.SetName(field,title);
        return field.Gap(b:12);
    }

    private static string BookError(Exception ex) => ex switch
    {
        InvalidDataException => ex.Message,
        HttpRequestException or TimeoutException or OperationCanceledException => "请求失败或超时，请检查域名与网络。",
        RuleVerificationException => ex.Message,
        IOException or UnauthorizedAccessException => "无法读写文件，请检查路径和权限。",
        COMException => "系统剪贴板暂不可用，请稍后重试。",
        _ => "无法处理规则或样本，请检查内容。"
    };

    private void BookTry(Action work)
    {
        try { work(); }
        catch (Exception ex) when (ex is InvalidDataException or IOException or UnauthorizedAccessException
            or ArgumentException or COMException or FormatException or InvalidOperationException or System.Text.Json.JsonException)
        { Notify(BookError(ex)); }
    }

    private void QuickRules(Action back, Action? play = null)
    {
        ShowSheet("直连规则");
        var options = StarterRule.All;
        var available = options.Where(item => Book.Find(item.Draft.Name) == null).ToList();
        var panel = new StackPanel();
        Dialog.Children.Add(Para("随应用提供，无需先访问 GitHub。启用后，搜索词和公开片名会发往所选站点。请只使用可信且有权访问的来源。", 13).Gap(b:16));
        Dialog.Children.Add(panel);

        void Add(IEnumerable<StarterRule> chosen, bool launch)
        {
            int added = chosen.Count(item => item.AddTo(Book));
            if (added == 0) { QuickRules(back, play); return; }
            Save();
            if (writeFailed) return;
            if (launch && play != null) { play(); return; }
            QuickRules(back, play);
            Notify($"已安装并启用 {added} 条规则");
        }

        foreach (var option in options)
        {
            var draft = option.Draft;
            var installed = Book.Find(draft.Name);
            var row = new DockPanel { LastChildFill = true }.Gap(b:10);
            var button = installed == null
                ? BookButton("安装并启用", () => Add([option], false))
                : BookButton(installed.Enabled ? "已启用" : "启用", () => EnableRule(installed, () => QuickRules(back, play)));
            button.IsEnabled = installed?.Enabled != true;
            AutomationProperties.SetName(button, draft.Name + (installed == null ? " 安装并启用" : installed.Enabled ? " 已启用" : " 启用"));
            DockPanel.SetDock(button, Dock.Right);
            row.Children.Add(button);
            var info = new StackPanel();
            var saved = installed == null ? draft : RuleDraft.TryRead(installed.Json);
            info.Children.Add(Text(draft.Name + "  ·  " + (saved == null ? "已安装" : "v" + saved.Version), 15, Pale, true));
            info.Children.Add(Text(saved?.Targets ?? "请到管理规则修复已安装版本", 12, Muted).Gap(t:3));
            row.Children.Add(info);
            panel.Children.Add(row);
        }
        var bar = BookBar();
        if (available.Count > 0)
            bar.Children.Add(BookButton(play == null ? $"安装并启用 {available.Count} 条" : $"安装 {available.Count} 条并播放",
                () => Add(available, play != null), true));
        if (play != null && SourceDiscovery.Enabled(library).Any()) bar.Children.Add(BookButton("开始播放", play, available.Count == 0));
        bar.Children.Add(BookButton("完成", back));
        Dialog.Children.Add(bar.Gap(t:8));
        if (available.Count != options.Count) Dialog.Children.Add(Para("已有同名规则会保留，批量安装不会覆盖或重新启用它们。", 12).Gap(t:4));
        Dialog.Children.Add(Para("来自 GitHub 的 Predidit 和 JHeyzo 规则仓库。可用性取决于站点和当前网络。", 12).Gap(t:6));
    }

    private void OpenRuleCatalog(Action back) =>
        BookTry(() => ReadRuleIndex(new RuleBookRepository(Book.Repository), back));

    private void ManageRules(Action? done = null)
    {
        ShowSheet("视频源规则");
        void BackToList() => ManageRules(done);
        void Finish() { Dismiss(); done?.Invoke(); }
        Dialog.Children.Add(BookBar(BookButton("完成",Finish,true), BookButton("从文件导入",() => ImportRuleFiles(BackToList)),
            BookButton("粘贴规则",() => EditRule("", BackToList)), BookButton("新建规则",() => EditRule(RuleBookSamples.Template, BackToList, form:true))));
        Dialog.Children.Add(Choice("link","直连规则","从三个随附来源中选择，一次安装并启用",() => QuickRules(BackToList)));
        Dialog.Children.Add(Choice("folder","规则仓库","在线浏览、安装和更新",() => OpenRuleCatalog(BackToList)));
        Dialog.Children.Add(Choice("screen","离线示例","用内置样本练习搜索与分集解析，不访问网络",() =>
            BookTry(() => TestRuleLocal(RuleDraft.Read(RuleBookSamples.Template), BackToList, true))));
        Dialog.Children.Add(Para($"已启用 {Book.Items.Count(i => i.Enabled)} / {Book.Items.Count}    ·    按下列顺序查询",13).Gap(t:9,b:10));
        if (Book.Items.Count == 0)
            Dialog.Children.Add(Para("可直接安装直连规则，也可以从仓库、文件或剪贴板导入。").Gap(t:5));
        for (int i = 0; i < Book.Items.Count; i++)
        {
            var item = Book.Items[i];
            var draft = RuleDraft.TryRead(item.Json);
            void Move(int delta) { if (Book.Move(item, delta)) { Save(); BackToList(); } }
            var row = new DockPanel().Gap(b:6);
            var actions = Row();
            var change = BookButton(item.Enabled ? "已启用" : "启用", () => EnableRule(item, BackToList), item.Enabled);
            change.IsEnabled = item.Enabled || draft?.CanEnable == true;
            actions.Children.Add(change.Gap(r:3));
            var up = Tool("left","提高优先级",() => Move(-1),28,15);
            up.LayoutTransform = new System.Windows.Media.RotateTransform(90);
            up.IsEnabled = i > 0;
            actions.Children.Add(up);
            var down = Tool("right","降低优先级",() => Move(1),28,15);
            down.LayoutTransform = new System.Windows.Media.RotateTransform(90);
            down.IsEnabled = i+1 < Book.Items.Count;
            actions.Children.Add(down);
            DockPanel.SetDock(actions,Dock.Right);
            row.Children.Add(actions);
            string note = draft == null ? "格式无效，请编辑或移除" :
                $"{(draft.CanEnable ? "v" + draft.Version : "仅离线")}  ·  {draft.Targets}";
            row.Children.Add(Choice("file",item.Name,note,() => InspectRule(item,BackToList)).Gap(r:8));
            Dialog.Children.Add(row);
        }
    }

    private void EnableRule(InstalledRule item, Action back)
    {
        void Apply() => BookTry(() => { Book.SetEnabled(item,!item.Enabled); Save(); back(); });
        if (item.Enabled) { Apply(); return; }
        if (RuleDraft.TryRead(item.Json) is not { CanEnable:true } rule) { Notify("此规则仅供离线查看。"); return; }
        ShowSheet("启用 " + rule.Name);
        Dialog.Children.Add(Para("搜索关键词、公开番名和分集请求将发送至以下站点。请确认你信任该规则，并有权访问。"));
        Dialog.Children.Add(Para(rule.Targets,15,Pale).Gap(t:12,b:18));
        Dialog.Children.Add(BookBar(BookButton("确认启用",Apply,true), BookButton("返回",back)));
    }

    private void InspectRule(InstalledRule item, Action back)
    {
        ShowSheet(item.Name);
        void Reload() => InspectRule(item,back);
        var rule = RuleDraft.TryRead(item.Json);
        Dialog.Children.Add(BookBar(BookButton("返回列表",back), BookButton("编辑",() => EditRule(item.Json, Reload, item, saved:back)),
            BookButton("移除",() => BookConfirm("移除规则","观看记录和本地视频会保留，使用该规则的来源将无法继续查询。",() =>
            { Book.Items.Remove(item); Save(); back(); },Reload))));
        if (rule != null)
        {
            RuleSummary(rule);
            var action = BookButton(item.Enabled ? "停用" : "启用",() => EnableRule(item,Reload),true);
            action.IsEnabled = item.Enabled || rule.CanEnable;
            var online = BookButton("在线测试",() => TestRuleOnline(rule,Reload));
            online.IsEnabled = item.Enabled && rule.CanEnable;
            Dialog.Children.Add(BookBar(action,BookButton("离线测试",() => TestRuleLocal(rule,Reload)),
                online));
            Dialog.Children.Add(BookBar(BookButton("复制分享链接",() => CopyRule(rule.ShareLink)),
                BookButton("复制 JSON",() => CopyRule(rule.Json)),BookButton("导出文件",() => BookTry(() =>
                {
                    var picker = new SaveFileDialog { Filter = "JSON 规则|*.json", FileName = "Kazumi-rule.json", DefaultExt = ".json" };
                    if (picker.ShowDialog(this) == true) File.WriteAllText(picker.FileName,rule.Json,Encoding.UTF8);
                }))));
        }
        if (item.Previous is { } previous && RuleDraft.TryRead(previous) is { } prior)
            Dialog.Children.Add(BookButton("恢复到 v" + prior.Version,() => BookConfirm("恢复上一版",
                $"恢复 v{prior.Version}，目标站点为 {prior.Targets}。恢复后需重新启用。",() => BookTry(() =>
                { Book.Restore(item); Save(); Reload(); }), Reload)));
        var raw = RuleBox("规则内容",item.Json,180);
        raw.IsReadOnly = true;
        Dialog.Children.Add(raw);
    }

    private void BookConfirm(string title,string message,Action accept,Action cancel)
    {
        ShowSheet(title);
        Dialog.Children.Add(Para(message).Gap(b:17));
        Dialog.Children.Add(BookBar(BookButton("确认",accept,true),BookButton("返回",cancel)));
    }

    private void CopyRule(string content) => BookTry(() => { Clipboard.SetText(content); Notify("已复制到剪贴板。"); });

    private void RuleSummary(RuleDraft draft)
    {
        string mode = !draft.CanEnable ? "仅离线" : draft.Web ? "网页播放页" : "直接播放";
        Dialog.Children.Add(Para($"{draft.Name}   ·   v{draft.Version}   ·   {mode}",15,Pale));
        Dialog.Children.Add(Para(draft.Targets,13).Gap(b:12));
    }

    private void ImportRuleFiles(Action back)
    {
        var picker = new OpenFileDialog { Title = "选择规则文件", Filter = "规则文件|*.json;*.txt|所有文件|*.*", Multiselect = true };
        if (picker.ShowDialog(this) != true) return;
        BookTry(() =>
        {
            if (picker.FileNames.Length > 200 || picker.FileNames.Sum(f => new FileInfo(f).Length) > RuleDraft.MaxInputBytes)
                throw new InvalidDataException("最多 200 份规则文件，合计不超过 2 MiB。");
            PreviewRules(RuleDraft.Import(picker.FileNames.Select(File.ReadAllText)),back,back);
        });
    }

    private void PreviewRules(List<RuleDraft> drafts, Action back, Action saved, InstalledRule? original = null)
    {
        if (original != null && drafts.Count != 1) throw new InvalidDataException("编辑时只能保存单条规则。");
        if (original != null && Book.Find(drafts[0].Name) is { } other && other != original)
            throw new InvalidDataException("该名称已有规则，请换个名称再保存。");
        ShowSheet("核对规则");
        Dialog.Children.Add(Para("请核对目标域名。手动导入或编辑的新版本默认停用，更换名称将另存一条规则。").Gap(b:13));
        Dialog.Children.Add(BookBar(BookButton($"保存 {drafts.Count} 条", () =>
        {
            foreach (var draft in drafts) Book.Install(draft);
            Save();
            if (original != null && original.Name != drafts[0].Name) Notify("已另存为新规则，原有规则保留。");
            saved();
        },true), BookButton("返回",back)));
        foreach (var draft in drafts)
        {
            Dialog.Children.Add(Line().Gap(t:6,b:8));
            RuleSummary(draft);
            if (Book.Find(draft.Name) is { } existing && RuleDraft.TryRead(existing.Json) is { } old)
                Dialog.Children.Add(Para("替换 v" + old.Version + (old.Targets == draft.Targets ? "" : "    ·    原域名 " + old.Targets),13,Amber).Gap(b:8));
            if (drafts.Count == 1)
                Dialog.Children.Add(BookButton("离线测试",() => TestRuleLocal(draft,() => PreviewRules(drafts,back,saved,original))));
        }
    }
}
