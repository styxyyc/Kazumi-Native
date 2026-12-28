using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private void RuleRepositorySettings(Action back)
    {
        ShowSheet("规则仓库");
        var field = Field("提供 index.json 的 HTTPS 目录",Book.Repository);
        Dialog.Children.Add(Para("默认仓库支持 GitHub、jsDelivr 和 GitCode 自动切换。自定义地址只访问指定仓库。请选择可信来源。").Gap(b:14));
        Dialog.Children.Add(BookBar(BookButton("读取索引",() => BookTry(() =>
        {
            var source = new RuleBookRepository(field.Text);
            Book.Repository = source.Root.AbsoluteUri;
            Save();
            ReadRuleIndex(source,back);
        }),true),BookButton("恢复默认",() => field.Text = RuleBookRepository.Default),BookButton("返回",back)));
    }

    private async void ReadRuleIndex(RuleBookRepository source, Action back)
    {
        var token = ShowSheet("读取仓库索引");
        void Configure() => RuleRepositorySettings(back);
        Dialog.Children.Add(Para(source.Root.AbsoluteUri).Gap(b:12));
        Dialog.Children.Add(BookBar(BookButton("取消",back), BookButton("仓库地址",Configure)));
        try
        {
            var index = await source.BrowseAsync(dataRoot, token);
            if (token.IsCancellationRequested) return;
            if (index.SavedUtc is { } saved)
            {
                ShowSheet("规则仓库");
                Dialog.Children.Add(Para($"暂时无法连接。以下为 {saved.ToLocalTime():yyyy-MM-dd HH:mm} 保存的索引，仅供查看。"));
                Dialog.Children.Add(BookBar(BookButton("重试", () => ReadRuleIndex(source, back), true),
                    BookButton("直连规则", () => QuickRules(back)), BookButton("修改地址", Configure), BookButton("返回", back)));
                foreach (var row in index.Items.Take(150))
                    Dialog.Children.Add(Para($"{row.Name}   ·   v{row.Version}", 14).Gap(b:6));
                return;
            }
            BrowseRules(source,index.Items,index.Skipped,back,index.Host);
        }
        catch (Exception e)
        {
            if (token.IsCancellationRequested) return;
            Dialog.Children.Clear();
            Dialog.Children.Add(Para(BookError(e)).Gap(b:15));
            Dialog.Children.Add(BookBar(BookButton("重试",() => ReadRuleIndex(source,back),true),
                BookButton("直连规则", () => QuickRules(back)), BookButton("修改地址",Configure), BookButton("返回",back)));
        }
    }

    private void BrowseRules(RuleBookRepository source,List<RuleVersion> rows,int skipped,Action back,string host,string query = "",int filter = 0,double offset = 0)
    {
        ShowSheet("规则仓库");
        var search = Field("按名称搜索",query);
        void Reload() => BrowseRules(source,rows,skipped,back,host,search.Text,filter,SheetScroll.VerticalOffset);
        var loaded = Book.Items.ToDictionary(i => i.Name,i => RuleDraft.TryRead(i.Json),StringComparer.OrdinalIgnoreCase);
        var add = rows.Where(r => !loaded.ContainsKey(r.Name)).ToList();
        var update = rows.Where(r => loaded.TryGetValue(r.Name,out var rule) && rule != null && r.IsNewerThan(rule.Version)).ToList();
        var top = BookBar(BookButton("完成",back),BookButton("仓库地址",() => RuleRepositorySettings(back)),
            BookButton("刷新",() => ReadRuleIndex(source,back)));
        Dialog.Children.Add(top);
        if (add.Count > 0) top.Children.Add(BookButton($"安装全部 · {add.Count}",() => Start(add),true));
        if (update.Count > 0) top.Children.Add(BookButton($"更新全部 · {update.Count}",() => Start(update),true));
        Dialog.Children.Add(Para($"索引来源 {host}   ·   可用 {rows.Count} 条" +
            (skipped == 0 ? "" : $"，跳过 {skipped} 条无效或冲突记录"),13).Gap(b:10));
        var list = new StackPanel();
        var statusTabs = BookBar();
        Dialog.Children.Add(statusTabs);
        void Tabs()
        {
            statusTabs.Children.Clear();
            foreach (var (id, text) in new[] { (0,"全部"), (1,$"未安装 {add.Count}"), (2,$"可更新 {update.Count}"), (3,"已安装") })
                statusTabs.Children.Add(BookButton(text, () => { filter = id; Tabs(); Filter(); }, filter == id));
        }
        Tabs();
        Dialog.Children.Add(list);
        search.TextChanged += (_,_) => Filter();
        Filter();
        if (offset > 0) SheetScroll.ScrollToVerticalOffset(offset);

        void Filter()
        {
            list.Children.Clear();
            var found = rows.Where(row => row.Name.Contains(search.Text.Trim(),StringComparison.OrdinalIgnoreCase))
                .Where(r => filter switch { 1 => add.Contains(r), 2 => update.Contains(r), 3 => loaded.ContainsKey(r.Name), _ => true }).ToList();
            foreach (var row in found.Take(150))
            {
                var current = loaded.GetValueOrDefault(row.Name);
                var installed = Book.Find(row.Name);
                bool newer = current != null && row.IsNewerThan(current.Version);
                string status = installed == null ? "未安装" : installed.Enabled ? "已启用" : "已停用";
                var container = new DockPanel();
                var label = installed == null ? "安装" : newer ? "更新" : "管理";
                var action = BookButton(label, () =>
                {
                    if (installed == null || newer) Preview(row);
                    else InspectRule(installed,Reload);
                }, installed == null || newer);
                AutomationProperties.SetName(action, label + " " + row.Name);
                DockPanel.SetDock(action,Dock.Right);
                container.Children.Add(action);
                container.Children.Add(Choice("file", row.Name, $"v{row.Version}   ·   {status}", () => Preview(row)).Gap(r:6,b:6));
                list.Children.Add(container);
            }
            if (found.Count > 150) list.Children.Add(Para("显示前 150 条，请按名称搜索其余规则。"));
            if (found.Count == 0) list.Children.Add(Para("没有匹配的规则。"));
        }

        void Start(List<RuleVersion> entries) => BookConfirm("确认仓库",
            $"将从 {(source.Root.AbsoluteUri == RuleBookRepository.Default && CatalogNetwork.Automatic ? "默认仓库或其镜像" : source.Root.AbsoluteUri)} 获取 {entries.Count} 条规则。新规则默认停用，更改域名、解析模式或仓库后需重新启用。取消时保留已保存的规则。",
            () => InstallRules(source,entries,Reload,back),Reload);

        async void Preview(RuleVersion row)
        {
            double before = SheetScroll.VerticalOffset;
            void RestoreList() => BrowseRules(source,rows,skipped,back,host,search.Text,filter,before);
            var token = ShowSheet("核对 " + row.Name);
            Dialog.Children.Add(BookButton("取消",RestoreList));
            try
            {
                var draft = await source.DownloadAsync(row,token);
                if (token.IsCancellationRequested) return;
                void Review()
                {
                    ShowSheet("规则详情");
                    RuleSummary(draft);
                    var current = loaded.GetValueOrDefault(row.Name);
                    if (current != null && current.Targets != draft.Targets)
                        Dialog.Children.Add(Para("与已安装版本的域名不同，更新后需要重新启用。原站点为 " + current.Targets,13,Amber).Gap(b:10));
                    void Apply(bool enable)
                    {
                        var saved = Book.Install(draft,source.Root.AbsoluteUri);
                        if (enable) Book.SetEnabled(saved, true);
                        Save();
                        if (writeFailed) return;
                        RestoreList();
                        Notify(saved.Enabled ? $"{row.Name} 已启用" : $"{row.Name} 已保存，当前停用");
                    }
                    var bar = BookBar();
                    if (Book.Find(row.Name) == null)
                    {
                        if (draft.CanEnable)
                        {
                            Dialog.Children.Add(Para("启用后，搜索词与公开片名将发送到上述站点。请确认有权访问。",13).Gap(b:14));
                            bar.Children.Add(BookButton("安装并启用", () => Apply(true), true));
                        }
                        bar.Children.Add(BookButton("仅安装", () => Apply(false)));
                    }
                    else if (current != null && row.IsNewerThan(current.Version))
                        bar.Children.Add(BookButton("更新", () => Apply(false), true));
                    else bar.Children.Add(Text("已安装",13,Muted).Gap(r:12));
                    bar.Children.Add(BookButton("返回仓库",RestoreList));
                    Dialog.Children.Add(bar);
                    var details = BookBar(BookButton("离线测试", () => TestRuleLocal(draft,Review)),
                        BookButton("查看 JSON", () =>
                        {
                            ShowSheet(row.Name);
                            var box = RuleBox("规则 JSON",draft.Json,222);
                            box.IsReadOnly = true;
                            Dialog.Children.Add(box);
                            Dialog.Children.Add(BookButton("返回",Review));
                        }));
                    Dialog.Children.Add(details.Gap(t:8));
                }
                Review();
            }
            catch (Exception e)
            {
                if (token.IsCancellationRequested) return;
                Dialog.Children.Clear();
                Dialog.Children.Add(Para(BookError(e)).Gap(b:12));
                Dialog.Children.Add(BookBar(BookButton("重试",() => Preview(row),true),BookButton("返回",RestoreList)));
            }
        }
    }

    private async void InstallRules(RuleBookRepository source,List<RuleVersion> entries,Action reload,Action back)
    {
        var token = ShowSheet("安装与更新");
        using var request = CancellationTokenSource.CreateLinkedTokenSource(token);
        var progress = Para("正在下载并核对规则…").Gap(b:10);
        var cancel = BookButton("取消",request.Cancel);
        Dialog.Children.Add(progress);
        Dialog.Children.Add(cancel);
        var errors = new List<RuleDownload>();
        int done = 0, disabled = 0;
        try
        {
            await source.FetchAsync(entries,group =>
            {
                foreach (var result in group)
                {
                    if (result.Draft == null) { errors.Add(result); continue; }
                    var item = Book.Install(result.Draft,source.Root.AbsoluteUri);
                    if (!item.Enabled) disabled++;
                    done++;
                }
                Save();
                progress.Text = $"已处理 {done + errors.Count} / {entries.Count} 条";
            },request.Token);
        }
        catch (OperationCanceledException) when (request.IsCancellationRequested) { }
        catch (Exception e) { if (!token.IsCancellationRequested) Notify(BookError(e)); }
        if (token.IsCancellationRequested) return;
        Dialog.Children.Clear();
        Dialog.Children.Add(Para((request.IsCancellationRequested ? "已取消。": "") +
            $"已保存 {done} 条，其中 {disabled} 条停用。失败 {errors.Count} 条。请在规则列表核对并启用。").Gap(b:12));
        var bar = BookBar(BookButton("规则列表",back,true),BookButton("返回仓库",reload));
        if (errors.Count > 0)
            bar.Children.Add(BookButton("重试失败项",() => InstallRules(source,errors.Select(e => e.Item).ToList(),reload,back)));
        Dialog.Children.Add(bar);
        foreach (var error in errors)
            Dialog.Children.Add(Para(error.Item.Name + "  ·  " + error.Error,13,Amber).Gap(t:8));
    }
}
