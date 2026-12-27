using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Effects;
using System.Windows.Threading;

namespace Kazumi;

public partial class PlayerWindow
{
    private readonly Canvas danmakuLayer = new()
    {
        IsHitTestVisible = false, Focusable = false, ClipToBounds = true, Visibility = Visibility.Collapsed
    };
    private readonly DispatcherTimer danmakuFrames = new() { Interval = TimeSpan.FromMilliseconds(32) };
    private readonly Dictionary<DanmakuTimeline.Placement, TextBlock> danmakuViews = [];
    private IReadOnlyList<DanmakuComment> danmaku = [];
    private Episode? danmakuEpisode;
    private CancellationTokenSource? danmakuLoad, danmakuAction;
    private DanmakuTimeline? danmakuTrack;
    private long danmakuAnchor, danmakuPosition, danmakuLast;
    private int danmakuDelay;
    private bool danmakuTemporary;
    private DanmakuLayout danmakuLayout;
    private DanmakuFiles CommentFiles => new(DataRoot);
    private readonly record struct DanmakuLayout(int Width, int Height, int Size, int Rows, int Travel,
        string Filter, bool HideFixed);

    private async void StartDanmaku()
    {
        if (!Overlay.Children.Contains(danmakuLayer))
        {
            Overlay.Children.Insert(1, danmakuLayer);
            danmakuFrames.Tick += DanmakuFrame;
        }
        danmakuAction?.Cancel();
        danmakuLoad?.Cancel();
        bool keepSession = danmakuEpisode == episode && danmaku.Count != 0;
        ResetDanmakuFrame();
        if (keepSession) return;
        danmakuEpisode = episode;
        danmaku = [];
        danmakuDelay = episode.DanmakuOffset;
        danmakuTemporary = false;
        if (entry.Show.Id == 0 || episode.DanmakuCache is not { } key) return;
        using var work = new CancellationTokenSource();
        danmakuLoad = work;
        try
        {
            var data = await CommentFiles.RestoreAsync(key, work.Token);
            if (work.IsCancellationRequested || episode != danmakuEpisode || episode.DanmakuCache != key) return;
            danmaku = data;
            UpdateDanmaku();
        }
        catch (Exception ex) when (DanmakuAccess.Recoverable(ex))
        {
            if (!work.IsCancellationRequested) Notify("本集弹幕副本不可用，请重新导入");
        }
        finally { if (danmakuLoad == work) danmakuLoad = null; }
    }

    private void StopDanmaku()
    {
        danmakuLoad?.Cancel();
        danmakuAction?.Cancel();
        ResetDanmakuFrame();
        danmakuFrames.Tick -= DanmakuFrame;
        Overlay.Children.Remove(danmakuLayer);
        danmakuEpisode = null;
        danmaku = [];
    }

    private void ResetDanmakuFrame()
    {
        danmakuFrames.Stop();
        danmakuLayer.Visibility = Visibility.Collapsed;
        danmakuLayer.Children.Clear();
        danmakuViews.Clear();
        danmakuTrack = null;
        danmakuPosition = danmakuLast = -1;
    }

    private void UpdateDanmaku()
    {
        if (episode != danmakuEpisode) { StartDanmaku(); return; }
        if (!ready || stopped || closing || !library.Danmaku.Visible || danmaku.Count == 0)
        {
            if (danmakuLayer.Visibility == Visibility.Visible) ResetDanmakuFrame();
            return;
        }
        if (danmakuPosition != position)
        {
            if (position < danmakuPosition || Math.Abs(position - danmakuPosition) > 900) danmakuLast = -1;
            danmakuAnchor = Now;
            danmakuPosition = position;
        }
        if (player?.IsPlaying == true && !dragging) danmakuFrames.Start();
        else
        {
            danmakuFrames.Stop();
            danmakuAnchor = Now;
            danmakuLast = position;
        }
        DanmakuFrame(null, EventArgs.Empty);
    }

    private void DanmakuFrame(object? sender, EventArgs e)
    {
        var style = library.Danmaku;
        if (!ready || stopped || closing || !style.Visible || player == null)
        {
            ResetDanmakuFrame();
            return;
        }
        int width = (int)Overlay.ActualWidth, height = (int)Overlay.ActualHeight;
        if (width <= 50 || height <= 50) return;
        int pitch = (int)Math.Ceiling(style.FontSize * 1.55) + 3;
        int top = Math.Min(64, height / 8);
        int bottom = height - Math.Min(112, height / 5);
        int rows = Math.Clamp((bottom - top) / pitch, 1, style.Rows);
        var layout = new DanmakuLayout(width, height, style.FontSize, rows,
            style.TravelSeconds, style.BlockedWords, style.HideFixed);
        if (danmakuTrack == null || danmakuLayout != layout)
        {
            danmakuLayout = layout;
            danmakuLayer.Children.Clear();
            danmakuViews.Clear();
            danmakuTrack = new(danmaku, style, width, rows, note =>
            {
                var text = new FormattedText(note.Text, System.Globalization.CultureInfo.CurrentCulture,
                    FlowDirection.LeftToRight, new Typeface(FontFamily, FontStyles.Normal, FontWeights.SemiBold,
                    FontStretches.Normal), style.FontSize, Brushes.White, VisualTreeHelper.GetDpi(Overlay).PixelsPerDip);
                return Math.Min(width, Math.Ceiling(text.WidthIncludingTrailingWhitespace) + 6);
            });
        }
        // VLC reports time in coarse samples. Interpolate only while playing, and hold during a stalled stream.
        long advance = danmakuFrames.IsEnabled ? (long)(Math.Clamp(Now - danmakuAnchor, 0, 450) * speed) : 0;
        danmakuLast = Math.Max(danmakuLast, danmakuPosition + advance);
        var now = danmakuLast - danmakuDelay;
        var active = danmakuTrack.At(now);
        foreach (var key in danmakuViews.Keys.Where(key => !active.Contains(key)).ToArray())
        {
            danmakuLayer.Children.Remove(danmakuViews[key]);
            danmakuViews.Remove(key);
        }
        danmakuLayer.Visibility = Visibility.Visible;
        danmakuLayer.Opacity = style.OpacityPercent / 100.0;
        foreach (var note in active)
        {
            if (!danmakuViews.TryGetValue(note, out var label))
            {
                var rgb = note.Comment.Color;
                var brush = new SolidColorBrush(Color.FromRgb((byte)(rgb >> 16), (byte)(rgb >> 8), (byte)rgb));
                brush.Freeze();
                var dark = brush.Color.R * .3 + brush.Color.G * .59 + brush.Color.B * .11 < 72;
                label = new TextBlock
                {
                    Text = note.Comment.Text, FontSize = style.FontSize, FontWeight = FontWeights.SemiBold,
                    Foreground = brush, MaxWidth = width, TextTrimming = TextTrimming.CharacterEllipsis,
                    RenderTransform = new TranslateTransform(), IsHitTestVisible = false,
                    Effect = new DropShadowEffect { Color = dark ? Colors.White : Colors.Black,
                        ShadowDepth = 1, BlurRadius = 3, Opacity = .98 }
                };
                double y = note.Comment.Mode == DanmakuMode.Bottom
                    ? bottom - pitch * (rows - note.Lane) : top + pitch * note.Lane;
                Canvas.SetTop(label, y);
                danmakuLayer.Children.Add(label);
                danmakuViews.Add(note, label);
            }
            ((TranslateTransform)label.RenderTransform).X = note.Left(now, width, danmakuTrack.TravelMs);
        }
    }

    private async Task<int> InstallDanmaku(Func<CancellationToken, Task<List<DanmakuComment>>> load, CancellationToken ct)
    {
        var target = episode;
        var rows = await load(ct);
        ct.ThrowIfCancellationRequested();
        if (episode != target) throw new OperationCanceledException();
        string? key = null;
        if (entry.Show.Id != 0 && entry.Items.Contains(target) && library.Danmaku.Remember)
            key = await CommentFiles.SaveAsync(rows, ct);
        if (ct.IsCancellationRequested || episode != target)
        {
            if (key != null) CommentFiles.Remove(key);
            throw new OperationCanceledException();
        }
        danmakuLoad?.Cancel();
        if (key != null)
        {
            string? old = target.DanmakuCache;
            target.DanmakuCache = key;
            target.DanmakuOffset = 0;
            save();
            if (old != null) RemoveCommentCopy(old);
        }
        danmakuTemporary = key == null;
        library.Danmaku.Visible = true;
        danmakuDelay = 0;
        danmaku = rows;
        ResetDanmakuFrame();
        UpdateDanmaku();
        return rows.Count;
    }

    private void RemoveCommentCopy(string key)
    {
        try { CommentFiles.Remove(key); }
        catch (Exception ex) when (DanmakuAccess.Recoverable(ex)) { Notify("未能删除旧弹幕副本"); }
    }
}
