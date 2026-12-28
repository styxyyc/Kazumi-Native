using System.Diagnostics;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Kazumi;
using Kazumi.Core;

internal static class DirectSmoke
{
    internal static void CheckPortrait()
    {
        // A three-band vertical image makes the chosen crop observable without the network.
        var pixels = new byte[30 * 90 * 4];
        for (int y = 0; y < 90; y++)
            for (int x = 0; x < 30; x++)
            {
                int p = (30*y+x)*4;
                pixels[p + (2-y/30)] = 255;
                pixels[p + 3] = 255;
            }
        var source = BitmapSource.Create(30,90,96,96,PixelFormats.Bgra32,null,pixels,120);
        foreach (bool poster in new[] { false, true })
        {
            var sample = new Border { Background = MainWindow.CreditBrush(source, poster), CornerRadius = new(15) };
            sample.Measure(new(30,30));
            sample.Arrange(new Rect(0,0,30,30));
            var rendered = new RenderTargetBitmap(30,30,96,96,PixelFormats.Pbgra32);
            rendered.Render(sample);
            byte[] pixel = new byte[4];
            rendered.CopyPixels(new Int32Rect(15,15,1,1),pixel,4,0);
            if (pixel[poster ? 1 : 2] < 250) throw new Exception("Unexpected portrait or poster crop");
        }
        Console.WriteLine("Top-aligned avatars and centred posters passed the pixel check.");
    }

    // Opt-in only. No user's library or history, no playback and no saved URL.
    internal static async Task CheckRules(string root)
    {
        foreach (var rule in StarterRule.All)
        {
            var config = new Library { FastStart = false };
            config.ApplyNetwork();
            rule.AddTo(config.Rules);
            var entry = new Entry(new Show(328313, "世界顶尖的暗杀者转生为异世界贵族"));
            var sources = new SourcePlayback(config,entry,root);
            var ep = new Episode(1,"第 1 集","");
            var clock = Stopwatch.StartNew();
            var run = new CandidateRun(sources,ep,_=>{});
            try
            {
                var result = await run.NextAsync();
                if(result?.Source.Rule?.Name!=rule.Draft.Name || result.Pending?.Any(e=>e.Number==1)!=true ||
                    !RuleClient.PublicHttps(result.Playable,out _) || ep.HasSource || entry.HasSources)
                    throw new Exception("No unambiguous public result from " + rule.Draft.Name);
                Console.WriteLine($"{rule.Draft.Name} {result.Source.Rule.Line} {clock.ElapsedMilliseconds} ms to media headers");
            }
            finally {run.Cancel();}
        }
    }

    internal static async Task Run(string root)
    {
        string scratch = Directory.CreateDirectory(Path.Combine(root, "network-" + Guid.NewGuid().ToString("N"))).FullName;
        var library = new Library();
        library.ApplyNetwork();
        var clock = Stopwatch.StartNew();
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(100));
        var ct = timeout.Token;
        var catalog = new Catalog(scratch);
        var art = new ArtworkCache(scratch);
        void Report(string s) => Console.WriteLine($"{clock.Elapsed.TotalSeconds:F1}s {s}");
        var calendar = catalog.CalendarAsync(ct);
        var popular = catalog.PopularAsync(ct);
        var season = catalog.SeasonAsync(2026,4,ct);
        var credits = catalog.CreditsAsync(1424, false, ct);
        var repo = new RuleBookRepository(RuleBookRepository.Default);
        var index = await repo.IndexAsync(ct);
        var rule = await repo.DownloadAsync(index.Items.First(i => i.Name == "lzizy"),ct);
        Report($"Official index {index.Items.Count}, checked {rule.Name} {rule.Version}.");
        var cast = await credits;
        if (cast.Count < 8 || !cast.Any(x => x.Name == "平泽唯")) throw new Exception("Missing test cast");
        Report($"Characters {cast.Count}. Loading avatars.");
        var pictures = Task.WhenAll(cast.Take(8).Select(x => art.GetAsync(x.Image,152)));
        var title = await catalog.DetailAsync(1424,ct);
        var episodes = await catalog.EpisodesAsync(1424,ct);
        var search = await catalog.SearchPageAsync(new("轻音少女"), ct:ct);
        var list = await popular;
        var week = await calendar;
        var batch = await season;
        Report($"Public routes | popular {list.Count}, schedule {week.Count}, season {batch.Items.Count}, {title.Title} {episodes.Count} episodes, results {search.Items.Count}, limited={search.Limited}.");
        if (list.Count == 0 || week.Count != 7 || batch.Items.Count == 0 || episodes.Count < 8 || !search.Items.Any(t => t.Id == 1424))
            throw new Exception("Insufficient direct results");
        var images = await pictures;
        Report($"Loaded {images.Count(i => i != null)} of 8 avatars.");
        var panel = new UniformGrid { Columns = 4, Rows = 2, Width = 800, Height = 252, Background = Brushes.White };
        foreach (var (i,bitmap) in images.Index())
        {
            var row = new StackPanel { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
            row.Children.Add(new Border { Width=80, Height=80, CornerRadius=new(40), Background = bitmap != null ? MainWindow.CreditBrush(bitmap,false) : Brushes.Gray });
            row.Children.Add(new TextBlock { Text=cast[i].Name, FontSize=14, Foreground=Brushes.Black, HorizontalAlignment=HorizontalAlignment.Center, Margin=new(0,4,0,0) });
            panel.Children.Add(row);
        }
        panel.Measure(new(800,252));panel.Arrange(new Rect(0,0,800,252));panel.UpdateLayout();
        var page = new RenderTargetBitmap(1200,378,144,144,PixelFormats.Pbgra32);
        page.Render(panel);
        var png = new PngBitmapEncoder();
        png.Frames.Add(BitmapFrame.Create(page));
        using (var file=File.Create(".builds/screens/cast-direct.png")) png.Save(file);
        var covers = await Task.WhenAll(list.Take(4).Select(x => art.GetAsync(x.Image,340)));
        Report($"Loaded {covers.Count(i => i!=null)} of 4 posters.");
        if (images.Any(x=>x==null) || covers.Any(x=>x==null)) throw new Exception("Direct artwork missing");
    }
}
