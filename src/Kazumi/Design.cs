using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;

namespace Kazumi;

internal static class Design
{
    internal const string Base = "@base", Pale = "@label", Muted = "@secondary", Quiet = "@tertiary";
    internal const string Amber = "@accent", Surface = "@surface", Fill = "@fill", Hairline = "@line", OnAccent = "@onAccent";
    internal const string Selected = "@selected", RailFill = "@sidebar", AccentFill = "@tint", Opposite = "@opposite";
    private static readonly Dictionary<string, SolidColorBrush> Brushes = [];
    internal static bool Dark { get; private set; } = true;
    private static string accent = "#54D8EB";

    internal static bool SystemDark()
    {
        try
        {
            return Microsoft.Win32.Registry.GetValue(
                @"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize",
                "AppsUseLightTheme", 1) is 0;
        }
        catch (Exception e) when (e is UnauthorizedAccessException or System.Security.SecurityException or IOException) { return false; }
    }

    internal static void SetAppearance(string mode, string color)
    {
        Dark = mode == "Dark" || (mode != "Light" && SystemDark());
        accent = AccentHex(color, Dark);
        var theme = Application.Current.Resources;
        foreach (var (key, value) in new Dictionary<string,string>
        {
            ["WindowSurface"] = Base, ["PanelSurface"] = Surface, ["FieldSurface"] = Fill,
            ["LabelBrush"] = Pale, ["SecondaryBrush"] = Muted, ["FocusBrush"] = Amber,
            ["LineBrush"] = Hairline, ["RailBrush"] = RailFill, ["HoverBrush"] = Dark ? "#15FFFFFF" : "#0D000000",
            ["ScrollBrush"] = Dark ? "#77FFFFFF" : "#66000000", ["DialogBrush"] = Dark ? "#303134" : "#FCFCFD"
        }) theme[key] = Ink(value);
    }

    internal static string AccentHex(string name, bool dark) => name switch
    {
        "Pink" => dark ? "#FF82AB" : "#B21D58",
        "Indigo" => dark ? "#ABABFF" : "#5041AF",
        "Orange" => dark ? "#FFAB69" : "#AD4705",
        _ => dark ? "#53D8EB" : "#006B80"
    };

    internal static SolidColorBrush Ink(string hex)
    {
        string value = hex switch
        {
            Base => Dark ? "#242527" : "#FFFFFF",
            RailFill => Dark ? "#2A2B2D" : "#F7F7F8",
            Selected => Dark ? "#424447" : "#E6E6E9",
            Pale => Dark ? "#F0F0F1" : "#202123",
            Opposite => Dark ? "#17181A" : "#FFFFFF",
            Muted => Dark ? "#BBBCBF" : "#606267",
            Quiet => Dark ? "#9C9EA3" : "#71747A",
            Surface => Dark ? "#303133" : "#F7F7F8",
            Fill or "#0DFFFFFF" or "#0EFFFFFF" or "#12FFFFFF" or "#35FFFFFF" => Dark ? "#38393C" : "#F1F1F3",
            Hairline or "#16FFFFFF" => Dark ? "#22FFFFFF" : "#17000000",
            Amber => accent,
            OnAccent => Dark ? "#101416" : "#FFFFFF",
            AccentFill or "#22FF994E" or "#20FF994E" or "#27FF994E" or "#26FF9D53" or "#32FF9948" =>
                (Dark ? "#32" : "#19") + accent[1..],
            _ => hex
        };
        if (Brushes.TryGetValue(value, out var b)) return b;
        b = new SolidColorBrush((Color)ColorConverter.ConvertFromString(value));
        b.Freeze();
        return Brushes[value] = b;
    }

    internal static LinearGradientBrush Fade(bool across, params (double at, string color)[] stops)
    {
        var brush = new LinearGradientBrush { StartPoint = new(0, 0), EndPoint = across ? new(1, 0) : new(0, 1) };
        foreach (var (at, color) in stops) brush.GradientStops.Add(new(Ink(color).Color, at));
        return brush;
    }

    internal static TextBlock Text(string s, double size = 14, string color = Pale, bool bold = false) =>
        new() { Text = s, Foreground = Ink(color), FontSize = size,
            FontWeight = bold ? FontWeights.SemiBold : FontWeights.Normal, VerticalAlignment = VerticalAlignment.Center,
            TextTrimming = TextTrimming.CharacterEllipsis };

    internal static TextBlock Para(string s, double size = 14, string color = Muted)
    {
        var t = Text(s, size, color);
        t.TextWrapping = TextWrapping.Wrap;
        t.LineHeight = size * 1.66;
        t.LineStackingStrategy = LineStackingStrategy.BlockLineHeight;
        return t;
    }

    internal static StackPanel Row(params UIElement[] elements)
    {
        var result = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        foreach (var e in elements) result.Children.Add(e);
        return result;
    }

    internal static T Gap<T>(this T item, double l = 0, double t = 0, double r = 0, double b = 0) where T : FrameworkElement
    {
        item.Margin = new(l, t, r, b);
        return item;
    }

    internal static Border Line() => new() { Background = Ink("#16FFFFFF"), Height = 1 };

    private static readonly Dictionary<string, string> Icons = new()
    {
        ["keyboard"] = "M4 5 H20 Q22 5 22 7 V17 Q22 19 20 19 H4 Q2 19 2 17 V7 Q2 5 4 5 Z M6 9 h.4 M10 9 h.4 M14 9 h.4 M18 9 h.4 M6 12 h.4 M10 12 h.4 M14 12 h.4 M18 12 h.4 M8 15 H16",
        ["shuffle"] = "M3 6 H5 C10 6 14 18 18 18 H21 M17 14 L21 18 17 22 M3 18 H5 C10 18 14 6 18 6 H21 M17 2 L21 6 17 10",
        ["down"] = "M5 9 L12 16 19 9", ["more"] = "M4 12 h1 M11.5 12 h1 M19 12 h1",
        ["tiles"] = "M3 3 H10 V10 H3 Z M14 3 H21 V10 H14 Z M3 14 H10 V21 H3 Z M14 14 H21 V21 H14 Z",
        ["list"] = "M3 5 H4 M8 5 H21 M3 12 H4 M8 12 H21 M3 19 H4 M8 19 H21",
        ["download"] = "M12 3 V15 M6.5 10 L12 15.5 L17.5 10 M3 15 V19 Q3 21 5 21 H19 Q21 21 21 19 V15",
        ["cloud"] = "M6 18.5 A4.5 4.5 0 0 1 5.7 9.5 A6.6 6.6 0 0 1 18.5 10 A4.3 4.3 0 0 1 18 18.5 Z",
        ["drive"] = "M3 13 L6 5 H18 L21 13 V18 Q21 19 19 19 H5 Q3 19 3 18 Z M3 13 H21 M7 16 H8 M11 16 H12",
        ["newList"] = "M21 13 V18 Q21 20 19 20 H5 Q3 20 3 18 V6 Q3 4 5 4 H9 L11 7 H13 M3 10 H13 M18 3 V11 M14 7 H22",
        ["home"] = "M3 10 L12 2.8 21 10 V19 Q21 21 19 21 H15 V14 H9 V21 H5 Q3 21 3 19 Z",
        ["library"] = "M7 2 H17 M5 5 H19 M4 8 H20 Q21 8 21 10 V19 Q21 21 19 21 H5 Q3 21 3 19 V10 Q3 8 4 8 Z",
        ["date"] = "M5 5 H19 Q21 5 21 7 V19 Q21 21 19 21 H5 Q3 21 3 19 V7 Q3 5 5 5 Z M8 3 V7 M16 3 V7 M3 10 H21 M8 14 h1 M12 14 h1 M16 14 h1 M8 17 h1 M12 17 h1",
        ["search"] = "M18 10.5 A7.5 7.5 0 1 0 3 10.5 A7.5 7.5 0 0 0 18 10.5 M16 16 L21 21",
        ["heart"] = "M12 21 C10 19 2 14 2 8.4 A5.2 5.2 0 0 1 12 6.5 A5.2 5.2 0 0 1 22 8.4 C22 14 14 19 12 21 Z",
        ["history"] = "M3 11 A9 9 0 1 1 5 18 M3 5 V11 H8 M12 7 V12 L15.5 14",
        ["folder"] = "M2 6 Q2 4 4 4 H9 L12 7 H20 Q22 7 22 9 V18 Q22 20 20 20 H4 Q2 20 2 18 Z M3 10 H21",
        ["setup"] = "M9 5 L10 2.5 H14 L15 5 17 6.2 20 6 22 9.5 20 12 20 13 21.5 15 19.5 18.5 17 18 15 19.2 14 21.5 H10 L9 19.2 7 18 4 18.5 2 15 4 12.7 4 11 2 9 4 5.5 7 6 Z M15.4 12 A3.4 3.4 0 1 0 8.6 12 A3.4 3.4 0 0 0 15.4 12",
        ["plus"] = "M12 4 V20 M4 12 H20", ["check"] = "M4 12 L9 17 20 6",
        ["star"] = "M12 2 L15 8.5 22 9.4 17 14.4 18.2 21.4 12 18 5.8 21.4 7 14.4 2 9.4 9 8.5 Z",
        ["play"] = "M6 4 Q6 2 8 3 L21 11 Q22 12 21 13 L8 21 Q6 22 6 20 Z",
        ["pause"] = "M6 4 H9 V20 H6 Z M15 4 H18 V20 H15 Z",
        ["left"] = "M15 5 L8 12 15 19", ["right"] = "M9 5 L16 12 9 19",
        ["back"] = "M4 12 H20 M12 4 L4 12 12 20",
        ["link"] = "M10 6 L12 4 A5.7 5.7 0 1 1 20 12 L17 15 M14 18 L12 20 A5.7 5.7 0 1 1 4 12 L7 9 M8 16 L16 8",
        ["file"] = "M5 3 H15 L20 8 V21 H5 Z M14 3 V9 H20 M10 12 V17 L14 14.5 Z",
        ["sidebar"] = "M4 4 H20 Q22 4 22 6 V18 Q22 20 20 20 H4 Q2 20 2 18 V6 Q2 4 4 4 Z M9 4 V20",
        ["bell"] = "M4 17 C4 16 6 15 6 12 V9 A6 6 0 0 1 18 9 V12 C18 15 20 16 20 17 H4 Z M10 20 Q12 23 14 20 M12 2 V3",
        ["up"] = "M5 15 L12 8 19 15",
        ["grip"] = "M6 8 H18 M6 12 H18 M6 16 H18",
        ["subtitle"] = "M4 4 H20 Q22 4 22 6 V18 Q22 20 20 20 H4 Q2 20 2 18 V6 Q2 4 4 4 Z M5 12 H8 M12 12 H19 M5 16 H13 M17 16 H19",
        ["danmaku"] = "M6 4 H18 Q22 4 22 8 V15 Q22 18 18 18 H11 L6 21 V18 Q2 18 2 15 V8 Q2 4 6 4 Z M7 9 H15 M11 13 H17",
        ["screen"] = "M4 4 H20 Q22 4 22 6 V16 Q22 18 20 18 H4 Q2 18 2 16 V6 Q2 4 4 4 Z M9 21 H15 M10 8 V14 L15 11 Z",
        ["bookmark"] = "M5 21 V5 Q5 3 7 3 H17 Q19 3 19 5 V21 L12 16 Z",
        ["repeat"] = "M20 10 A8 8 0 1 0 19 16 M20 4 V10 H14",
        ["trash"] = "M3 6 H21 M9 6 V3 H15 V6 M6 6 L7 21 H17 L18 6 M10 10 V17 M14 10 V17",
        ["info"] = "M21 12 A9 9 0 1 0 3 12 A9 9 0 0 0 21 12 M12 11 V16 M12 7.5 V8",
        ["min"] = "M4 12 H20", ["max"] = "M5 5 H19 V19 H5 Z",
        ["restore"] = "M4 8 H16 V20 H4 Z M8 8 V4 H20 V16 H16", ["close"] = "M5 5 L19 19 M5 19 L19 5"
    };

    internal static Viewbox IconOf(string name, double size = 20, string color = Pale, bool filled = false)
    {
        var c = new Canvas { Width = 24, Height = 24 };
        c.Children.Add(new System.Windows.Shapes.Path {
            Data = Geometry.Parse(Icons[name]), Stroke = Ink(color), StrokeThickness = 1.8,
            StrokeLineJoin = PenLineJoin.Round, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round,
            Fill = filled || name is "star" or "play" or "pause" ? Ink(color) : null
        });
        return new Viewbox { Width = size, Height = size, Child = c, VerticalAlignment = VerticalAlignment.Center };
    }

    internal static Button ButtonOf(object content, string label, Action? action, string bg = "#00000000")
    {
        var button = new Button { Content = content, Background = Ink(bg), Padding = new(0) };
        AutomationProperties.SetName(button, label);
        if (action != null) button.Click += (_, e) => { if (e.OriginalSource == button) action(); };
        return button;
    }

    internal static Button Tool(string name, string label, Action? act, double side = 34, double size = 19, string color = Pale)
    {
        var b = ButtonOf(IconOf(name, size, color), label, act);
        b.ToolTip = label;
        b.Width = b.Height = side;
        return b;
    }

    internal static Button Pill(string label, string? icon, Action? act, bool primary = false, bool active = false)
    {
        var color = primary ? Opposite : active ? Amber : Pale;
        var row = Row();
        if (icon != null) row.Children.Add(IconOf(icon, 17, color, active && icon == "heart").Gap(r:8));
        row.Children.Add(Text(label, 14, color, true));
        var button = ButtonOf(row, label, act, primary ? Pale : active ? AccentFill : Fill);
        button.ClearValue(Control.PaddingProperty);
        button.SetResourceReference(FrameworkElement.StyleProperty, "Rounded");
        return button;
    }

    internal static Button Tab(string label, bool selected, Action action)
    {
        var b = ButtonOf(Text(label, 13, selected ? OnAccent : Pale, selected), label, action,
            selected ? Amber : Fill);
        b.Padding = new(15, 9, 15, 9);
        return b.Gap(r:4);
    }
}
