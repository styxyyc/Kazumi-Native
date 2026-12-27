using LibVLCSharp.Shared;
using MediaPlayer = LibVLCSharp.Shared.MediaPlayer;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using System.Diagnostics;

namespace Kazumi;

/// <summary>A bounded RV32 sink. A slow renderer keeps only the most recent pending frame.</summary>
internal sealed class EnhancedFrames : IDisposable
{
    private readonly Lock gate = new();
    private readonly IntPtr allocation, aligned;
    private readonly Dispatcher ui;
    private readonly ScalePlan plan;
    private WriteableBitmap frame;
    private WriteableBitmap? spareFrame;
    internal int Skipped { get; private set; }
    private readonly int[] output;
    private int[] input, latest;
    private bool busy, pending;
    private volatile bool disposed;
    private int failed;
    private int slow, dropped;
    private readonly long warmUpUntil = Environment.TickCount64 + 1200;
    private long lastFrame;
    internal long Presented { get; private set; }
    internal double LastProcessingMs { get; private set; }
    internal Image View { get; }
    internal bool Failed => Volatile.Read(ref failed) != 0;
    internal long LastFrame => Interlocked.Read(ref lastFrame);
    internal ScalePlan Plan => plan;

    public EnhancedFrames(ScalePlan plan, bool crop)
    {
        this.plan = plan;
        ui = Dispatcher.CurrentDispatcher;
        int bytes = plan.Pitch * plan.Lines;
        input = new int[bytes / 4];
        latest = new int[bytes / 4];
        output = new int[plan.OutputWidth * plan.OutputHeight];
        frame = new WriteableBitmap(plan.OutputWidth, plan.OutputHeight, 96, 96, PixelFormats.Bgr32, null);
        View = new Image
        {
            Source = frame, Stretch = crop ? Stretch.UniformToFill : Stretch.Uniform, IsHitTestVisible = false,
            SnapsToDevicePixels = true, Visibility = Visibility.Collapsed
        };
        RenderOptions.SetBitmapScalingMode(View, BitmapScalingMode.Linear);
        allocation = Marshal.AllocHGlobal(bytes + 31);
        aligned = new IntPtr((allocation.ToInt64() + 31) & ~31L);
        lastFrame = Environment.TickCount64;
    }

    public void Attach(MediaPlayer player)
    {
        player.SetVideoFormat("RV32", (uint)plan.Width, (uint)plan.Height, (uint)plan.Pitch);
        player.SetVideoCallbacks(LockFrame, null, Display);
    }

    private IntPtr LockFrame(IntPtr opaque, IntPtr planes)
    {
        Marshal.WriteIntPtr(planes, aligned);
        return aligned;
    }

    // Never call the player or wait for the dispatcher from a decoder callback.
    private void Display(IntPtr opaque, IntPtr picture)
    {
        if (disposed || Failed) return;
        try
        {
            lock (gate)
            {
                if (disposed) return;
                Marshal.Copy(aligned, latest, 0, plan.Pitch / 4 * plan.Height);
                if (pending) dropped++;
                pending = true;
                if (busy) return;
                busy = true;
            }
            ThreadPool.QueueUserWorkItem(_ => ProcessFrame());
        }
        catch (Exception) { Interlocked.Exchange(ref failed, 1); }
    }

    private void ProcessFrame()
    {
        if (disposed) return;
        try
        {
            lock (gate)
            {
                (input, latest) = (latest, input);
                pending = false;
            }
            long start = Stopwatch.GetTimestamp();
            SpatialUpscaler.Render(plan, input, output);
            double elapsed = Stopwatch.GetElapsedTime(start).TotalMilliseconds;
            if (!disposed && !ui.HasShutdownStarted)
                ui.InvokeAsync(() => Present(elapsed), DispatcherPriority.Render);
        }
        catch (Exception) { Interlocked.Exchange(ref failed, 1); }
    }

    // The compositor may still be reading the previous frame. Never let its lock block
    // input, pause or close. Reuse a second surface only after actual contention.
    private bool TryPresent()
    {
        if (!frame.TryLock(TimeSpan.Zero))
        {
            spareFrame ??= new WriteableBitmap(plan.OutputWidth, plan.OutputHeight, 96, 96, PixelFormats.Bgr32, null);
            if (!spareFrame.TryLock(TimeSpan.Zero)) return false;
            (frame, spareFrame) = (spareFrame, frame);
        }
        try
        {
            frame.WritePixels(new Int32Rect(0, 0, plan.OutputWidth, plan.OutputHeight), output, plan.OutputWidth * 4, 0);
        }
        finally { frame.Unlock(); }
        if (View.Source != frame) View.Source = frame;
        return true;
    }

    private async void Present(double elapsed)
    {
        try
        {
            while (!disposed && !Failed)
            {
                bool shown = TryPresent();
                if (shown)
                {
                    View.Visibility = Visibility.Visible;
                    LastProcessingMs = elapsed;
                    Presented++;
                    Interlocked.Exchange(ref lastFrame, Environment.TickCount64);
                }
                else
                {
                    // Retry a paused or final frame. During playback prefer the latest
                    // decoded picture. Keep at most one outstanding presentation.
                    Skipped++;
                    await Task.Delay(25);
                    if (disposed || Failed) return;
                }
                lock (gate)
                {
                    // Switching compositor mode and cold JIT can span several frames.
                    if (Environment.TickCount64 >= warmUpUntil)
                    {
                        if (!shown || elapsed > 1000 / plan.FramesPerSecond || dropped >= 2) slow++;
                        else slow = Math.Max(0, slow - 1);
                        if (slow >= 12) { Interlocked.Exchange(ref failed, 1); return; }
                    }
                    dropped = 0;
                    if (pending) break;
                    if (shown) { busy = false; return; }
                }
            }
            if (!disposed && !Failed) ThreadPool.QueueUserWorkItem(_ => ProcessFrame());
        }
        catch (Exception) { Interlocked.Exchange(ref failed, 1); }
    }

    // Called after MediaPlayer.Stop/Dispose has joined native callbacks. Managed work only uses arrays.
    public void Dispose()
    {
        lock (gate)
        {
            if (disposed) return;
            disposed = true;
            Marshal.FreeHGlobal(allocation);
        }
        View.Source = null;
    }
}

public partial class PlayerWindow
{
    internal EnhancedFrames? Enhanced { get; private set; }
    private (ScalePlan Plan, string File)? nextEnhancement;
    private bool probingScale;
    private HwndSource? enhancedHost;
    private RenderMode previousRenderMode;
    private long lastFrameDemand;
    private int firstEnhancedFrame;

    private ScalePlan? EligibleScale()
    {
        if (!ready || stopped || mini || AwayFromPlayer || SyncplayActive || player?.IsSeekable != true ||
            chosen?.Source.Online != false || chosen.Source.Rule != null || activeMedia == null ||
            Path.GetExtension(chosen.Playable).ToLowerInvariant() is not (".mp4" or ".m4v" or ".mov")) return null;
        var tracks = activeMedia.Tracks.Where(t => t.TrackType == TrackType.Video).ToArray();
        if (tracks.Length != 1 || tracks[0].Codec is not (0x34363268 or 0x31637661)) return null;
        var video = tracks[0].Data.Video;
        if ((int)video.Orientation != 0 || (int)video.Projection != 0 || video.FrameRateDen == 0 ||
            (video.SarNum > 0 && video.SarDen > 0 && video.SarNum != video.SarDen)) return null;
        var plan = new ScalePlan((int)video.Width, (int)video.Height, video.FrameRateNum / (double)video.FrameRateDen);
        return plan.Supported ? plan : null;
    }

    private void AddEnhancementOptions()
    {
        if (Enhanced is { Plan: var active })
        {
            Heading("2× 画面增强已开启");
            Option($"恢复原画 · {active.Width} × {active.Height}", false, () => RestoreOriginal("已恢复原画"));
            return;
        }
        var plan = EligibleScale();
        string caption = plan == null ? "2× 画面增强 · 查看条件" : $"2× 画面增强 · {plan.OutputWidth} × {plan.OutputHeight}";
        Option(caption, false, () =>
        {
            if (plan == null)
            {
                Notify("仅支持本机 SDR H.264 影片，最高 720p、30 帧。请退出迷你或共享播放。");
                return;
            }
            EnableEnhancement();
        });
    }

    private async void EnableEnhancement()
    {
        if (probingScale || chosen == null || EligibleScale() is not { } plan) return;
        var original = chosen;
        probingScale = true;
        try
        {
            bool supported = await Task.Run(() => plan.AllowsFile(original.Playable));
            if (closing || !ReferenceEquals(chosen, original) || plan != EligibleScale()) return;
            if (!supported) { Notify("此文件的色彩、保护或容器信息不支持增强，已保留原画"); return; }
            PlayEpisode(episode, original.Source, plan);
        }
        finally { probingScale = false; }
    }

    private void ConnectVideo(MediaPlayer native, Media media, StreamChoice choice)
    {
        var request = nextEnhancement;
        nextEnhancement = null;
        if (request is { } pending && pending.File == choice.Playable && !choice.Source.Online && choice.Source.Rule == null)
        {
            try
            {
                Enhanced = new EnhancedFrames(pending.Plan, library.FillVideo);
                Overlay.Children.Insert(0, Enhanced.View);
                // This transparent overlay receives CPU-rendered frames. Keep its bitmap
                // transfers local to the CPU without changing any other window or decoder.
                if (PresentationSource.FromVisual(Overlay) is HwndSource { CompositionTarget: { } target } surface)
                {
                    previousRenderMode = target.RenderMode;
                    target.RenderMode = RenderMode.SoftwareOnly;
                    enhancedHost = surface;
                }
                firstEnhancedFrame = 0;
                lastFrameDemand = Now;
                media.AddOption(":avcodec-hw=none");
                Enhanced.Attach(native);
                return;
            }
            catch (Exception ex) when (ex is VLCException or ArgumentException or NotSupportedException or OutOfMemoryException or InvalidOperationException or COMException)
            {
                if (Enhanced != null) { ReleaseEnhancedVideo(); }
                Notify("暂时无法启动增强，使用原画");
            }
        }
        Video.MediaPlayer = native;
    }

    private bool CheckEnhancedVideo()
    {
        if (Enhanced is not { } scale) return false;
        if (scale.Presented > 0 && firstEnhancedFrame == 0)
        {
            firstEnhancedFrame = 1;
            Notify($"已开启 2× 画面增强 · {scale.Plan.OutputWidth} × {scale.Plan.OutputHeight}");
        }
        if (player?.State != VLCState.Playing) lastFrameDemand = Now;
        if (!scale.Failed && (scale.Presented != 0 || Now - scale.LastFrame < 4200) &&
            Now - Math.Max(lastFrameDemand, scale.LastFrame) < 3000) return false;
        return RestoreOriginal("画面增强未能及时输出，已恢复原画");
    }

    private bool RestoreOriginal(string notice)
    {
        if (Enhanced == null || chosen == null || closing) return false;
        retryPlayback = true;
        PlayEpisode(episode, chosen.Source);
        Notify(notice);
        return true;
    }

    private void ReleaseEnhancedVideo()
    {
        if (Enhanced == null) return;
        Overlay.Children.Remove(Enhanced.View);
        Enhanced.Dispose();
        Enhanced = null;
        var host = enhancedHost;
        enhancedHost = null;
        if (host is { IsDisposed: false, CompositionTarget: { } target })
            target.RenderMode = previousRenderMode;
    }
}
