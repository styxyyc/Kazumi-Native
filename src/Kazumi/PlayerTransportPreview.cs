using System.Runtime.InteropServices;
using System.Threading.Channels;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using LibVLCSharp.Shared;
using VlcPlayer = LibVLCSharp.Shared.MediaPlayer;

namespace Kazumi;

public partial class PlayerWindow
{
    private Border seekCard = null!;
    private Image seekFrame = null!;
    private TextBlock seekText = null!;
    private Channel<long>? seekRequests;
    private CancellationTokenSource? seekCancellation;

    private void InitializeSeekPreview()
    {
        seekFrame = new Image { Stretch = Stretch.Uniform, Visibility = Visibility.Collapsed };
        System.Windows.Automation.AutomationProperties.SetName(seekFrame, "进度预览画面");
        seekText = TransportText("", 13);
        seekText.HorizontalAlignment = HorizontalAlignment.Center;
        seekCard = new Border
        {
            Background = new SolidColorBrush(Color.FromArgb(229, 18, 23, 32)),
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Bottom, IsHitTestVisible = false,
            CornerRadius = new CornerRadius(12), Padding = new Thickness(9, 7, 9, 7),
            Child = new StackPanel { Children = { seekFrame, seekText } }, Visibility = Visibility.Collapsed
        };
        Overlay.Children.Add(seekCard);
    }

    private void PreviewTransportSeek(long target)
    {
        Toast.Visibility = Visibility.Collapsed;
        long delta = target - position;
        seekText.Text = $"{Format(target)}   {(delta >= 0 ? "+" : "−")}{Format(Math.Abs(delta))}";
        bool small = Overlay.ActualHeight < 365;
        seekCard.Margin = new Thickness(0, 0, 0, mini ? 80 : 105);
        seekFrame.Width = small ? 112 : 192;
        seekFrame.Height = small ? 63 : 108;
        seekCard.Visibility = Visibility.Visible;
        countdownCard.Visibility = Visibility.Collapsed;
        if (seekRequests == null && chosen is { Source.Online: false } local &&
            Path.IsPathFullyQualified(local.Playable) && !local.Playable.StartsWith(@"\\") &&
            MediaImport.IsVideo(local.Playable))
        {
            uint width = 0, height = 0;
            player?.Size(0, ref width, ref height);
            double ratio = width == 0 || height == 0 ? 16d / 9 : Math.Clamp((double)width / height, .4, 3.5);
            seekCancellation = new();
            seekRequests = Channel.CreateBounded<long>(new BoundedChannelOptions(1)
            {
                FullMode = BoundedChannelFullMode.DropOldest, SingleWriter = true, SingleReader = true
            });
            ReadPreviews(local.Playable, ratio, seekRequests.Reader, seekCancellation);
        }
        seekRequests?.Writer.TryWrite(Math.Min(target, Math.Max(0, duration - 100)));
    }

    private void EndTransportPreview()
    {
        seekCancellation?.Cancel();
        seekCancellation = null;
        seekRequests?.Writer.TryComplete();
        seekRequests = null;
        seekCard.Visibility = seekFrame.Visibility = Visibility.Collapsed;
        seekFrame.Source = null;
    }

    private async void ReadPreviews(string path, double ratio, ChannelReader<long> requests, CancellationTokenSource cancel)
    {
        try
        {
            var ct = cancel.Token;
            // A click on the rail should seek without starting a second decoder.
            await Task.Delay(120, ct);
            await Task.Run(() => DecodePreviews(path, ratio, requests, image =>
            {
                Dispatcher.InvokeAsync(() =>
                {
                    if (seekCancellation != cancel || (!dragging && !TouchSeeking) || closing) return;
                    seekFrame.Source = image;
                    seekFrame.Visibility = Visibility.Visible;
                });
            }, ct), ct);
        }
        catch (Exception e) when (e is OperationCanceledException or VLCException or InvalidOperationException
            or DllNotFoundException or IOException or ArgumentException or NotSupportedException or COMException)
        {
            // Time and relative distance remain available for unsupported codecs and slow disks.
        }
        finally
        {
            if (seekCancellation == cancel) seekCancellation = null;
            cancel.Dispose();
        }
    }

    // Never seek the active player for previews. The muted decoder writes directly to
    // an aligned RGB surface, so private frames don't need temporary image files.
    private static async Task DecodePreviews(string path, double aspect, ChannelReader<long> requests,
        Action<BitmapSource> show, CancellationToken ct)
    {
        int width = Math.Max(8, (int)Math.Min(256, 144 * aspect) / 8 * 8);
        int height = (int)Math.Round(width / aspect);
        int pitch = width * 4;
        IntPtr buffer = Marshal.AllocHGlobal(pitch * ((height + 31) / 32 * 32) + 31);
        try
        {
            var aligned = buffer + (int)((32 - (buffer.ToInt64() & 31)) & 31);
            int frames = 0;
            using var lib = new LibVLC("--no-audio", "--no-spu", "--no-osd", "--no-video-title-show",
                "--no-sub-autodetect-file", "--avcodec-hw=none");
            using var media = new Media(lib, new Uri(path));
            using var decoder = new VlcPlayer(lib) { EnableHardwareDecoding = false, Mute = true };
            decoder.SetVideoFormat("RV32", (uint)width, (uint)height, (uint)pitch);
            decoder.SetVideoCallbacks((_, planes) =>
            {
                Marshal.WriteIntPtr(planes, aligned);
                return IntPtr.Zero;
            }, (_, _, _) => { }, (_, _) => Interlocked.Increment(ref frames));
            if (!decoder.Play(media)) return;
            try
            {
                for (int i = 0; i < 60 && (!decoder.IsSeekable || Volatile.Read(ref frames) == 0); i++)
                    await Task.Delay(30, ct);
                if (!decoder.IsSeekable || Volatile.Read(ref frames) == 0) return;
                decoder.SetPause(true);
                while (await requests.WaitToReadAsync(ct))
                {
                    if (!requests.TryRead(out long target)) continue;
                    int before = Volatile.Read(ref frames);
                    decoder.Time = target;
                    for (int i = 0; i < 22 && (before == Volatile.Read(ref frames) ||
                         Math.Abs(decoder.Time - target) > 600); i++) await Task.Delay(20, ct);
                    ct.ThrowIfCancellationRequested();
                    if (before != Volatile.Read(ref frames) && Math.Abs(decoder.Time - target) <= 600)
                    {
                        var preview = BitmapSource.Create(width, height, 96, 96, PixelFormats.Bgr32,
                            null, aligned, pitch * height, pitch);
                        preview.Freeze();
                        show(preview);
                    }
                    await Task.Delay(125, ct);
                }
            }
            finally { decoder.Stop(); }
        }
        finally { Marshal.FreeHGlobal(buffer); }
    }
}
