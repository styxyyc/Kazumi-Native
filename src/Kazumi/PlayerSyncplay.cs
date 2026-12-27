using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Security.Authentication;
using System.Text.Json;
using System.Windows.Threading;

namespace Kazumi;

public partial class PlayerWindow
{
    [DllImport("user32.dll")]
    private static extern uint GetDoubleClickTime();

    private SyncplayPeer? syncPeer;
    private SyncplayConnection? syncLink;
    private CancellationTokenSource? syncLife;
    private DispatcherTimer? syncTimer;
    private long syncBegan, syncLastState;
    private bool syncApplying;
    private readonly SyncplayPauseGesture syncGesture = new();
    private float syncPriorSpeed;
    private string? syncError, syncEvent;

    private bool SyncplayActive => syncLink != null;
    private SyncplayState SyncState => new(position, pausedIntent, duration);
    private bool CanJoinSyncplay => !AwayFromPlayer && !closing && ready && !stopped && SyncState.HasTimeline &&
        player is { CanPause: true, IsSeekable: true };
    private long SyncplayClock => Now - syncBegan + 1000;

    private async void JoinSyncplay(SyncplayRoom room)
    {
        if (SyncplayActive || !CanJoinSyncplay || dragging || player == null) return;
        EndBoost();
        syncPriorSpeed = speed;
        if (speed != 1 && player.SetRate(1) != 0)
        {
            syncError = "无法恢复 1 倍速，请换一个可同步的来源。";
            SyncplayMenu();
            return;
        }
        speed = 1;
        SpeedButton.Content = "1×";
        countdownCard.Visibility = System.Windows.Visibility.Collapsed;
        player.SetPause(pausedIntent = true);
        syncGesture.Reset(true);
        syncError = syncEvent = null;
        syncBegan = syncLastState = Now;
        syncPeer = new SyncplayPeer(room);
        var link = syncLink = new SyncplayConnection(room);
        using var life = syncLife = new CancellationTokenSource();
        syncTimer = new DispatcherTimer(DispatcherPriority.Background) { Interval = TimeSpan.FromMilliseconds(80) };
        syncTimer.Tick += SyncplayPulse;
        syncTimer.Start();
        SyncplayMenu();
        try
        {
            await link.RunAsync(message => Dispatcher.InvokeAsync(() =>
            {
                if (syncLink == link) ReceiveSyncplay(message);
            }, DispatcherPriority.Background, life.Token).Task, life.Token);
            if (syncLink == link) EndSyncplay("服务器已停止同步。");
        }
        catch (Exception e) when (e is OperationCanceledException or InvalidDataException or JsonException or
            IOException or SocketException or AuthenticationException or TimeoutException or FormatException or
            InvalidOperationException or ArgumentException or NotSupportedException)
        {
            if (syncLink == link)
                EndSyncplay(e switch
                {
                    AuthenticationException => "加密验证失败，请检查服务器证书和主机名。",
                    TimeoutException or InvalidDataException => e.Message,
                    JsonException => "服务器返回了无效的 Syncplay 消息。",
                    _ => "连接失败，请检查服务器、端口和网络。"
                });
        }
    }

    private void SyncplayPulse(object? sender, EventArgs e)
    {
        if (syncPeer == null || sender != syncTimer) return;
        if (Now - syncLastState >= (syncPeer.Username == null ? 12000 : 15000))
        {
            EndSyncplay("等待房间状态超时，请检查网络后重新加入。");
            return;
        }
        if (!dragging && syncGesture.TryTake(Now, out var paused))
            SendSyncplay(SyncState with { Paused = paused }, false);
    }

    private void ReceiveSyncplay(JsonElement message)
    {
        if (syncPeer == null || syncLink == null) return;
        if (!CanJoinSyncplay || player == null) { EndSyncplay("当前影片无法继续同步。"); return; }
        var update = syncPeer.Handle(message, SyncState, SyncplayClock, dragging || syncGesture.Pending);
        if (update.Joined || update.StateReceived) syncLastState = Now;
        if (update.Joined)
        {
            syncGesture.Reset(pausedIntent);
            Notify("已加入一起看");
            if (ShowingSyncplayMenu) SyncplayMenu();
        }
        if (update.Play != null || update.SeekTo != null)
        {
            syncApplying = true;
            try
            {
                if (update.SeekTo is long target) Seek(target);
                if (update.Play is bool play)
                {
                    syncGesture.Reset(pausedIntent = !play);
                    player.SetPause(pausedIntent);
                    if (pausedIntent) Reveal();
                }
            }
            finally { syncApplying = false; }
            var actor = update.Actor == syncPeer.Username ? "我" : update.Actor ?? "房间";
            var change = update.Play is bool enabled ? (enabled ? "播放" : "暂停") : $"跳转至 {Format(position)}";
            syncEvent = $"{actor} · {change}";
            if (update.Play != null && actor != "我") Notify(syncEvent);
            if (Now - lastSave >= 1000) SaveProgress(periodic:true);
        }
        foreach (var reply in update.Replies) syncLink.Send(reply);
        UpdateSyncplayMenu();
    }

    // A video double-click first toggles playback and then restores it. Keep that transient
    // change local and suppress remote seeks until the gesture has been resolved.
    private void SyncplayChanged(bool seek)
    {
        if (syncApplying || syncPeer?.Username == null || dragging) return;
        if (seek) SendSyncplay(SyncState, true);
        else syncGesture.Changed(pausedIntent, Now, GetDoubleClickTime());
    }

    private void SendSyncplay(SyncplayState state, bool seek)
    {
        if (syncLink == null || syncPeer?.Changed(state, seek, SyncplayClock) is not { } message) return;
        try { syncLink.Send(message); }
        catch (InvalidDataException e) { EndSyncplay(e.Message); return; }
        syncGesture.Reset(state.Paused);
        syncEvent = seek ? $"我 · 跳转至 {Format(state.Position)}" : state.Paused ? "我 · 暂停" : "我 · 播放";
        UpdateSyncplayMenu();
    }

    private void LeaveSyncplay() => EndSyncplay(null);

    private void EndSyncplay(string? reason)
    {
        if (!SyncplayActive) return;
        syncLink = null;
        syncPeer = null;
        syncGesture.Reset(true);
        syncLife?.Cancel();
        syncLife = null;
        if (syncTimer != null)
        {
            syncTimer.Stop();
            syncTimer.Tick -= SyncplayPulse;
            syncTimer = null;
        }
        speed = syncPriorSpeed;
        if (!closing && ready && !stopped) player?.SetRate(speed);
        SpeedButton.Content = $"{speed:0.##}×";
        syncEvent = null;
        syncError = reason;
        if (closing) return;
        if (ShowingSyncplayMenu) SyncplayMenu();
        if (reason != null) Notify("一起看已断开");
    }
}
