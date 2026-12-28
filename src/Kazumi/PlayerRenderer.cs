using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;

namespace Kazumi;

public partial class PlayerWindow
{
    internal RendererClient RendererTransport { get; init; } = new();
    private Border? rendererLayer;
    private ScrollViewer? rendererScroll;
    private StackPanel? rendererBody;
    private CancellationTokenSource? rendererLifetime;
    private RendererSession? rendererSession;
    private Action? rendererBack, rendererUpdate;
    private bool rendererBusy;

    private bool RendererVisible => rendererLayer != null;
    private bool RendererActive => rendererSession != null;

    private static TextBlock RendererText(string value, double size = 14, bool muted = false) => new()
    {
        Text = value, TextWrapping = TextWrapping.Wrap, FontSize = size,
        Foreground = muted ? new SolidColorBrush(Color.FromRgb(193, 204, 216)) : Brushes.White,
        FontWeight = size >= 17 ? FontWeights.SemiBold : FontWeights.Normal,
        Margin = new Thickness(0, 0, 0, 10)
    };

    private Button RendererButton(string title, Action action, bool primary = false)
    {
        var button = TransportButton(title, action);
        button.Margin = new Thickness(0, 0, 8, 6);
        button.Height = 36;
        button.Padding = new Thickness(13, 0, 13, 0);
        if (primary) button.Background = Design.Ink(Design.AccentHex(library.Accent, false));
        return button;
    }

    private static WrapPanel RendererRow(params UIElement[] items)
    {
        var panel = new WrapPanel();
        foreach (var item in items) panel.Children.Add(item);
        return panel;
    }

    private void ShowRenderer()
    {
        if (closing || AwayFromPlayer || SyncplayActive || transportLocked || dragging) return;
        if (mini) ToggleMini();
        HideMenu();
        EndBoost();
        Reveal();
        rendererLifetime = new();
        rendererBody = new StackPanel();
        rendererScroll = new ScrollViewer
        {
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            Content = new Border
            {
                Padding = new Thickness(24, 20, 24, 16), Child = rendererBody, MaxWidth = 560, VerticalAlignment = VerticalAlignment.Center,
                Background = new SolidColorBrush(Color.FromRgb(28, 34, 45)), CornerRadius = new CornerRadius(12)
            },
            VerticalContentAlignment = VerticalAlignment.Center
        };
        rendererLayer = new Border
        {
            Padding = new Thickness(18), Cursor = Cursors.Arrow, Focusable = true, Child = rendererScroll,
            Background = new LinearGradientBrush(Color.FromArgb(242, 24, 33, 44), Color.FromArgb(250, 8, 12, 19), 55)
        };
        Panel.SetZIndex(rendererLayer, 10000);
        KeyboardNavigation.SetTabNavigation(rendererLayer, KeyboardNavigationMode.Cycle);
        KeyboardNavigation.SetControlTabNavigation(rendererLayer, KeyboardNavigationMode.Cycle);
        rendererLayer.MouseRightButtonUp += (_, e) => e.Handled = true;
        rendererLayer.MouseWheel += (_, e) => e.Handled = true;
        Overlay.Children.Add(rendererLayer);
        RendererSetup(library.RendererAddress ?? "");
    }

    private void RendererPage(string title, Action? back)
    {
        rendererBack = back;
        rendererUpdate = null;
        rendererBody!.Children.Clear();
        rendererBody.Children.Add(RendererText(title, 21));
        rendererScroll!.ScrollToTop();
        rendererLayer!.Focus();
    }

    private void RendererSetup(string text, string? issue = null)
    {
        RendererPage("DLNA 投屏", CloseRenderer);
        var body = rendererBody!.Children;
        body.Add(RendererText("与电视连接同一网络，输入投屏服务提供的设备描述网址。仅在点击检查后联系这台设备。", 13, true));
        var address = new TextBox
        {
            Text = text, Style = new Style(typeof(TextBox)), Padding = new Thickness(10, 0, 10, 0), Height = 38, MaxLength = 2048,
            FontSize = 14, VerticalContentAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 0, 7),
            Foreground = Brushes.White, CaretBrush = Brushes.White, Background = new SolidColorBrush(Color.FromRgb(44, 54, 68)),
            BorderBrush = MenuSelection
        };
        AutomationProperties.SetName(address, "设备描述网址");
        body.Add(address);
        body.Add(RendererText("例如 http://192.168.1.20:1400/device.xml", 12, true));
        if (issue != null) body.Add(RendererText(issue));
        var tools = RendererRow(RendererButton("检查设备", () => InspectRenderer(address.Text), true),
            RendererButton("关闭", CloseRenderer));
        if (!string.IsNullOrEmpty(library.RendererAddress))
            tools.Children.Add(RendererButton("忘记已存地址", () =>
            {
                string retained = address.Text == library.RendererAddress ? "" : address.Text;
                library.RendererAddress = null;
                save();
                RendererSetup(retained);
            }));
        body.Add(tools);
        address.KeyDown += (_, e) =>
        {
            if (e.Key != Key.Enter || e.IsRepeat) return;
            e.Handled = true;
            InspectRenderer(address.Text);
        };
        address.Focus();
        address.SelectAll();
    }

    private async void InspectRenderer(string text)
    {
        if (rendererLifetime == null) return;
        var ct = rendererLifetime.Token;
        try
        {
            var address = RendererAddress.Parse(text);
            RendererPage("正在检查设备", CloseRenderer);
            rendererBody!.Children.Add(RendererText(address.Description.Authority));
            rendererBody.Children.Add(RendererButton("取消", CloseRenderer));
            var device = await RendererTransport.IdentifyAsync(address, ct);
            if (!ct.IsCancellationRequested) RendererReady(device);
        }
        catch (Exception e) when (RendererClient.Failure(e))
        {
            if (!ct.IsCancellationRequested) RendererSetup(text, RendererClient.Message(e));
        }
    }

    private Uri? RendererSource() => ready && !stopped && !closing && chosen is { Media.Playlist: null } && player?.CanPause == true &&
        entry.Show.Id != 0 && entry.Find(episode.Number) == episode && episode.Sources.Contains(chosen.Source)
        ? RendererClient.DirectMedia(library, chosen.Source, chosen.Playable) : null;

    private string? RendererFile() => ready && !stopped && !closing && player?.CanPause == true &&
        entry.Show.Id != 0 && entry.Find(episode.Number) == episode && chosen is { Source: { Online: false, Rule: null } } &&
        episode.Sources.Contains(chosen.Source) &&
        string.Equals(chosen.Playable, chosen.Source.Address, StringComparison.OrdinalIgnoreCase) &&
        LocalVideoShare.Supported(chosen.Playable) ? chosen.Playable : null;

    private void RendererReady(RendererDevice device, string? issue = null)
    {
        var address = device.Address.Description;
        void Back() => RendererSetup(address.AbsoluteUri);
        RendererPage(device.Name, Back);
        var body = rendererBody!.Children;
        body.Add(RendererText($"DLNA   ·   {address.Authority}", 13, true));
        if (issue != null) body.Add(RendererText(issue));
        var source = RendererSource();
        var file = RendererFile();
        body.Add(RendererText(file != null ? $"第 {episode.Number} 集    ·    本机 MP4" : source != null
            ? $"第 {episode.Number} 集    ·    {source.IdnHost}"
            : "请播放可暂停的本机 MP4，或公网 HTTPS MP4 和 M3U8 直链。"));
        body.Add(RendererText(file != null
            ? "只分享正在播放的视频，电脑和电视应在同一可信局域网。关闭播放器后停止提供文件。"
            : "电视将直接读取视频。需要登录或专用请求头的来源可能无法播放。", 13, true));
        body.Add(RendererText("外挂字幕、弹幕与倍速不会随视频传送。", 13, true));
        var start = RendererButton("开始投屏", () =>
        {
            if (file != null) ConfirmLocalRenderer(device, file);
            else if (source != null) ConfirmRenderer(device, source);
        }, true);
        start.IsEnabled = file != null || source != null;
        bool saved = library.RendererAddress == address.AbsoluteUri;
        body.Add(RendererRow(start, RendererButton(saved ? "忘记已存地址" : "在本机记住设备地址", () =>
        {
            library.RendererAddress = saved ? null : address.AbsoluteUri;
            save();
            RendererReady(device);
        }), RendererButton("更换设备", Back), RendererButton("关闭", CloseRenderer)));
    }

    private void ConfirmLocalRenderer(RendererDevice device, string file)
    {
        var selected = chosen;
        void Back() => RendererReady(device);
        RendererPage("临时共享当前视频？", Back);
        var body = rendererBody!.Children;
        body.Add(RendererText($"{device.Name}    ·    {device.Address.Description.Authority}", 14, true));
        body.Add(RendererText($"将用「{Path.GetFileName(file)}」替换电视上正在播放的内容。"));
        body.Add(RendererText("通过未加密的局域网 HTTP 传送，仅允许该设备的 IP 读取这一份 MP4。电视可以保存视频。请只在可信网络使用。"));
        body.Add(RendererText("共享最多 6 小时。断开、停止投屏或关闭播放器会立即关闭共享。不会自动修改防火墙。", 13, true));
        if (sleepDeadline.HasValue || sleepAtEnd) body.Add(RendererText("投屏成功后会取消本机定时暂停。", 13, true));
        body.Add(RendererRow(RendererButton("有权分享，开始投屏", () =>
        {
            if (!ReferenceEquals(selected, chosen) || RendererFile() != file)
            {
                RendererReady(device, "播放来源已变化，请重新确认。");
                return;
            }
            BeginRenderer(device, null, file);
        }, true), RendererButton("取消", Back)));
    }

    private void ConfirmRenderer(RendererDevice device, Uri source)
    {
        var selected = chosen;
        void Back() => RendererReady(device);
        RendererPage($"在「{device.Name}」播放？", Back);
        var body = rendererBody!.Children;
        var address = device.Address.Description;
        body.Add(RendererText($"将向 {address.Authority} 发送 {source.IdnHost} 的完整视频网址，可能包含临时凭据，并替换电视当前播放的内容。"));
        if (address.Scheme == "http") body.Add(RendererText("局域网控制连接未加密，请确认设备及网络可信。"));
        if (sleepDeadline.HasValue || sleepAtEnd) body.Add(RendererText("投屏成功后会取消本机定时暂停。", 13, true));
        body.Add(RendererRow(RendererButton("有权播放，确认投屏", () =>
        {
            if (selected != chosen || RendererSource()?.AbsoluteUri != source.AbsoluteUri)
            {
                RendererReady(device, "播放来源已变化，请重新确认。");
                return;
            }
            BeginRenderer(device, source);
        }, true), RendererButton("取消", Back)));
    }

    private void RendererKey(KeyEventArgs e)
    {
        if (e.Key == Key.Escape)
        {
            e.Handled = true;
            if (!e.IsRepeat) rendererBack?.Invoke();
            return;
        }
        if (rendererLayer?.IsKeyboardFocusWithin != true)
        {
            e.Handled = true;
            rendererLayer?.Focus();
            return;
        }
        if (rendererSession is not { Active: true } session || rendererUpdate == null ||
            Keyboard.FocusedElement is TextBox or Button) return;
        if (e.Key == Key.Space)
        {
            if (!e.IsRepeat) RendererPlayPause();
            e.Handled = true;
        }
        else if (e.Key is Key.Left or Key.Right)
        {
            RendererSeek(session.Position + (e.Key == Key.Left ? -1 : 1) * library.SkipSeconds * 1000L);
            e.Handled = true;
        }
    }

    // Closing a player relinquishes control. It never stops a shared TV without explicit intent.
    private void CloseRenderer()
    {
        if (!RendererVisible) return;
        rendererLifetime?.Cancel();
        rendererLifetime?.Dispose();
        rendererLifetime = null;
        rendererSession?.Dispose();
        rendererSession = null;
        rendererBusy = false;
        rendererUpdate = rendererBack = null;
        Overlay.Children.Remove(rendererLayer!);
        rendererLayer = null;
        rendererBody = null;
        rendererScroll = null;
        if (!closing) { Overlay.Focus(); Reveal(); }
    }
}
