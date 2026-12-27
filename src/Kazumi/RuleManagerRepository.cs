using System.Windows.Controls;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private void RuleRepositorySettings(Action back)
    {
        ShowSheet("规则仓库");
        var field = Field("提供 index.json 的 HTTPS 目录",Book.Repository);
        Dialog.Children.Add(Para("默认使用 KazumiRules。只在你点击后获取索引，查看详情会读取该条规则。请确认自定义仓库可信。").Gap(b:14));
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
        Dialog.Children.Add(BookButton("取消",Configure));
        try
        {
            var (rows,skipped) = await source.IndexAsync(token);
            if (!token.IsCancellationRequested) BrowseRules(source,rows,skipped,back);
        }
        catch (Exception e)
        {
            if (token.IsCancellationRequested) return;
            Dialog.Children.Clear();
            Dialog.Children.Add(Para(BookError(e)).Gap(b:15));
            Dialog.Children.Add(BookBar(BookButton("重试",() => ReadRuleIndex(source,back),true),BookButton("修改地址",Configure)));
        }
    }

    private void BrowseRules(RuleBookRepository source,List<RuleVersion> rows,int skipped,Action back,string query = "")
    {
        ShowSheet("规则仓库");
        var search = Field("按名称搜索",query);
        void Reload() => BrowseRules(source,rows,skipped,back,search.Text);
        var loaded = Book.Items.ToDictionary(i => i.Name,i => RuleDraft.TryRead(i.Json),StringComparer.OrdinalIgnoreCase);
        var add = rows.Where(r => !loaded.ContainsKey(r.Name)).ToList();
        var update = rows.Where(r => loaded.TryGetValue(r.Name,out var rule) && rule != null && r.IsNewerThan(rule.Version)).ToList();
        var top = BookBar(BookButton("返回列表",back),BookButton("仓库地址",() => RuleRepositorySettings(back)),
            BookButton("刷新",() => ReadRuleIndex(source,back)));
        Dialog.Children.Add(top);
        if (add.Count > 0) top.Children.Add(BookButton($"安装全部 · {add.Count}",() => Start(add),true));
        if (update.Count > 0) top.Children.Add(BookButton($"更新全部 · {update.Count}",() => Start(update),true));
        Dialog.Children.Add(Para($"{source.Root.IdnHost}   ·   可用 {rows.Count} 条" +
            (skipped == 0 ? "" : $"，跳过 {skipped} 条无效或冲突记录"),13).Gap(b:10));
        var list = new StackPanel();
        Dialog.Children.Add(list);
        search.TextChanged += (_,_) => Filter();
        Filter();

        void Filter()
        {
            list.Children.Clear();
            var found = rows.Where(row => row.Name.Contains(search.Text.Trim(),StringComparison.OrdinalIgnoreCase)).ToList();
            foreach (var row in found.Take(150))
            {
                var current = loaded.GetValueOrDefault(row.Name);
                string status = current == null ? "查看与安装" : row.IsNewerThan(current.Version)
                    ? "可更新 · 已装 v" + current.Version : "已装 v" + current.Version;
                list.Children.Add(Choice("file",row.Name,$"v{row.Version}   ·   {status}",() => Preview(row)));
            }
            if (found.Count > 150) list.Children.Add(Para("显示前 150 条，请按名称搜索其余规则。"));
            if (found.Count == 0) list.Children.Add(Para("没有匹配的规则。"));
        }

        void Start(List<RuleVersion> entries) => BookConfirm("确认仓库",
            $"将从 {source.Root.AbsoluteUri} 获取 {entries.Count} 条规则。新规则默认停用，更改域名、解析模式或仓库后需重新启用。取消时保留已保存的规则。",
            () => InstallRules(source,entries,Reload,back),Reload);

        async void Preview(RuleVersion row)
        {
            var token = ShowSheet("核对 " + row.Name);
            Dialog.Children.Add(BookButton("取消",Reload));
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
                    var bar = BookBar(BookButton("返回仓库",Reload),BookButton("离线测试",() => TestRuleLocal(draft,Review)));
                    if (current == null || row.IsNewerThan(current.Version))
                        bar.Children.Add(BookButton(current == null ? "安装" : "更新",() =>
                        {
                            var saved = Book.Install(draft,source.Root.AbsoluteUri);
                            Save();
                            InspectRule(saved,Reload);
                        },true));
                    else bar.Children.Add(Text("已安装当前或更新版本",13,Muted));
                    Dialog.Children.Add(bar);
                    var box = RuleBox("规则 JSON",draft.Json,222);
                    box.IsReadOnly = true;
                    Dialog.Children.Add(box);
                }
                Review();
            }
            catch (Exception e)
            {
                if (token.IsCancellationRequested) return;
                Dialog.Children.Clear();
                Dialog.Children.Add(Para(BookError(e)).Gap(b:12));
                Dialog.Children.Add(BookBar(BookButton("重试",() => Preview(row),true),BookButton("返回",Reload)));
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
