using System.Net;
using System.Text.Json;
using Kazumi.Core;

internal static class RuleBookTests
{
    public static void Run()
    {
        ImportsAndSamples();
        Installation();
        var starters = new RuleBook();
        Assert(StarterRule.All.Count == 3 && StarterRule.All.All(rule => rule.AddTo(starters)), "安装内置规则");
        var first = starters.Items[0];
        starters.SetEnabled(first,false);
        Assert(StarterRule.All.All(rule => !rule.AddTo(starters)) && starters.Items.Count == 3 &&
            !first.Enabled && starters.Items[1].Enabled && starters.Items[2].Enabled, "跳过已安装的同名项，保留禁用状态");
        var edited = starters.Install(RuleDraft.Read(Fixture("mdzy","9.0")));
        Assert(!StarterRule.All[1].AddTo(starters) && edited.Json == Fixture("mdzy","9.0"),"保留自定义同名规则");
        RepositoryAsync().GetAwaiter().GetResult();
    }

    private static void Assert(bool condition, string scenario)
    {
        if (!condition) throw new Exception("规则管理验证失败 · " + scenario);
    }

    private static void Reject(Action action)
    {
        try { action(); }
        catch (InvalidDataException) { return; }
        throw new Exception("错误的规则或索引未被拒绝。");
    }

    private static string Fixture(string name, string version = "1.0", string domain = "video.example.org") =>
        RuleBookSamples.Template.Replace("本地练习",name).Replace("1.0",version).Replace("video.example.invalid",domain);

    private static void ImportsAndSamples()
    {
        var sample = RuleDraft.Read(RuleBookSamples.Template);
        Assert(!sample.CanEnable && sample.Targets == "video.example.invalid","保留示例域名");
        var client = new RuleClient(sample.Json);
        var hits = client.ParseSearch(RuleBookSamples.Search);
        Assert(hits.Count == 2 && hits[0].Title == "暮色湖畔", "离线搜索");
        var lines = client.ParseEpisodes(RuleBookSamples.Episodes,hits[0].Key);
        Assert(lines.Count == 2 && lines.All(l => l.Episodes.Count == 2), "离线分集");

        string a = Fixture("甲"), b = Fixture("乙");
        string link = RuleDraft.Read(b).ShareLink;
        var entries = RuleDraft.Import(["\uFEFF[" + a + "," + b + "]",a,sample.ShareLink + "\n" + link]);
        Assert(entries.Select(i => i.Name).SequenceEqual(["甲","乙","本地练习"]),"多文件、数组、分享链接与去重");
        string safeLink = "kazumi://" + link[9..].TrimEnd('=').Replace('+','-').Replace('/','_');
        Assert(RuleDraft.Import([safeLink])[0].Json == b, "分享链接兼容 URL 安全编码");
        Reject(() => RuleDraft.Import([a,Fixture("甲","2")]));
        Reject(() => RuleDraft.Import([a,"kazumi://???"]));
        Reject(() => RuleDraft.Import(Enumerable.Repeat(a,201)));
        Reject(() => RuleDraft.Read(a.Replace("\"name\":","\"name\": \"丙\", \"name\":")));
        Assert(RuleDraft.TryRead("{") == null, "无效 JSON");
    }

    private static void Installation()
    {
        string repo = RuleBookRepository.Default;
        var book = new RuleBook();
        var first = book.Install(RuleDraft.Read(Fixture("A")),repo);
        var second = book.Install(RuleDraft.Read(RuleBookSamples.Template));
        Assert(!first.Enabled && !second.Enabled && book.Find("a") == first,"默认禁用");
        Reject(() => book.SetEnabled(second,true));
        Assert(!book.Move(first,-1) && book.Move(second,-1) && book.Items[0] == second,"调整优先级");
        book.SetEnabled(first,true);
        string old = first.Json;
        var upgraded = book.Install(RuleDraft.Read(Fixture("A","2")),repo);
        Assert(first == upgraded && first.Enabled && first.Previous == old && book.Items[1] == first,"原仓库升级保持顺序和授权");
        book.Install(RuleDraft.Read(Fixture("A","3","new.example.org")),repo);
        Assert(!first.Enabled && first.Previous == Fixture("A","2"), "换域名暂停授权并保留一代");
        var reloaded = JsonSerializer.Deserialize<RuleBook>(JsonSerializer.Serialize(book))!;
        var restored = reloaded.Items[1];
        reloaded.Restore(restored);
        Assert(!restored.Enabled && restored.Json == Fixture("A","2") && restored.Repository == repo,"重新加载与回退");
        reloaded.SetEnabled(restored,true);
        reloaded.Install(RuleDraft.Read(Fixture("A","3")),"https://other.example.org/");
        Assert(!restored.Enabled,"跨仓库更新需核对");
        reloaded.SetEnabled(restored,true);
        reloaded.Install(RuleDraft.Read(Fixture("A","4")));
        Assert(!restored.Enabled,"本地编辑需重新核对");
    }

    private static async Task RepositoryAsync()
    {
        using var client = new HttpClient(new StubIndex());
        Reject(() => new RuleBookRepository("http://example.org/",client));
        Reject(() => new RuleBookRepository("https://127.0.0.1/",client));
        Reject(() => new RuleBookRepository("https://example.org/?token=private",client));
        var repository = new RuleBookRepository("https://rules.example.org/sub/index.json",client);
        Assert(repository.Root.AbsoluteUri == "https://rules.example.org/sub/","索引地址规范化");
        var (items,skipped) = await repository.IndexAsync(default);
        Assert(items.Count == 4 && skipped == 3 && items[0].IsNewerThan("1.2"),"过滤冲突与危险路径，按数字比较版本");
        var received = new List<RuleDownload>();
        await repository.FetchAsync(items,received.AddRange,default);
        Assert(received.Select(r => r.Item).SequenceEqual(items),"处理结果顺序");
        Assert(received[0].Draft?.Version == "1.10" && received[1].Error != null &&
               received[2].Error != null && received[3].Draft?.Name == "D","名称/版本核对、失败隔离");
        using var stop = new CancellationTokenSource();
        int completed = 0;
        try
        {
            await repository.FetchAsync(items,batch => { completed += batch.Length; stop.Cancel(); },stop.Token);
            throw new Exception("取消后仍继续处理。");
        }
        catch (OperationCanceledException) when (stop.IsCancellationRequested) { }
        Assert(completed == 3,"取消时仅交付已处理的批次");

        CatalogNetwork.Configure(null,ImageRoute.Automatic);
        var routes = new Routes();
        using var mocked = new HttpClient(routes);
        var builtin = new RuleBookRepository(RuleBookRepository.Default,mocked);
        var (available,_) = await builtin.IndexAsync(default);
        Assert(available is [{ Name:"A" }] && CatalogNetwork.RuleRoutes.AlternateFirst,"默认索引失败后复用 CDN");
        var verified = await builtin.DownloadAsync(available.Single(),default);
        Assert(verified.Version == "2" && !CatalogNetwork.RuleRoutes.AlternateFirst && routes.Hosts.SequenceEqual(
            ["raw.githubusercontent.com","cdn.jsdelivr.net","cdn.jsdelivr.net","raw.githubusercontent.com"]),
            "CDN 旧版本被拒绝并返回原站");
        CatalogNetwork.Configure(null,ImageRoute.Automatic);
        routes.OnlyGitCode = true;
        routes.Hosts.Clear();
        var (fromMirror, _) = await builtin.IndexAsync(default);
        var valid = await builtin.DownloadAsync(fromMirror.Single(), default);
        Assert(valid.Version == "2" && routes.Hosts.SequenceEqual(
            ["raw.githubusercontent.com","cdn.jsdelivr.net","raw.gitcode.com","raw.gitcode.com"]),
            "前两路返回空索引后使用 GitCode，下载复用同一条线路");
        var scratch = Directory.CreateTempSubdirectory("kazumi-index-");
        try
        {
            var live = await builtin.BrowseAsync(scratch.FullName,default);
            Assert(live.Host == "raw.gitcode.com" && live.SavedUtc == null, "显示实际索引主机");
            routes.Offline = true;
            var stale = await builtin.BrowseAsync(scratch.FullName,default);
            Assert(stale.SavedUtc != null && stale.Items.SequenceEqual(live.Items), "断网浏览默认索引");
            try { await new RuleBookRepository("https://custom.example.org/", mocked).BrowseAsync(scratch.FullName,default); throw new Exception("自定义仓库泄漏默认缓存"); }
            catch (HttpRequestException) { }
            File.SetLastWriteTimeUtc(Path.Combine(scratch.FullName,"bangumi","rules-index.json"), DateTime.UtcNow.AddDays(-8));
            try { await builtin.BrowseAsync(scratch.FullName,default); throw new Exception("接受过期索引"); }
            catch (HttpRequestException) { }
        }
        finally { scratch.Delete(true); }
        routes.Offline = false;
        routes.OnlyGitCode = false;
        CatalogNetwork.Configure(null,ImageRoute.Direct,false);
        foreach (var instance in new[] { builtin, new RuleBookRepository("https://rules.example.org/",mocked) })
        {
            int count = routes.Hosts.Count;
            if (instance != builtin) CatalogNetwork.Configure(null,ImageRoute.Automatic);
            try { await instance.IndexAsync(default); throw new Exception("意外接受无效索引"); }
            catch (InvalidDataException) { }
            Assert(routes.Hosts.Count == count + 1,"关闭备用或自定义仓库时不转发");
        }
    }

    private sealed class Routes : HttpMessageHandler
    {
        internal bool OnlyGitCode, Offline;
        internal List<string> Hosts { get; } = [];
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            var uri = request.RequestUri!;
            Hosts.Add(uri.Host);
            if (Offline) throw new HttpRequestException();
            if (OnlyGitCode && uri.Host != "raw.gitcode.com")
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent("[]") });
            if (OnlyGitCode) Assert(uri.AbsolutePath.StartsWith("/gh_mirrors/ka/KazumiRules/raw/main/"), "GitCode 路径");
            bool alternate = uri.Host == "cdn.jsdelivr.net";
            string body = uri.AbsolutePath.EndsWith("index.json")
                ? alternate || OnlyGitCode ? """[{"name":"A","version":"2"}]""" : "<html>unavailable</html>"
                : Fixture("A",alternate ? "1" : "2");
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(body) });
        }
    }

    private sealed class StubIndex : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            var body = request.RequestUri!.AbsolutePath switch
            {
                "/sub/index.json" => """
                    [{"name":"A","version":"1.10"},{"name":"B","version":2},{"name":"C","version":1},
                     {"name":"D","version":1},{"name":"../escape","version":1},
                     {"name":"duplicate","version":"v1"},{"name":"duplicate","version":"v2"}]
                    """,
                "/sub/A.json" => Fixture("A","1.10"),
                "/sub/B.json" => Fixture("B","1"),
                "/sub/C.json" => throw new HttpRequestException(),
                "/sub/D.json" => Fixture("D","1"),
                _ => throw new Exception("意外请求")
            };
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(body) });
        }
    }
}
