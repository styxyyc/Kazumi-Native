using System.Security.Cryptography;
using System.Text;
using System.Windows.Input;
using System.Windows.Interop;
using Windows.Media;
using Windows.Storage.Streams;
using Controls = Windows.Media.SystemMediaTransportControls;
using KeyAction = Windows.Media.SystemMediaTransportControlsButton;
using State = Windows.Media.MediaPlaybackStatus;

namespace Kazumi;

public partial class PlayerWindow
{
    private Controls? systemSession;
    private InMemoryRandomAccessStream? systemCover;
    private (string Title, string Episode, bool Cover)? systemLabel;
    private int systemArtworkVersion;
    private bool systemUnavailable;
    private long systemTime, systemPoint, systemLength, systemChangeUntil;
    private State systemStatus = State.Closed;

    private bool SystemActionsAvailable => !closing && library.SystemMediaControls && !transportLocked &&
        !AwayFromPlayer && !PauseInBackground && !backgroundMuted && !ExternalActive && !dragging && !stopped && ready &&
        player != null && Keyboard.FocusedElement is not System.Windows.Controls.TextBox;

    private bool SystemCanOpen(Episode? target) => target != null &&
        (target.HasSource || !entry.Private && sources.Automatic);

    private void StartSystemMedia()
    {
        if (!library.SystemMediaControls || systemUnavailable || closing || systemSession != null) return;
        try
        {
            var hwnd = new WindowInteropHelper(this).Handle;
            if (hwnd == IntPtr.Zero) return;
            systemSession = SystemMediaTransportControlsInterop.GetForWindow(hwnd);
            systemSession.ButtonPressed += SystemButtonPressed;
            systemSession.PlaybackPositionChangeRequested += SystemSeekRequested;
            systemSession.IsEnabled = false;
        }
        catch (Exception)
        {
            // The transport broker may be absent in some Windows editions or remote sessions.
            systemUnavailable = true;
            StopSystemMedia();
        }
    }

    private void StopSystemMedia()
    {
        var session = systemSession;
        systemSession = null;
        if (session == null) return;
        try { session.ButtonPressed -= SystemButtonPressed; } catch (Exception) { }
        try { session.PlaybackPositionChangeRequested -= SystemSeekRequested; } catch (Exception) { }
        try { session.IsEnabled = false; } catch (Exception) { }
        try { session.PlaybackStatus = State.Closed; } catch (Exception) { }
        try { session.DisplayUpdater.ClearAll(); session.DisplayUpdater.Update(); } catch (Exception) { }
        systemArtworkVersion++;
        systemCover?.Dispose();
        systemCover = null;
        systemLabel = null;
        systemTime = systemPoint = systemLength = 0;
        systemStatus = State.Closed;
    }

    private void RefreshSystemMedia()
    {
        if (!library.SystemMediaControls)
        {
            StopSystemMedia();
            systemUnavailable = false;
            return;
        }
        if (!SystemActionsAvailable)
        {
            if (systemLabel != null) StopSystemMedia();
            return;
        }
        StartSystemMedia();
        if (systemSession is not { } controls || player == null) return;
        try
        {
            var label = ExternalPlayback.SystemLabel(entry, episode.Number, library.ShowSystemMediaInfo);
            if (systemLabel != label)
            {
                systemLabel = label;
                var version = ++systemArtworkVersion;
                var display = controls.DisplayUpdater;
                display.ClearAll();
                display.Type = MediaPlaybackType.Video;
                display.VideoProperties.Title = label.Title;
                display.VideoProperties.Subtitle = label.Episode;
                display.Update();
                systemCover?.Dispose();
                systemCover = null;
                if (label.Cover) LoadSystemCover(controls, version);
                systemTime = 0;
            }
            bool seek = duration > 0 && player.IsSeekable;
            var status = player.IsPlaying ? State.Playing : State.Paused;
            long now = Now;
            if (now - systemTime < 1000 && systemStatus == status && systemLength == duration &&
                Math.Abs(systemPoint - position) < 3000) return;

            controls.IsPlayEnabled = true;
            controls.IsPauseEnabled = player.CanPause;
            controls.IsNextEnabled = SystemCanOpen(Next);
            controls.IsPreviousEnabled = SystemCanOpen(Previous);
            controls.IsFastForwardEnabled = controls.IsRewindEnabled = seek;
            controls.PlaybackRate = boosting ? BoostRate : speed;
            controls.PlaybackStatus = systemStatus = status;
            long end = ExternalPlayback.Bound(duration, duration);
            long point = ExternalPlayback.Bound(position, duration);
            controls.UpdateTimelineProperties(new SystemMediaTransportControlsTimelineProperties
            {
                StartTime = TimeSpan.Zero, EndTime = TimeSpan.FromMilliseconds(end),
                MinSeekTime = TimeSpan.Zero, MaxSeekTime = seek ? TimeSpan.FromMilliseconds(end) : TimeSpan.Zero,
                Position = TimeSpan.FromMilliseconds(end > 0 ? point : 0)
            });
            controls.IsEnabled = true;
            systemTime = now;
            systemPoint = position;
            systemLength = duration;
        }
        catch (Exception)
        {
            systemUnavailable = true;
            StopSystemMedia();
        }
    }

    private void SystemButtonPressed(Controls sender, SystemMediaTransportControlsButtonPressedEventArgs args)
    {
        var action = args.Button;
        Dispatcher.InvokeAsync(() => SystemCommand(sender, action));
    }

    private void SystemCommand(Controls sender, KeyAction action)
    {
        if (sender != systemSession || !SystemActionsAvailable || player == null) return;
        switch (action)
        {
            case KeyAction.Play when !player.IsPlaying && pausedIntent:
            case KeyAction.Pause when player.IsPlaying && !pausedIntent:
                TogglePlay();
                break;
            case KeyAction.Previous:
            case KeyAction.Next:
                var target = action == KeyAction.Previous ? Previous : Next;
                if (Now < systemChangeUntil || !SystemCanOpen(target)) return;
                systemChangeUntil = Now + 650;
                PlayEpisode(target!);
                break;
            case KeyAction.FastForward:
            case KeyAction.Rewind:
                if (!Timeline.IsEnabled || Now < systemChangeUntil) return;
                systemChangeUntil = Now + 250;
                Skip(action == KeyAction.FastForward ? library.SkipSeconds : -library.SkipSeconds);
                break;
        }
        systemTime = 0;
    }

    private void SystemSeekRequested(Controls sender, PlaybackPositionChangeRequestedEventArgs args)
    {
        long milliseconds = args.RequestedPlaybackPosition.Ticks / TimeSpan.TicksPerMillisecond;
        Dispatcher.InvokeAsync(() => SystemSeek(sender, milliseconds));
    }

    private void SystemSeek(Controls sender, long milliseconds)
    {
        if (sender != systemSession || !SystemActionsAvailable || duration <= 0 || player?.IsSeekable != true) return;
        long target = Math.Clamp(milliseconds, 0, duration);
        if (Math.Abs(position - target) < 250) return;
        Seek(target);
        systemTime = 0;
    }

    // Never expose a source URL, a file path or a private thumbnail to the system.
    private async void LoadSystemCover(Controls session, int version)
    {
        var source = entry.Show.Image;
        if (entry.Private || string.IsNullOrWhiteSpace(source)) return;
        InMemoryRandomAccessStream? stream = null;
        try
        {
            string file;
            if (entry.Show.Id == 0) file = Path.Combine(AppContext.BaseDirectory, "Assets", "Dusk.png");
            else
            {
                if (!library.Online || !source.StartsWith("https://", StringComparison.OrdinalIgnoreCase)) return;
                var hash = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(source)));
                file = Path.Combine(DataRoot, "artwork", hash + ".img");
            }
            var info = new FileInfo(file);
            if (!info.Exists || info.Length is <= 0 or > 12 * 1024 * 1024 || info.Attributes.HasFlag(FileAttributes.ReparsePoint)) return;
            var bytes = await File.ReadAllBytesAsync(file);
            stream = new InMemoryRandomAccessStream();
            using (var writer = new DataWriter(stream))
            {
                writer.WriteBytes(bytes);
                await writer.StoreAsync();
                writer.DetachStream();
            }
            if (version != systemArtworkVersion || session != systemSession || !SystemActionsAvailable ||
                entry.Private || !library.ShowSystemMediaInfo) return;
            stream.Seek(0);
            session.DisplayUpdater.Thumbnail = RandomAccessStreamReference.CreateFromStream(stream);
            session.DisplayUpdater.Update();
            systemCover = stream;
            stream = null;
        }
        catch (Exception) { /* The controls are still useful without artwork. */ }
        finally { stream?.Dispose(); }
    }
}
