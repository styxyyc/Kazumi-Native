using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using LibVLCSharp.Shared;

namespace Kazumi;

public partial class PlayerWindow
{
    private async void BeginRenderer(RendererDevice device, Uri? source, string? file = null)
    {
        if (rendererLifetime == null || RendererActive || player?.CanPause != true) return;
        var token = rendererLifetime.Token;
        RendererSession session;
        try
        {
            session = rendererSession = file == null ? new RendererSession(RendererTransport, device, source!)
                : RendererSession.FromLocal(RendererTransport, device, file);
        }
        catch (Exception e) when (RendererClient.Failure(e))
        {
            RendererReady(device, e is InvalidDataException ? e.Message : "无法开始本地共享。请检查文件、网络和防火墙。");
            return;
        }
        SaveProgress();
        EndBoost();
        player.SetPause(true);
        pausedIntent = true;
        void CancelHandoff()
        {
            CloseRenderer();
            Notify(session.Local ? "已关闭本地共享" : "已取消等待，电视可能仍会播放");
        }
        RendererPage("正在将视频交给电视", CancelHandoff);
        rendererBody!.Children.Add(RendererText($"{device.Name}    ·    {device.Address.Description.Authority}", 14, true));
        rendererBody.Children.Add(RendererText(session.Local ? "本机已暂停。取消等待会立即关闭本地共享。" :
            "本机已暂停。此时取消等待或关闭播放器，电视可能继续播放。", 13, true));
        rendererBody.Children.Add(RendererButton("取消等待", CancelHandoff));
        try
        {
            await session.StartAsync(position, duration, token);
            if (token.IsCancellationRequested || session != rendererSession) return;
            if (!session.Active) { ReturnFromRenderer(session, false); return; }
            sleepAtEnd = false;
            sleepDeadline = null;
            countdownCard.Visibility = Visibility.Collapsed;
            RendererRemote();
            PollRenderer(session, token);
        }
        catch (Exception e) when (RendererClient.Failure(e))
        {
            if (token.IsCancellationRequested || session != rendererSession) return;
            session.Dispose();
            rendererSession = null;
            RendererReady(device, RendererClient.Message(e) + " 本机已暂停。");
        }
    }

    private void RendererRemote()
    {
        if (rendererSession is not { Active: true } session) return;
        RendererPage(session.Device.Name, RendererDetach);
        var body = rendererBody!.Children;
        var state = RendererText("", 13, true);
        body.Add(state);
        body.Add(RendererText($"{entry.Show.Title}  ·  第 {episode.Number} 集", 17));
        var slider = new Slider
        {
            Maximum = 1, Style = (Style)Resources["PlayerSlider"], Height = 26,
            HorizontalAlignment = HorizontalAlignment.Stretch
        };
        AutomationProperties.SetName(slider, "电视播放进度");
        var clock = RendererText("", 13, true);
        bool scrubbing = false;
        void Preview(MouseEventArgs e)
        {
            double ratio = (e.GetPosition(slider).X - 10) / Math.Max(1, slider.ActualWidth - 20);
            slider.Value = Math.Clamp(ratio, 0, 1) * slider.Maximum;
            clock.Text = $"{Format((long)slider.Value)}   /   {Format(session.Duration)}";
        }
        slider.PreviewMouseLeftButtonDown += (_, e) =>
        {
            e.Handled = true;
            if (!slider.IsEnabled || !slider.CaptureMouse()) return;
            scrubbing = true;
            Preview(e);
        };
        slider.MouseMove += (_, e) => { if (scrubbing) Preview(e); };
        slider.PreviewMouseLeftButtonUp += (_, e) =>
        {
            if (!scrubbing) return;
            e.Handled = true;
            Preview(e);
            long target = (long)slider.Value;
            scrubbing = false;
            slider.ReleaseMouseCapture();
            RendererSeek(target);
        };
        slider.LostMouseCapture += (_, _) => scrubbing = false;
        body.Add(slider);
        body.Add(clock);
        int step = library.SkipSeconds;
        var back = RendererButton($"后退 {step} 秒", () => RendererSeek(session.Position - step * 1000L));
        var toggle = RendererButton("暂停电视", RendererPlayPause, true);
        var next = RendererButton($"快进 {step} 秒", () => RendererSeek(session.Position + step * 1000L));
        AutomationProperties.SetName(back, $"电视后退 {step} 秒");
        AutomationProperties.SetName(next, $"电视快进 {step} 秒");
        var refresh = RendererButton("重新检查", () => SendRenderer((s, ct) => s.RefreshAsync(ct)));
        body.Add(RendererRow(back, toggle, next, refresh));
        var issue = RendererText("", 13);
        body.Add(issue);
        var resume = RendererButton("停止投屏并在本机续播", () => SendRenderer((s, ct) => s.StopAsync(ct), true));
        var stop = RendererButton("停止投屏", () => SendRenderer((s, ct) => s.StopAsync(ct)));
        var detach = RendererButton(session.Local ? "关闭共享" : "仅断开控制", RendererDetach);
        body.Add(RendererRow(resume, stop, detach));
        rendererUpdate = () =>
        {
            state.Text = session.Unavailable ? "连接中断" : session.State switch
            {
                RendererState.Playing => "正在电视上播放",
                RendererState.Paused => "电视已暂停",
                RendererState.Loading => "电视正在加载",
                RendererState.Stopped => "电视已停止",
                _ => "等待电视回应"
            };
            state.Text += $"    ·    {session.Device.Address.Description.Authority}";
            if (!scrubbing)
            {
                slider.Maximum = Math.Max(1, session.Duration);
                slider.Value = session.Position;
                clock.Text = Format(session.Position) + (session.Duration > 0 ? $"   /   {Format(session.Duration)}" : "");
            }
            toggle.Content = session.Playing ? "暂停电视" : "播放电视";
            AutomationProperties.SetName(toggle, (string)toggle.Content);
            toggle.IsEnabled = stop.IsEnabled = resume.IsEnabled = !rendererBusy && !session.Unavailable;
            slider.IsEnabled = back.IsEnabled = next.IsEnabled = toggle.IsEnabled && session.Duration > 1000;
            detach.IsEnabled = refresh.IsEnabled = !rendererBusy;
            refresh.Visibility = session.Unavailable ? Visibility.Visible : Visibility.Collapsed;
            issue.Text = rendererBusy ? "等待电视回应…" : session.Issue ?? "";
            issue.Visibility = issue.Text.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        };
        rendererUpdate();
    }

    private void RendererDetach()
    {
        if (rendererBusy || rendererSession is not { } session) return;
        RendererPage(session.Local ? "关闭本地共享？" : "仅断开控制？", RendererRemote);
        rendererBody!.Children.Add(RendererText(session.Local ? "电视将无法继续读取视频，已缓冲内容可能继续播放。" :
            "电视可能继续播放。本机将停在最近确认的位置。"));
        rendererBody.Children.Add(RendererRow(RendererButton(session.Local ? "关闭共享" : "断开控制", () => ReturnFromRenderer(session, false)),
            RendererButton("返回遥控器", RendererRemote, true)));
    }

    private async void PollRenderer(RendererSession session, CancellationToken ct)
    {
        try
        {
            while (session == rendererSession && session.Active)
            {
                await Task.Delay(TimeSpan.FromSeconds(session.Unavailable ? 8 : 2), ct);
                if (rendererBusy) continue;
                await session.RefreshAsync(ct);
                if (ct.IsCancellationRequested || session != rendererSession) return;
                // A queued stop owns the return decision, including whether to resume locally.
                if (rendererBusy) continue;
                if (!session.Active) { ReturnFromRenderer(session, false); return; }
                ObserveRenderer(session);
            }
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) { }
    }

    private void RendererPlayPause()
    {
        if (rendererSession?.Unavailable != false) return;
        SendRenderer((s, ct) => s.PlayAsync(!s.Playing, ct));
    }

    private void RendererSeek(long target)
    {
        if (rendererSession is not { Unavailable: false, Duration: > 1000 }) return;
        SendRenderer((s, ct) => s.SeekAsync(target, ct));
    }

    private async void SendRenderer(Func<RendererSession, CancellationToken, Task> send, bool resumeHere = false)
    {
        if (rendererBusy || rendererSession is not { Active: true } session || rendererLifetime == null) return;
        var ct = rendererLifetime.Token;
        rendererBusy = true;
        rendererUpdate?.Invoke();
        try
        {
            await send(session, ct);
            if (ct.IsCancellationRequested || session != rendererSession) return;
            rendererBusy = false;
            if (!session.Active) { ReturnFromRenderer(session, resumeHere && !session.Replaced); return; }
            ObserveRenderer(session);
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) { }
    }

    private void ObserveRenderer(RendererSession session)
    {
        if (!session.Unavailable && session.PositionKnown)
        {
            position = session.Position;
            if (session.Duration > 0) duration = session.Duration;
            if (Now - lastSave >= 5000) SaveProgress(periodic:true);
        }
        rendererUpdate?.Invoke();
    }

    private void ReturnFromRenderer(RendererSession session, bool resumeHere)
    {
        if (rendererSession != session) return;
        long last = session.PositionKnown ? session.Position : position;
        if (session.Duration > 0) duration = session.Duration;
        CloseRenderer();
        if (closing) return;
        lastAdvance = Now;
        stalls = new();
        pausedIntent = !resumeHere;
        if (player != null)
        {
            if (player.IsSeekable) Seek(last);
            else if (last > 0) Notify("当前本机来源不支持跳转");
            if (player.State is VLCState.Playing or VLCState.Paused or VLCState.Buffering) player.SetPause(!resumeHere);
        }
        SaveProgress();
        if (session.Replaced) Notify("电视已切换到其他内容，已断开控制");
        else if (session.Local) Notify("已关闭本地共享");
    }
}
