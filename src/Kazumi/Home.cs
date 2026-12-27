using System.Windows;
using System.Windows.Input;
using System.Windows.Threading;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private int feature;
    private readonly Dictionary<string, double> offsetsByShelf = [];
    private readonly DispatcherTimer rotation = new() { Interval = TimeSpan.FromSeconds(8) };
    private Action? rotateSlide;
    private int batch;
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

    private void Rotate(object? sender, EventArgs args)
    {
        if (!IsActive || activePlayer != null || !library.RotateFeatured || Shade.IsVisible || !SystemParameters.ClientAreaAnimation
            || WindowState == WindowState.Minimized || Scroll.VerticalOffset > 220) return;
        rotateSlide?.Invoke();
    }

    private void Shuffle()
    {
        batch++;
        feature = 0;
        if (popular.Count < 2) FetchHome();
        Render();
    }

    private void Home()
    {
        var all = Banners.Keys.Select(id => popular.FirstOrDefault(s => s.Id == id)).OfType<Show>()
            .Concat(popular).DistinctBy(x => x.Id).ToList();
        var slides = all.Count == 0 ? new List<Entry> { demo } :
            Enumerable.Range(0, Math.Min(6,all.Count)).Select(i => library.Resolve(all[(batch * 5 + i) % all.Count])).ToList();
        feature %= slides.Count;
        var spotlight = new Grid().Gap(Inset,58,Inset,0);
        Page.Children.Add(spotlight);
        void Rebuild()
        {
            spotlight.Children.Clear();
            spotlight.Children.Add(Hero(slides[feature], slides.Count, i => { feature = i; Rebuild(); }));
            rotation.Stop();
            if (slides.Count > 1 && library.RotateFeatured) rotation.Start();
        }
        rotation.Tick += Rotate;
        rotateSlide = () => { if (!spotlight.IsMouseOver) { feature = (feature + 1) % slides.Count; Rebuild(); } };
        Rebuild();
        var watching = library.History.Where(x => x.Suggested is { Finished: false }).ToList();
        if (watching.Count != 0) Shelf("继续观看", watching, Place.History, true);
        if (calendar.TryGetValue(Today, out var schedule) && schedule.Count != 0)
            Shelf("今日放送", schedule.Select(library.Resolve).ToList(), Place.Calendar);
        if (popular.Count > 0) Shelf("人气番剧", popular.Select(library.Resolve).ToList(), Place.Popular);
        else if (library.Online && busy) Page.Children.Add(Text("正在获取番剧资料…", 14, Muted).Gap(Inset,24,0,15));
        var following = library.Entries.Where(x => x.Following).ToList();
        if (following.Count != 0) Shelf("我的追番", following, Place.Following);
        var favorites = library.Entries.Where(x => x.Favorite).ToList();
        if (favorites.Count != 0) Shelf("我的喜爱", favorites, Place.Favorites);
        var local = library.Entries.Where(x => x.HasLocal).ToList();
        if (local.Count != 0) Shelf("本地媒体", local, Place.Local);
        if (popular.Count == 0 && local.Count == 0 && !busy)
        {
            Page.Children.Add(Text("打开媒体", 17, bold:true).Gap(Inset,28,0,16));
            Page.Children.Add(Row(Pill("选择视频", "file", () => PickFiles(null)), Pill("导入文件夹", "folder", () => PickFolder(null)).Gap(12),
                Pill("播放链接", "link", () => Link(null)).Gap(12)).Gap(Inset));
            Page.Children.Add(Text("也可以将视频或整个文件夹拖到窗口中。", 13, Muted).Gap(Inset,14));
        }
        if (popular.Count == 0 && library.Online && !busy) CatalogHint();
    }

    private Grid Hero(Entry entry, int count, Action<int> select)
    {
        var s = entry.Show;
        bool large = Main.ActualWidth >= 690;
        double height = Math.Min(large ? 378 : 342, Math.Max(286, ActualHeight * .56));
        var hero = new Grid { Height = height, ClipToBounds = true };
        hero.SizeChanged += (_,_) => hero.Clip = new RectangleGeometry(new(0,0,hero.ActualWidth,hero.ActualHeight),27,27);
        Backdrop(hero, s);
        var hit = ButtonOf("", "查看详情", () => Open(entry));
        hit.Opacity = 0;
        hero.Children.Add(hit);
        var content = new StackPanel { HorizontalAlignment = HorizontalAlignment.Left,
            VerticalAlignment = VerticalAlignment.Bottom, Width = Math.Min(410, Interior * .68) }.Gap(large ? 36 : 23,0,0,large ? 47 : 39);
        var title = Text(s.Title, large ? 21 : 19, "#FFFFFF",true);
        title.FontWeight = FontWeights.Bold;
        var heading = ButtonOf(title, s.Title, () => Open(entry));
        heading.HorizontalAlignment = HorizontalAlignment.Left;
        heading.ToolTip = s.Title;
        content.Children.Add(heading);
        content.Children.Add(Meta(s).Gap(1,9,0,12));
        string synopsis = s.Id switch {
            160209 => "一颗千年一遇的彗星划过夜空。生活在小镇的三叶和远在东京的泷，在梦中交换了彼此的人生。",
            _ => Clean(s.Summary)
        };
        if (synopsis.Length > 0)
        {
            var intro = Para(synopsis, 13, "#F2FFFFFF");
            intro.LineHeight = 20;
            intro.MaxHeight = 40;
            intro.Width = Math.Min(405, content.Width);
            intro.HorizontalAlignment = HorizontalAlignment.Left;
            intro.IsHitTestVisible = false;
            content.Children.Add(intro);
        }
        var controls = Row();
        var play = entry.Suggested?.Resume > 0 ? "继续播放" : s.Id == 0 ? "播放测试片" : "播放";
        var launch = ButtonOf(Row(IconOf("play",15,"#101010"), Text(play,14,"#101010",true).Gap(7)), play, () => Play(entry), "#FFFFFF");
        launch.SetResourceReference(StyleProperty,"Rounded");
        launch.MinWidth = 120;
        launch.Height = 46;
        launch.Padding = new(23,0,23,0);
        controls.Children.Add(launch);
        if (s.Id != 0)
        {
            var follow = Tool(entry.Following ? "check" : "plus", entry.Following ? "取消追番" : "加入追番",
                () => Follow(entry), 46, 23, "#FFFFFF");
            follow.Background = Ink("#6A161618");
            follow.SetResourceReference(StyleProperty, "Rounded");
            controls.Children.Add(follow.Gap(12));
        }
        content.Children.Add(controls.Gap(t:18));
        hero.Children.Add(content);

        if (count > 1)
        {
            var pager = Row();
            pager.HorizontalAlignment = HorizontalAlignment.Center;
            pager.VerticalAlignment = VerticalAlignment.Bottom;
            for (int i = 0; i < count; i++)
            {
                int index = i;
                var dot = new Border { Background = Ink(i == feature ? "#FFFFFF" : "#78FFFFFF"), Height = 5,
                    Width = i == feature ? 17 : 5, CornerRadius = new(3) };
                var button = ButtonOf(dot, $"精选 {i+1}", () => select(index));
                button.Padding = new(3,10,3,10);
                pager.Children.Add(button);
            }
            hero.Children.Add(pager.Gap(b:4));
            var paused = !library.RotateFeatured;
            var pause = Tool(paused ? "play" : "pause", paused ? "开始轮播" : "暂停轮播",
                () => { library.RotateFeatured = paused; Save(); select(feature); },28,12,"#FFFFFF");
            pause.Background = Ink("#73000000");
            pause.SetResourceReference(StyleProperty,"Rounded");
            pause.HorizontalAlignment = HorizontalAlignment.Right;
            pause.VerticalAlignment = VerticalAlignment.Bottom;
            hero.Children.Add(pause.Gap(0,0,14,14));
            var commands = Row(HoverArrow("left","上一部",() => select((feature+count-1)%count)),
                               HoverArrow("right","下一部", () => select((feature+1)%count)).Gap(6));
            commands.HorizontalAlignment = HorizontalAlignment.Right;
            commands.VerticalAlignment = VerticalAlignment.Top;
            hero.Children.Add(commands.Gap(0,13,13));
            HoverOnly(hero, commands);
        }
        return hero;
    }

    private static Button HoverArrow(string icon, string text, Action action)
    {
        var b = Tool(icon,text,action,30,15,"#FFFFFF");
        b.SetResourceReference(StyleProperty,"Rounded");
        b.Background = Ink("#970D0E10");
        return b;
    }

    private static void HoverOnly(FrameworkElement area, FrameworkElement commands)
    {
        void Update() => commands.Opacity = area.IsMouseOver || commands.IsKeyboardFocusWithin ? 1 : 0;
        area.MouseEnter += (_,_) => Update();
        area.MouseLeave += (_,_) => Update();
        commands.IsKeyboardFocusWithinChanged += (_,_) => Update();
        Update();
    }

    private static string Clean(string text) => string.Concat(text.Split('\n', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries));

    private void Backdrop(Grid box, Show show)
    {
        box.Background = Fade(true, (0,"#17171F"), (1,"#3C3442"));
        var artPanel = new Border();
        box.Children.Add(artPanel);
        LoadCover(artPanel, show, true);
        box.Children.Add(new Border { IsHitTestVisible = false, Background = Fade(true,
            (0,"#BC08080B"), (.22,"#8909090C"), (.52,"#35090A0D"), (.85,"#05090A10"), (1,"#13090A10")) });
        box.Children.Add(new Border { IsHitTestVisible = false, Background = Fade(false,
            (0,"#0D080910"), (.50,"#0A0D0E13"), (.74,"#47101114"), (1,"#ED030305")) });
    }

    private async void LoadCover(Border panel, Show s, bool wide)
    {
        var url = wide ? Banner(s) : "";
        var width = wide ? 2300 : 490;
        var result = library.Online || s.Id == 0
            ? await art.GetAsync(url.Length > 0 ? url : s.Image, width) : null;
        if (result == null && url.Length != 0 && library.Online) result = await art.GetAsync(s.Image, width);
        if (result == null && s.Id != 0 && library.Resolve(s).Current is { Online:false, HasSource:true } file)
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
            meta.Children.Add(IconOf("star", 14, "#FFD400"));
            meta.Children.Add(Text(s.Rating.ToString("0.0"), 13, "#FFD400", true).Gap(6));
        }
        void Item(string label)
        {
            if (meta.Children.Count > 0) meta.Children.Add(Text("•", 11, "#A5FFFFFF").Gap(8,0,8));
            meta.Children.Add(Text(label,12,"#F0F1F2",true));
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
        double width = wide ? Main.ActualWidth >= 690 ? 276 : 222 : Main.ActualWidth >= 690 ? 157 : 127;
        var block = new StackPanel().Gap(0,29,0,0);
        var header = new Grid().Gap(Inset,0,Inset,11);
        var more = ButtonOf(Row(Text(title,16,bold:true), IconOf("right", 14, Muted).Gap(5,2)), title, () =>
        {
            if (target == Place.Calendar) day = Today;
            Go(target,true);
        });
        more.HorizontalAlignment = HorizontalAlignment.Left;
        header.Children.Add(more);
        var items = Row();
        var strip = new ScrollViewer { Content = items, HorizontalScrollBarVisibility = ScrollBarVisibility.Hidden,
            VerticalScrollBarVisibility = ScrollBarVisibility.Disabled, PanningMode = PanningMode.HorizontalOnly };
        strip.ScrollChanged += (_,_) => offsetsByShelf[title] = strip.HorizontalOffset;
        strip.PreviewMouseWheel += (_,e) =>
        {
            if (!Keyboard.Modifiers.HasFlag(ModifierKeys.Shift)) return;
            strip.ScrollToHorizontalOffset(strip.HorizontalOffset - e.Delta);
            e.Handled = true;
        };
        foreach (var e in entries)
        {
            var tile = Card(e,width,wide).Gap(l:items.Children.Count == 0 ? Inset : 13);
            tile.VerticalAlignment = VerticalAlignment.Top;
            items.Children.Add(tile);
        }
        items.Margin = new(0,0,Inset,0);
        void Turn(int delta)
        {
            double step = width + 13;
            double count = Math.Max(1,Math.Floor(Interior/step));
            strip.ScrollToHorizontalOffset(Math.Clamp(strip.HorizontalOffset + delta * count * step, 0, strip.ScrollableWidth));
        }
        var prev = Tool("left", "上一页", () => Turn(-1), 24, 14);
        var next = Tool("right", "下一页", () => Turn(1), 24, 14);
        var arrows = Row(prev, next.Gap(4));
        arrows.HorizontalAlignment = HorizontalAlignment.Right;
        if (entries.Count * (width+13) > Interior) header.Children.Add(arrows);
        HoverOnly(block, arrows);
        block.Children.Add(header);
        block.Children.Add(strip);
        Page.Children.Add(block);
        strip.ScrollToHorizontalOffset(offsetsByShelf.GetValueOrDefault(title));
    }

    private int Columns() => Math.Clamp((int)Math.Round((Interior+16)/172), 3, 10);

    private Button Card(Entry entry, double width, bool wide = false)
    {
        var s = entry.Show;
        var h = Math.Round(width * (wide ? .5625 : 1.43));
        var stack = new StackPanel { Width = width };
        var poster = new Grid { Width = width, Height = h, Clip = new RectangleGeometry(new(0,0,width,h),11,11) };
        var tint = Math.Abs(s.Id % 4) switch { 0 => "#394966", 1 => "#524152", 2 => "#395054", _ => "#695046" };
        var image = new Border { Background = Fade(false, (0,tint),(1,"#22222B")),
            Child = IconOf("screen", 40, "#8AFFFFFF") };
        poster.Children.Add(image);
        LoadCover(image,s,wide);
        if (s.Rating > 0 && !wide)
        {
            var rating = Row(IconOf("star",10,"#FFD400"), Text(s.Rating.ToString("0.0"),11,"#FFFFFF",true).Gap(4));
            poster.Children.Add(new Border { Background = Ink("#B0101012"), CornerRadius = new(13), Child = rating,
                HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top,
                Padding = new(7,3,7,3) }.Gap(8,8,8,8));
        }
        if (wide)
        {
            var resume = Tool("play","续播 " + s.Title, () => Play(entry), 39, 17, "#FFFFFF");
            resume.SetResourceReference(StyleProperty,"Rounded");
            resume.Background = Ink("#9D090B0D");
            poster.Children.Add(resume);
        }
        if (entry.Current is { Position: >0, Duration: >0 } ep)
            poster.Children.Add(new Border { Background = Ink(Amber), Width = width * Math.Clamp((double)ep.Position/ep.Duration,0,1),
                Height = 4, VerticalAlignment = VerticalAlignment.Bottom, HorizontalAlignment = HorizontalAlignment.Left });
        stack.Children.Add(poster);
        var label = Para(s.Title,13,Pale);
        label.FontWeight = FontWeights.SemiBold;
        label.LineHeight = 18;
        label.MaxHeight = 36;
        stack.Children.Add(label.Gap(1,7));
        if (entry.Items.Count > 0)
            stack.Children.Add(Text(Progress(entry),12,Muted).Gap(1,4));
        var b = ButtonOf(stack,s.Title, () => Open(entry));
        b.ToolTip = s.Title;
        b.PreviewMouseRightButtonUp += (_, ev) => { ev.Handled = true; ShowEntryActions(entry); };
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
