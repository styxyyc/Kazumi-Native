using System.Windows;
using System.Windows.Automation;
using System.Windows.Input;

namespace Kazumi;

public partial class PlayerWindow
{
    private int restoreVolume = 65;
    private long nextSessionCheck;
    private int sessionChecks;
    private bool windowsMuted, checkingSession, restoringSession;

    // MMDevice changes the shared Windows session. DirectSound applies gain to
    // each decoder's own buffer so a quiet standby cannot silence the main stream.
    private string[] PlaybackEngineOptions(bool rule) =>
        ["--aout=directsound", "--no-volume-save", .. SubtitleEngineOptions(), .. PlaybackNetwork.VlcOptions(rule)];

    private int PlaybackVolume => PauseInBackground || backgroundMuted ||
        !ready && (pauseAfterSwitch || resumeAt > 0) ? 0 : library.Volume;

    private void UpdateVolume()
    {
        library.Volume = (int)Math.Round(Volume.Value);
        if (player != null) player.Volume = PlaybackVolume;
        RefreshSoundButton();
        Volume.ToolTip = $"音量 {library.Volume}%";
    }

    private void RefreshSoundButton()
    {
        bool silent = windowsMuted || library.Volume == 0;
        SoundWave.Visibility = silent ? Visibility.Hidden : Visibility.Visible;
        SoundOff.Visibility = silent ? Visibility.Visible : Visibility.Hidden;
        string action = windowsMuted ? "恢复 Windows 中 Kazumi 的声音" : silent ? "取消静音" : "静音";
        SoundButton.ToolTip = action + "  M";
        AutomationProperties.SetName(SoundButton, action);
    }

    private async void CheckWindowsMute()
    {
        if (checkingSession || restoringSession || Now < nextSessionCheck || PauseInBackground ||
            (nextSessionCheck != 0 && sessionChecks >= 4 && !BottomBar.IsVisible) || library.Volume == 0 ||
            player == null || activeMedia?.Statistics.PlayedAudioBuffers is not > 0) return;
        if (nextSessionCheck == 0) sessionChecks = 0;
        var current = player;
        checkingSession = true;
        var muted = await Task.Run(WindowsAudioSession.ReadMute);
        checkingSession = false;
        if (closing || restoringSession || player != current || stopped) return;
        // Windows may not have restored the application's Mixer state on the first frame.
        nextSessionCheck = Now + (++sessionChecks < 4 ? 600 : muted == true ? 2000 : 12000);
        if (!muted.HasValue || muted == windowsMuted) return;
        windowsMuted = muted.Value;
        RefreshSoundButton();
        if (!windowsMuted || library.Volume == 0) return;
        Reveal();
        Notify("Windows 已静音 Kazumi，点击扬声器或按 M 恢复");
        toastUntil = Now + 4800;
    }

    private void VolumeChanged(object sender, RoutedPropertyChangedEventArgs<double> e) => UpdateVolume();

    private async void SoundClick(object sender, RoutedEventArgs e)
    {
        if (restoringSession) return;
        if (windowsMuted)
        {
            restoringSession = true;
            bool restored = await Task.Run(WindowsAudioSession.RestoreAfterClick);
            restoringSession = false;
            if (closing) return;
            nextSessionCheck = 0;
            if (!restored)
            {
                Notify("请在 Windows 音量合成器中检查 Kazumi");
                return;
            }
            windowsMuted = false;
            if (library.Volume == 0) Volume.Value = restoreVolume;
            RefreshSoundButton();
            Notify("已恢复 Kazumi 的声音");
            return;
        }
        if (library.Volume == 0) Volume.Value = restoreVolume;
        else { restoreVolume = library.Volume; Volume.Value = 0; }
    }

    private void VolumeWheel(object sender, MouseWheelEventArgs e)
    {
        if (!MenuPanel.IsMouseOver) AdjustVolume(Math.Sign(e.Delta) * 5);
    }

    private void AdjustVolume(int delta)
    {
        Volume.Value = Math.Clamp(library.Volume + delta, 0, 100);
        Notify($"音量 {library.Volume}%");
    }
}
