using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Runtime.CompilerServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Kazumi;
using Kazumi.Core;

internal static class RouteSelectionSmoke
{
    internal sealed class Routes(Library config, Entry entry, string root, string sample)
        : SourcePlayback(config, entry, root)
    {
        public int Started, Finished;
        public bool Block, Empty, Unavailable;
        public bool MultipleBatches;
        private readonly RuleClient client = new(RuleBookSamples.Template.Replace(".invalid", ".com"));
        internal override async IAsyncEnumerable<List<ResolvedLine>> Matches(int episode, IEnumerable<RuleClient> clients,
            Action<RuleHit> collect, [EnumeratorCancellation] CancellationToken token)
        {
            await Task.Delay(30,token);
            if (Empty) yield break;
            ResolvedLine Line(string name)
            {
                var line = new SourceLineup(new(name,[new("第 1 集","https://public.example.com/" + name)]));
                return new(new(client,new("候选线路测试","show")),line,line.Select(line.Find(episode)!,episode,false));
            }
            if (MultipleBatches)
            {
                yield return [Line("slow"),Line("slow2")];
                await Task.Delay(90,token);
                yield return [Line("fast")];
            }
            else yield return [Line("slow"), Line("fast")];
        }

        internal override async Task<ResolvedMedia?> Address(PlaySource source,CancellationToken ct)
        {
            Started++;
            try
            {
                if (Unavailable) throw new HttpRequestException("private-location", null, HttpStatusCode.BadGateway);
                if (Block || source.Rule?.Line != "fast") await Task.Delay(Timeout.Infinite,ct);
                await Task.Delay(50,ct);
                return new(sample);
            }
            finally { Finished++; }
        }
    }

    internal static async Task Run(Window owner, string root, string sample)
    {
        var entry = new Entry(new Show(22, "候选线路测试"));
        var config = new Library { Online = false, SystemMediaControls=false };
        var item = new Episode(1,"第 1 集","");
        foreach (var separate in new[]{false,true})
        {
            var routes = new Routes(config,entry,root,sample){ MultipleBatches=separate };
            var run = new CandidateRun(routes,item,_=>{});
            var timer = Stopwatch.StartNew();
            try
            {
                var first = await run.NextAsync().WaitAsync(TimeSpan.FromSeconds(2));
                if (first?.Source.Rule?.Line != "fast" || entry.HasSources || item.HasSource)
                    throw new Exception("Blocked sibling or premature binding");
                Console.WriteLine($"Fast route in {timer.ElapsedMilliseconds} ms with {routes.Started-1} blocked, separate provider={separate}.");
            }
            finally { run.Cancel(); }
            await Until(()=>routes.Started == routes.Finished,"abandoned page");
        }
        var unavailable = new Routes(config,entry,root,sample) { Unavailable = true };
        var unreachable = new CandidateRun(unavailable,item,_=>{});
        try
        {
            if (await unreachable.NextAsync() != null || unavailable.Trials.Count != 2 ||
                unavailable.Trials.Any(t => t.Result != "来源返回 HTTP 502") || unavailable.FailureHint?.Contains("502") != true)
                throw new Exception("Expected a sanitised per-route HTTP error");
        }
        finally { unreachable.Cancel(); }
        var none = new Routes(config,entry,root,sample){ Block=true };
        var pending = new CandidateRun(none,item,_=>{}, timeoutMs:280);
        try { await pending.NextAsync(); throw new Exception("Candidate deadline ignored"); }
        catch(TimeoutException) { }
        await Until(()=>none.Started > 0 && none.Finished == none.Started,"cancelled candidate work");
        var empty = new Routes(config,entry,root,sample){ Empty=true };
        var player = new PlayerWindow(entry,item,config,()=>{}) { Sources=empty,Owner=owner,ShowActivated=false,ShowInTaskbar=false,DataRoot=root };
        try
        {
            player.Show();
            await Until(()=>player.Retry.IsVisible,"no choices");
            if(!player.IsVisible || !player.ChooseSource.IsVisible || player.ManualRequest != null ||
                !player.Preparing.IsVisible || player.Finding.IsVisible) throw new Exception("No recoverable empty state");
            empty.Empty=false;
            player.Retry.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            await Until(()=>player.CurrentPlayer?.Time > 200 && player.PlayButton.IsEnabled,"retry with fast sibling");
            if(player.Preparing.IsVisible || entry.Current?.Primary?.Rule?.Line != "fast") throw new Exception("Did not commit on playback");
            await Until(()=>empty.Started==empty.Finished,"first frame cancelled leftovers");
        }
        finally {player.Close();}

        await SwitchRoutesSmoke.Run(owner, root, sample);
        using var http = new HttpClient(new HeaderSource());
        foreach(var bad in new[]{"html","redirect","redirect-local","loop"})
        {
            try { await WebMediaResolver.DirectAsync("https://video.example.org/"+bad,default,http);throw new Exception("Accepted bad line " + bad); }
            catch(InvalidDataException) { }
        }
        if(!(await WebMediaResolver.DirectAsync("https://video.example.org/good",default,http)).EndsWith("/media"))
            throw new Exception("Valid HTTPS playlist rejected");
        Console.WriteLine("Deadline, cancellation, error, retry, header validation and post-frame commit passed.");
    }

    internal static async Task Until(Func<bool> check,string context)
    {
        for(int i=0;i<130;i++)
        {
            if(check())return;
            await Task.Delay(60);
        }
        throw new Exception("Timed out checking " + context);
    }

    private sealed class HeaderSource : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request,CancellationToken ct)
        {
            var uri=request.RequestUri!;
            if(uri.Host!="video.example.org") throw new Exception("Followed disallowed redirect");
            string? next=uri.AbsolutePath switch
            {
                "/redirect"=>"http://video.example.org/plain",
                "/redirect-local"=>"https://127.0.0.1/secret",
                "/loop"=>"/loop",
                "/good"=>"/media",
                _=>null
            };
            var response=new HttpResponseMessage(next!=null?HttpStatusCode.Found:HttpStatusCode.OK);
            if(next!=null) response.Headers.Location=new Uri(next,UriKind.RelativeOrAbsolute);
            response.Content=new StringContent(uri.AbsolutePath=="/media" ? "#EXTM3U\n#EXT-X-VERSION:3" : "");
            response.Content.Headers.ContentType=new(uri.AbsolutePath=="/media"?"application/vnd.apple.mpegurl":"text/html");
            return Task.FromResult(response);
        }
    }
}
