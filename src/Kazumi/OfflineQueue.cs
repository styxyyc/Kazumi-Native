using System.Windows;
using System.Windows.Controls;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    internal Func<OfflineFiles, OfflineTransfer> OfflineFactory { get; init; } = files => new OfflineTransfer(files);
    private OfflineFiles VideoFiles => new(dataRoot);
    private OfflineJob? runningDownload;
    private CancellationTokenSource? offlineWork;
    private bool closingDownloads, discardingDownload, verifyingDownload;
    private OfflineProgress? downloadProgress;
    private Action? redrawDownloads;
    private Action? renderProgress;

    private void RestoreOfflineQueue()
    {
        OfflineJob.Recover(library);
        PumpDownloads();
    }

    private void StopOfflineQueue()
    {
        closingDownloads = true;
        offlineWork?.Cancel();
        // In-flight jobs are persisted as queued. A restart revalidates their original source and partial files.
    }

    private bool OfflineBusy(Entry owner, int number) => activePlayer?.IsPlayingEntry(owner, number) == true;

    private static bool OfflineFailure(Exception e) => e is InvalidDataException or IOException or HttpRequestException or
        UnauthorizedAccessException or TimeoutException or ArgumentException or InvalidOperationException or NotSupportedException;

    private static string OfflineMessage(Exception e) => e switch
    {
        InvalidDataException => e.Message,
        HttpRequestException or TimeoutException => "连接失败或超时，请重试或更换来源。",
        _ => "无法读写离线文件，请检查磁盘空间和权限。"
    };

    private void SaveDownloads(Library state)
    {
        storage.Save(state);
        writeFailed = false;
    }

    private async void PumpDownloads()
    {
        if (offlineWork != null || closingDownloads) return;
        while (!closingDownloads && library.Downloads.FirstOrDefault(j => j.State == OfflineState.Queued) is { } job)
        {
            runningDownload = job;
            using var work = new CancellationTokenSource();
            offlineWork = work;
            var ct = work.Token;
            systemWaiting = verifyingDownload = discardingDownload = false;
            downloadProgress = null;
            redrawDownloads?.Invoke();
            try
            {
                await Task.Yield();
                ct.ThrowIfCancellationRequested();
                var source = job.Resolve(library) ?? throw new InvalidDataException("已保存的直链不可用，请重新选择来源。");
                var files = VideoFiles;
                files.CheckDownloadTarget(library, job);
                var transfer = OfflineFactory(files);
                int height = library.MaxStreamHeight;
                var progress = new Progress<OfflineProgress>(p =>
                {
                    if (offlineWork != work || ct.IsCancellationRequested || verifyingDownload) return;
                    downloadProgress = p;
                    renderProgress?.Invoke();
                });
                string path = job.UseWindows
                    ? await FetchWithWindows(job, source, files, progress, ct)
                    : await Task.Run(() => transfer.FetchAsync(job, source, height, progress, ct), ct);
                ct.ThrowIfCancellationRequested();
                verifyingDownload = true;
                renderProgress?.Invoke();
                var result = await Task.Run(() => StreamProbe.Measure(path, ct), ct);
                ct.ThrowIfCancellationRequested();
                if (result == null) throw new InvalidDataException("离线文件未能解码出画面，请更换来源。");
                files.CheckDownloadTarget(library, job);
                job.AttachIfCurrent(library, path, SaveDownloads, job.Owner(library) is { } owner && !OfflineBusy(owner, job.Number));
                if (details == job.Owner(library) || details == null && place is Place.Local or Place.Library) Refresh();
            }
            catch (OperationCanceledException) when (ct.IsCancellationRequested) { }
            catch (Exception e) when (OfflineFailure(e) || e is OperationCanceledException)
            {
                if (!closingDownloads && !ct.IsCancellationRequested && job.State == OfflineState.Queued)
                {
                    job.State = OfflineState.Failed;
                    job.Error = OfflineMessage(e);
                    Save();
                }
            }
            finally
            {
                if (job.Transfer != null && job.State is (OfflineState.Paused or OfflineState.Failed) && !discardingDownload)
                    await SuspendSystemTransfer(job);
                runningDownload = null;
                if (discardingDownload) await DropDownload(job);
                offlineWork = null;
                if (!closingDownloads) redrawDownloads?.Invoke();
            }
        }
    }

    private void SetDownloadState(OfflineJob job, OfflineState state)
    {
        if (updatingTransfers.Contains(job.Id) || !library.Downloads.Contains(job)) return;
        var previous = (job.State, job.Error);
        job.State = state;
        job.Error = null;
        try { SaveDownloads(library); }
        catch (Exception e) when (OfflineFailure(e))
        {
            (job.State, job.Error) = previous;
            Notify(OfflineMessage(e));
            return;
        }
        if (runningDownload == job && state == OfflineState.Paused) offlineWork?.Cancel();
        redrawDownloads?.Invoke();
        PumpDownloads();
    }

    private async Task<bool> DropDownload(OfflineJob job)
    {
        if (job == runningDownload)
        {
            discardingDownload = true;
            SetDownloadState(job, OfflineState.Paused);
            if (job.State != OfflineState.Paused) discardingDownload = false;
            return false;
        }
        if (!library.Downloads.Contains(job) || !updatingTransfers.Add(job.Id)) return false;
        try
        {
            if (job.Transfer != null)
            {
                redrawDownloads?.Invoke();
                await ControlSystemTransfer(job, WindowsTransfer.Operation.Cancel);
            }
            VideoFiles.Remove(library, job, SaveDownloads, OfflineBusy);
            return true;
        }
        catch (Exception e) when (OfflineFailure(e))
        {
            Notify(OfflineMessage(e));
            return false;
        }
        finally { updatingTransfers.Remove(job.Id); redrawDownloads?.Invoke(); }
    }

    private static string BytesLabel(long count) => count >= 1024L * 1024 * 1024 ? $"{count / 1073741824d:0.##} GiB" :
        count >= 1024 * 1024 ? $"{count / 1048576d:0.#} MiB" : $"{count / 1024d:0.#} KiB";

    private static Button DownloadButton(string label, Action action, bool active = false)
    {
        var button = ButtonOf(Text(label, 13, active ? OnAccent : Pale, active), label, action, active ? Amber : Fill);
        button.Padding = new(11, 7, 11, 7);
        return button.Gap(r: 7, b: 6);
    }

    private static WrapPanel DownloadBar(params UIElement[] elements)
    {
        var row = new WrapPanel();
        foreach (var item in elements) row.Children.Add(item);
        return row;
    }

    private void ShowDownloads()
    {
        var ct = ShowSheet("下载队列");
        Dialog.Children.Add(DownloadBar(DownloadButton("视频空间管理", ManageVideoStorage),
            DownloadButton("完成", Dismiss)));
        var body = new StackPanel().Gap(t: 6);
        Dialog.Children.Add(body);
        int page = 0;
        redrawDownloads = Draw;
        ct.Register(() => { redrawDownloads = null; renderProgress = null; });
        Draw();

        void Draw()
        {
            if (ct.IsCancellationRequested) return;
            body.Children.Clear();
            renderProgress = null;
            var pending = library.Downloads.Where(j => j.State != OfflineState.Ready).ToList();
            int ready = library.Downloads.Count - pending.Count;
            body.Children.Add(Para($"{pending.Count} 个未完成    ·    {ready} 个已保存", 14, Pale).Gap(b: 6));
            if (library.Downloads.Count == 0)
            {
                body.Children.Add(Para("在作品详情选择「选集下载」，即可保存有权下载的 MP4 或点播 HLS 直链。"));
                return;
            }
            body.Children.Add(Para("一次下载一集。已提交给 Windows 的任务可在退出后继续，重新打开时验证入库。其余未暂停任务下次启动时恢复。", 13).Gap(b: 8));
            const int perPage = 24;
            int total = (library.Downloads.Count + perPage - 1) / perPage;
            page = Math.Min(page, total - 1);
            if (total > 1) body.Children.Add(DownloadPages(page, total, n => { page = n; Draw(); SheetScroll.ScrollToTop(); }));
            var sorted = library.Downloads.OrderBy(j => j == runningDownload ? 0 : j.State == OfflineState.Ready ? 2 : 1);
            foreach (var job in sorted.Skip(page * perPage).Take(perPage))
            {
                var owner = job.Owner(library);
                string title = $"{owner?.Show.Title ?? "已移除的作品"}  ·  第 {job.Number} 集";
                body.Children.Add(Line().Gap(t: 4, b: 10));
                body.Children.Add(Text(title, 14, Pale, true).Gap(b: 5));
                var buttons = DownloadBar();
                buttons.IsEnabled = !updatingTransfers.Contains(job.Id);
                if (job == runningDownload)
                {
                    var status = Text("", 13, Muted);
                    var bar = new ProgressBar { Height = 4, Maximum = 1, Foreground = Ink(Amber), Background = Ink(Fill), BorderThickness = new(0) };
                    body.Children.Add(status.Gap(b: 7));
                    body.Children.Add(bar.Gap(b: 9));
                    renderProgress = () =>
                    {
                        var p = downloadProgress;
                        status.Text = job.State == OfflineState.Paused ? "正在停止…" : verifyingDownload ? "正在验证离线播放…" :
                            p == null ? "正在连接…" : p.PartCount > 0 ? $"{p.Parts} / {p.PartCount} 段    ·    {BytesLabel(p.Bytes)}" :
                            p.Total is { } limit ? $"{BytesLabel(p.Bytes)} / {BytesLabel(limit)}" : BytesLabel(p.Bytes);
                        if (job.UseWindows && !verifyingDownload && job.State == OfflineState.Queued)
                            status.Text = job.Transfer == null ? "正在检查系统下载条件…" :
                                (systemWaiting ? "Windows 等待网络    ·    " : "Windows 后台传输    ·    ") + status.Text;
                        bar.IsIndeterminate = p == null || p.Total == null && p.PartCount == 0;
                        bar.Value = p is { Total: > 0 } ? (double)p.Bytes / p.Total.Value :
                            p is { PartCount: > 0 } ? (double)p.Parts / p.PartCount : 0;
                    };
                    renderProgress();
                }
                else
                {
                    var note = job.State switch
                    {
                        OfflineState.Ready => "已保存到本机",
                        OfflineState.Paused => "已暂停",
                        OfflineState.Failed => job.Error ?? "下载未完成",
                        _ => "等待下载"
                    };
                    if (job.UseWindows && job.State != OfflineState.Ready) note = "Windows 后台传输    ·    " + note;
                    body.Children.Add(Para(note, 13, job.State == OfflineState.Failed ? Amber : Muted).Gap(b: 7));
                }
                if (job.State == OfflineState.Ready)
                {
                    if (owner?.Find(job.Number) is { } episode && episode.Sources.Any(s => !s.Online && s.Label == OfflineFiles.Label))
                        buttons.Children.Add(DownloadButton("离线播放", () => PlayCopy(owner, episode, job), true));
                    buttons.Children.Add(DownloadButton("移除副本", () =>
                        Confirm("移除离线副本", $"移除「{title}」的离线文件和下载记录？其他来源和观看进度会保留。", async () =>
                        {
                            if (await DropDownload(job) && (owner == details || place is Place.Local or Place.Library)) Refresh();
                            ShowDownloads();
                        })));
                }
                else if (job != runningDownload || job.State != OfflineState.Paused)
                {
                    bool queued = job.State == OfflineState.Queued;
                    buttons.Children.Add(DownloadButton(queued ? "暂停" : job.State == OfflineState.Paused ? "继续" : "重试",
                        () => SetDownloadState(job, queued ? OfflineState.Paused : OfflineState.Queued), !queued));
                    if (job.State == OfflineState.Failed && owner != null)
                        buttons.Children.Add(DownloadButton("重选来源", () => ReplaceDownload(owner, job)));
                    buttons.Children.Add(DownloadButton("取消下载", () =>
                        Confirm("取消下载", $"移除「{title}」的下载任务及未完成文件？", async () =>
                        {
                            if (job.State != OfflineState.Ready) await DropDownload(job);
                            else Notify("该集已完成下载，请在空间管理中移除。");
                            ShowDownloads();
                        })));
                }
                body.Children.Add(buttons);
            }
        }
    }

    private void PlayCopy(Entry entry, Episode episode, OfflineJob job)
    {
        try
        {
            var copy = VideoFiles.Inventory(library, job);
            var source = episode.Sources.FirstOrDefault(s => s.Address == copy?.Path && s.Label == OfflineFiles.Label);
            if (source == null) { Notify("文件或来源已移除。"); return; }
            episode.Add(source, true);
            entry.Describe();
            Save();
            Play(entry, episode);
        }
        catch (Exception e) when (OfflineFailure(e)) { Notify(OfflineMessage(e)); }
    }

    private static StackPanel DownloadPages(int page, int count, Action<int> change)
    {
        var previous = Tool("left", "上一页", () => change(page - 1));
        var next = Tool("right", "下一页", () => change(page + 1));
        previous.IsEnabled = page > 0;
        next.IsEnabled = page + 1 < count;
        return Row(previous, Text($"{page + 1} / {count}", 13, Muted).Gap(8, 0, 8), next).Gap(b: 6);
    }
}
