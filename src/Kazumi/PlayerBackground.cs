using System.Windows;
using LibVLCSharp.Shared;

namespace Kazumi;

public partial class PlayerWindow
{
    // Only the local playback window owns this policy. Do not pause an external player or a TV.
    private bool PauseInBackground => WindowState == WindowState.Minimized && !library.BackgroundAudio && !AwayFromPlayer;
    private bool ForegroundSelection => !closing && !mini && WindowState != WindowState.Minimized &&
        !AwayFromPlayer && !SyncplayActive && sources.Automatic;
    private bool ForegroundTrials => ForegroundSelection && library.ProbeSources;
    private bool backgroundMuted;
    private long pauseRequested;

    internal void StopTrials()
    {
        if (openMenu == SourceButton) HideMenu();
        sources.StopComparison();
        CancelRecovery();
        stalls = new();
        lastAdvance = Now;
        if (bufferingStatus) Buffering(0);
    }

    internal void RefreshBackgroundPlayback()
    {
        if (closing || player == null || stopped || AwayFromPlayer) return;
        if (!PauseInBackground && !backgroundMuted) return;
        if (!PauseInBackground && player.State == VLCState.Paused)
        {
            player.Volume = library.Volume;
            backgroundMuted = false;
            return;
        }
        if (!backgroundMuted)
        {
            player.Volume = 0;
            backgroundMuted = true;
            pauseRequested = 0;
            EndBoost();
        }
        if (!ready) return;
        if (player.State == VLCState.Paused || Now - pauseRequested < 800 && pauseRequested != 0) return;
        if (player.State is not (VLCState.Playing or VLCState.Buffering)) return;
        SaveProgress(capture: true);
        pausedIntent = true;
        if (player.CanPause)
        {
            pauseRequested = Now;
            player.SetPause(true);
            return;
        }
        // A live stream may not support pause. A deliberate restart is required in this case.
        stopped = true;
        ReleasePlayer();
        ShowRestart("已停止后台播放。此来源不支持暂停。", "重新播放");
    }
}
