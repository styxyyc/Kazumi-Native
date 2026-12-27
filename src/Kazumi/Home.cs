using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private int feature;
    private readonly Dictionary<string, int> starts = [];
    // Public catalog references. The application fetches artwork as needed, never embeds it.
    private static readonly Dictionary<int, string> Banners = new()
    {
        [160209] = "21519-1ayMXgNlmByb", [328609] = "130003-5F90a7BtsPQN",
        [10380] = "n9253-JIhmKgBKsWUN", [29648] = "14741-7RMdUd7tVfSu",
        [265] = "30-gEMoHHIqxDgN", [400602] = "154587-ivXNJ23SM1xB",
        [55770] = "16498-8jpFCOcDmneX", [9717] = "9756-d5M8NffgJJHB",
        [1424] = "5680-Mc9n4eFI4i0Y", [9912] = "10165-1O0xQsic1qpB",
        [10639] = "10087-32MFY9VnJQ7I", [51] = "2167", [876] = "4181"
    };

    private static string Banner(Show s) => Banners.TryGetValue(s.Id, out var path)
        ? "https://s4.anilist.co/file/anilistcdn/media/anime/banner/" + path + ".jpg" : s.Banner;

    private void Home()
    {
        var picks = Banners.Keys.Select(id => popular.FirstOrDefault(s => s.Id == id)).OfType<Show>().Take(5).ToList();
        if (picks.Count == 0) picks = popular.Take(5).ToList();
        var slides = picks.Select(library.Resolve).ToList();
        if (slides.Count == 0) slides.Add(demo);
        feature %= slides.Count;
        var spotlight = new Grid();
        Page.Children.Add(spotlight);
        void Rebuild()
        {
            spotlight.Children.Clear();
            spotlight.Children.Add(Hero(slides[feature], slides.Count, i => { feature = i; Rebuild(); }));
        }
        Rebuild();

        var watching = library.History.Where(x => x.Suggested is { Finished: false }).ToList();
        if (watching.Count != 0) Shelf("继续观看", watching, Place.History, true);
        if (popular.Count > 0) Shelf("人气番剧", popular.Select(library.Resolve).ToList(), Place.Popular);
        else if (library.Online && busy) Page.Children.Add(Text("正在获取番剧资料…", 14, Muted).Gap(Inset,18,0,15));
        if (calendar.TryGetValue(Today, out var schedule) && schedule.Count != 0)
            Shelf("今日放送", schedule.Select(library.Resolve).ToList(), Place.Calendar);
        var following = library.Entries.Where(x => x.Following).ToList();
        if (following.Count != 0) Shelf("我的追番", following, Place.Following);
        var local = library.Entries.Where(x => x.Items.Any(ep => !ep.Online)).ToList();
        if (local.Count != 0) Shelf("本地视频", local, Place.Local);
        if (popular.Count == 0 && local.Count == 0)
        {
            Page.Children.Add(Text("打开媒体", 21, bold:true).Gap(Inset,14,0,18));
            Page.Children.Add(Row(Pill("选择视频", "file", () => PickFiles(null)), Pill("导入文件夹", "folder", () => PickFolder(null)).Gap(12),
                Pill("播放链接", "link", () => Link(null)).Gap(12)).Gap(Inset));
            Page.Children.Add(Text("也可以将视频或整个文件夹拖到窗口中。", 14, Muted).Gap(Inset,16));
        }
        if (popular.Count == 0 && library.Online && !busy) CatalogHint();
    }

    private Grid Hero(Entry entry, int count, Action<int> select)
    {
        var s = entry.Show;
        var height = Math.Clamp(ActualHeight * .51, 344, 510);
        var hero = new Grid { Height = height, ClipToBounds = true };
        Backdrop(hero, s);
        var hit = ButtonOf("", "查看 " + s.Title, () => Open(entry));
        hit.Opacity = 0;
        hero.Children.Add(hit);
        var content = new StackPanel { HorizontalAlignment = HorizontalAlignment.Left,
            VerticalAlignment = VerticalAlignment.Bottom, Width = Math.Min(500, Interior * .62) }.Gap(Inset,0,0,46);
        var title = Text(s.Title, s.Title.Length > 11 ? 33 : 46, bold:true);
        title.FontWeight = FontWeights.Bold;
        var heading = ButtonOf(title, s.Title, () => Open(entry));
        heading.HorizontalAlignment = HorizontalAlignment.Left;
        heading.ToolTip = s.Title;
        content.Children.Add(heading);
        content.Children.Add(Meta(s).Gap(1,12,0,13));
        string synopsis = s.Id switch {
            160209 => "一颗千年一遇的彗星划过夜空。生活在小镇的三叶和远在东京的泷，在梦中交换了彼此的人生。",
            _ => Clean(s.Summary)
        };
        var intro = Para(synopsis, 15, "#E0E1E6");
        intro.MaxHeight = intro.LineHeight * 2;
        intro.Width = Math.Min(418, content.Width);
        intro.HorizontalAlignment = HorizontalAlignment.Left;
        intro.IsHitTestVisible = false;
        content.Children.Add(intro);
        var controls = Row();
        controls.Children.Add(Pill(s.Id == 0 ? "播放测试片" : entry.Suggested?.Resume > 0 ? "继续播放" : "播放",
            "play", () => Play(entry), true));
        if (s.Id != 0)
        {
            var follow = Tool(entry.Following ? "check" : "plus", entry.Following ? "取消追番" : "加入追番",
                () => Follow(entry), 42, 21, entry.Following ? Amber : Pale);
            follow.Background = Ink("#36FFFFFF");
            follow.SetResourceReference(StyleProperty, "Rounded");
            controls.Children.Add(follow.Gap(12));
            var detail = ButtonOf(Row(Text("查看详情", 14, "#EFEFF2"), IconOf("right", 14).Gap(3)), "查看详情", () => Open(entry));
            detail.Padding = new(11,9,11,9);
            controls.Children.Add(detail.Gap(8));
        }
        content.Children.Add(controls.Gap(t:22));
        hero.Children.Add(content);

        if (count > 1)
        {
            var pager = Row();
            pager.HorizontalAlignment = HorizontalAlignment.Right;
            pager.VerticalAlignment = VerticalAlignment.Bottom;
            for (int i = 0; i < count; i++)
            {
                int index = i;
                var dot = new Border { Background = Ink(i == feature ? Pale : "#78FFFFFF"), Height = 5,
                    Width = i == feature ? 20 : 5, CornerRadius = new(3) };
                var button = ButtonOf(dot, $"精选 {i+1}", () => select(index));
                button.Padding = new(4,10,4,10);
                pager.Children.Add(button);
            }
            pager.Children.Add(Tool("left", "上一部", () => select((feature + count - 1) % count), 30, 16).Gap(10));
            pager.Children.Add(Tool("right", "下一部", () => select((feature + 1) % count), 30, 16));
            hero.Children.Add(pager.Gap(0,0,Inset,41));
        }
        return hero;
    }

    private static string Clean(string text) => string.Concat(text.Split('\n', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries));

    private void Backdrop(Grid box, Show show)
    {
        box.Background = Fade(true, (0,"#17171F"), (1,"#3C3442"));
        var artPanel = new Border();
        box.Children.Add(artPanel);
        LoadCover(artPanel, show, true);
        box.Children.Add(new Border { IsHitTestVisible = false, Background = Fade(true,
            (0,"#E60D0E13"), (.19,"#AF0C0D13"), (.50,"#420B0C11"), (.83,"#08090A10"), (1,"#20090A10")) });
        box.Children.Add(new Border { IsHitTestVisible = false, Background = Fade(false,
            (0,"#85090A10"), (.26,"#060D0E13"), (.52,"#000D0E13"), (.79,"#5A101114"), (.994,Base), (1,Base)) });
    }

    private async void LoadCover(Border panel, Show s, bool wide)
    {
        var url = wide ? Banner(s) : "";
        var width = wide ? 2300 : 490;
        var result = library.Online || s.Id == 0
            ? await art.GetAsync(url.Length > 0 ? url : s.Image, width) : null;
        if (result == null && url.Length != 0 && library.Online) result = await art.GetAsync(s.Image, width);
        if (result == null && s.Id != 0 && library.Resolve(s).Current is { Online:false } file)
            result = await LocalThumbnail.LoadAsync(file.Source);
        if (result == null) return;
        var brush = new ImageBrush(result) { Stretch = Stretch.UniformToFill };
        if (wide && result.PixelHeight > result.PixelWidth)
            brush.Viewbox = new Rect(0,.09,1,.55);
        if (wide && result.PixelWidth > 3 * result.PixelHeight && s.Id == 160209)
            brush.Viewbox = new Rect(.22,.1,.78,.90);
        if (wide && s.Id is 265 or 10380)
            brush.Viewbox = new Rect(0,0,.81,1);
        panel.Background = brush;
        panel.Child = null;
        RenderOptions.SetBitmapScalingMode(panel, BitmapScalingMode.HighQuality);
        if (SystemParameters.ClientAreaAnimation && panel.IsLoaded)
            panel.BeginAnimation(OpacityProperty, new DoubleAnimation(0, 1, TimeSpan.FromMilliseconds(230)));
    }

    private static StackPanel Meta(Show s)
    {
        var meta = Row();
        if (s.Rating > 0)
        {
            meta.Children.Add(IconOf("star", 15, "#FFBE60"));
            meta.Children.Add(Text(s.Rating.ToString("0.0"), 15, "#FFCB78", true).Gap(6));
        }
        void Item(string label)
        {
            if (meta.Children.Count > 0) meta.Children.Add(Text("•", 11, "#A5FFFFFF").Gap(12,0,12));
            meta.Children.Add(Text(label,14,"#E7E8ED",true));
        }
        if (s.Id == 0) { Item("原创短片"); Item("40 秒"); Item("静音"); }
        if (s.Date.Length >= 4) Item(s.Date[..4]);
        if (s.Episodes > 0) Item(s.Id == 160209 ? "剧场版" : $"全 {s.Episodes} 集");
        if (s.Id == 160209) Item("新海诚");
        else if (s.Tags?.FirstOrDefault(t => t is "奇幻" or "科幻" or "恋爱" or "日常" or "音乐" or "搞笑" or "冒险") is { } tag) Item(tag);
        return meta;
    }

    private void Shelf(string title, List<Entry> entries, Place target, bool wide = false)
    {
        var count = wide ? Math.Clamp((int)(Interior/245),2,6) : Columns();
        var block = new StackPanel().Gap(Inset,10,Inset,18);
        var header = new Grid();
        var more = ButtonOf(Row(Text(title,21,bold:true), IconOf("right", 17, Muted).Gap(7,3)), title, () =>
        {
            if (target == Place.Calendar) day = Today;
            Go(target,true);
        });
        more.HorizontalAlignment = HorizontalAlignment.Left;
        header.Children.Add(more);
        var items = Row();
        int start = Math.Min(starts.GetValueOrDefault(title), Math.Max(0,entries.Count-count));
        var prev = Tool("left", "上一页", null, 30, 17);
        var next = Tool("right", "下一页", null, 30, 17);
        prev.Click += (_,_) => Turn(-count);
        next.Click += (_,_) => Turn(count);
        var arrows = Row(prev, next.Gap(4));
        arrows.HorizontalAlignment = HorizontalAlignment.Right;
        if (entries.Count > count) header.Children.Add(arrows);
        block.Children.Add(header.Gap(b:16));
        block.Children.Add(items);
        Page.Children.Add(block);
        Turn(0);

        void Turn(int delta)
        {
            start = starts[title] = Math.Clamp(start + delta,0,Math.Max(0,entries.Count-count));
            prev.IsEnabled = start > 0;
            next.IsEnabled = start + count < entries.Count;
            items.Children.Clear();
            double width = Math.Floor((Interior - 16*(count-1))/count);
            foreach (var e in entries.Skip(start).Take(count))
                items.Children.Add(Card(e, width, wide).Gap(l:items.Children.Count == 0 ? 0 : 16));
        }
    }

    private int Columns() => Math.Clamp((int)Math.Round((Interior+16)/172), 3, 10);

    private Button Card(Entry entry, double width, bool wide = false)
    {
        var s = entry.Show;
        var h = Math.Round(width * (wide ? .56 : 1.405));
        var stack = new StackPanel { Width = width };
        var poster = new Grid { Width = width, Height = h, Clip = new RectangleGeometry(new(0,0,width,h),11,11) };
        var tint = Math.Abs(s.Id % 4) switch { 0 => "#394966", 1 => "#524152", 2 => "#395054", _ => "#695046" };
        var image = new Border { Background = Fade(false, (0,tint),(1,"#22222B")),
            Child = IconOf("screen", 40, "#8AFFFFFF") };
        poster.Children.Add(image);
        LoadCover(image,s,wide);
        if (s.Rating > 0 && !wide)
        {
            var rating = Row(IconOf("star",11,"#FFBD55"), Text(s.Rating.ToString("0.0"),12,Pale,true).Gap(4));
            poster.Children.Add(new Border { Background = Ink("#CB121217"), CornerRadius = new(6), Child = rating,
                HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top,
                Padding = new(7,3,7,3) }.Gap(8,8,8,8));
        }
        if (wide)
        {
            poster.Children.Add(new Border { Background = Ink("#80000000"), CornerRadius = new(20),
                Child = IconOf("play",17), Width = 38, Height = 38 });
        }
        if (entry.Current is { Position: >0, Duration: >0 } ep)
            poster.Children.Add(new Border { Background = Ink(Amber), Width = width * Math.Clamp((double)ep.Position/ep.Duration,0,1),
                Height = 4, VerticalAlignment = VerticalAlignment.Bottom, HorizontalAlignment = HorizontalAlignment.Left });
        stack.Children.Add(poster);
        stack.Children.Add(Text(s.Title, 14, bold:true).Gap(1,10));
        string subtitle = entry.Items.Count > 0 ? Progress(entry) : CaptionFor(s);
        stack.Children.Add(Text(subtitle,12.5,Muted).Gap(1,4));
        var b = ButtonOf(stack,s.Title, () => { if (wide) Play(entry); else Open(entry); });
        b.ToolTip = s.Title;
        b.MouseEnter += (_, _) => image.Opacity = .80;
        b.MouseLeave += (_, _) => image.Opacity = 1;
        return b;
    }

    private static string CaptionFor(Show s) => string.Join("   ·   ", new[] { s.Date.Length >= 4 ? s.Date[..4] : "",
        s.Episodes > 0 ? $"{s.Episodes} 集" : "" }.Where(x => x.Length != 0));
    private static string Clock(long ms) => TimeSpan.FromMilliseconds(Math.Max(0,ms)).ToString(ms >= 3600000 ? @"h\:mm\:ss" : @"mm\:ss");
    private static string Progress(Entry e) => e.Watched == null || e.Current is not { } ep ? $"{e.Items.Count} 集   ·   {e.SourceName}"
        : $"第 {ep.Number} 集   ·   " + (ep.Finished ? "已看完" : Clock(ep.Resume));
}
