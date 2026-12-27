namespace Kazumi;

public partial class MainWindow
{
    private bool systemWaiting;
    private readonly HashSet<Guid> updatingTransfers = [];

    // This is still one application queue. Only the currently submitted item is allowed
    // to keep transferring after exit. No startup registration or background helper.
    private async Task<string> FetchWithWindows(OfflineJob job, PlaySource source, OfflineFiles files,
        IProgress<OfflineProgress> progress, CancellationToken ct)
    {
        var address = SystemDownload.Eligible(source) ??
            throw new InvalidDataException("此地址不适合系统下载，请改用应用内下载。");
        if (job.Transfer == null)
        {
            long bytes = await SystemDownload.MeasureAsync(source, ct);
            ct.ThrowIfCancellationRequested();
            files.CheckDownloadTarget(library, job);
            string path = files.SystemTarget(job, bytes);
            var created = await Task.Run(() => WindowsTransfer.Create(job.Id, address, path, bytes), ct);
            try
            {
                ct.ThrowIfCancellationRequested();
                if (job.Resolve(library) != source || !library.Downloads.Contains(job))
                    throw new InvalidDataException("下载来源已变化，请重新选择。");
                job.Transfer = created;
                SaveDownloads(library);
            }
            catch
            {
                job.Transfer = null;
                await Task.Run(() => WindowsTransfer.Run(job.Id, created, path, WindowsTransfer.Operation.Cancel));
                throw;
            }
        }
        var ticket = job.Transfer;
        if (ticket.AddressHash != SystemTransfer.Fingerprint(address))
            throw new InvalidDataException("已保存的任务与来源不一致，请取消后重新选择。");
        var action = WindowsTransfer.Operation.Resume;
        while (true)
        {
            ct.ThrowIfCancellationRequested();
            if (job.Resolve(library) != source) throw new InvalidDataException("已绑定的来源发生变化，请重新确认。");
            files.CheckDownloadTarget(library, job);
            string target = files.SystemTarget(job);
            var state = await Task.Run(() => WindowsTransfer.Run(job.Id, ticket, target, action), ct);
            ct.ThrowIfCancellationRequested();
            if (state.Finished) return files.CompletedSystemFile(job);
            if (state.Suspended) throw new InvalidDataException("系统已暂停任务，可点击重试。");
            systemWaiting = state.Waiting;
            progress.Report(new OfflineProgress(state.Bytes, ticket.Bytes));
            await Task.Delay(state.Waiting ? 3000 : 900, ct);
            action = WindowsTransfer.Operation.Check;
        }
    }

    private async Task ControlSystemTransfer(OfflineJob job, WindowsTransfer.Operation action)
    {
        if (job.Transfer is not { } ticket) return;
        string path = VideoFiles.SystemTarget(job);
        await Task.Run(() => WindowsTransfer.Run(job.Id, ticket, path, action));
    }

    private async Task SuspendSystemTransfer(OfflineJob job)
    {
        try { await ControlSystemTransfer(job, WindowsTransfer.Operation.Suspend); }
        catch (Exception e) when (OfflineFailure(e))
        {
            job.State = OfflineState.Failed;
            job.Error = "未能确认系统任务已暂停。" + OfflineMessage(e);
            Save();
        }
    }
}
