using System.Runtime.InteropServices;

namespace Kazumi;

/// <summary>Each operation re-opens only the persisted id and rechecks file, title, URL and policy.</summary>
internal static partial class WindowsTransfer
{
    private const uint MaxBytes = 5, BlockRedirects = 0x0200, Direct = 1;
    private const int NotFound = unchecked((int)0x80200001);
    private static readonly object Sync = new();
    internal enum Operation { Check, Resume, Suspend, Cancel }
    internal sealed record Snapshot(long Bytes, bool Finished, bool Waiting, bool Suspended, uint Error = 0);

    private static string Title(Guid owner) => $"Kazumi MP4 · {owner:N}";
    private static InvalidDataException Mismatch() => new("Windows 任务与本机记录不匹配，已停止操作。");

    private static T WithManager<T>(Func<IManager, T> action)
    {
        lock (Sync)
        {
            try
            {
                var manager = (IManager)Activator.CreateInstance(Type.GetTypeFromCLSID(ManagerId, true)!)!;
                try { return action(manager); }
                finally { Marshal.ReleaseComObject(manager); }
            }
            catch (Exception e) when (e is COMException or InvalidCastException or UnauthorizedAccessException)
            {
                throw new InvalidDataException($"Windows 后台传输不可用（{e.HResult:X8}），可选择应用内下载。", e);
            }
        }
    }

    // Keep the new job suspended until the queue has atomically persisted the generated id.
    internal static SystemTransfer Create(Guid owner, Uri source, string path, long bytes) => WithManager(manager =>
    {
        if (owner == Guid.Empty || bytes is <= 0 or > OfflineTransfer.MaxEpisode ||
            !Path.IsPathFullyQualified(path) || File.Exists(path) || Directory.Exists(path))
            throw new InvalidDataException("系统下载目标不可用。");
        manager.CreateJob(Title(owner), 0, out Guid id, out var raw);
        try
        {
            var job = (IJob)raw;
            job.SetProxySettings(Direct, 0, 0);
            job.SetNoProgressTimeout(24 * 60 * 60);
            job.SetProperty(MaxBytes, new JobValue { Bytes = (ulong)bytes });
            ((IHttpOptions)raw).SetSecurityFlags(BlockRedirects);
            job.AddFile(source.AbsoluteUri, path);
            var ticket = new SystemTransfer(id, bytes, SystemTransfer.Fingerprint(source));
            Verify(job, owner, ticket, path);
            return ticket;
        }
        catch
        {
            ((ICancellation)raw).Cancel();
            throw;
        }
        finally { Marshal.ReleaseComObject(raw); }
    });

    private static void Verify(IJob job, Guid owner, SystemTransfer ticket, string path)
    {
        job.GetId(out var id);
        job.GetKind(out uint type);
        job.GetDisplayName(out string name);
        if (type != 0 || id != ticket.Id || name != Title(owner)) throw Mismatch();
        job.EnumFiles(out var files);
        try
        {
            files.GetCount(out uint count);
            if (count != 1) throw Mismatch();
            files.Next(1, out var file, out uint read);
            if (file == null || read != 1) throw Mismatch();
            try
            {
                file.GetLocalName(out var destination);
                file.GetRemoteName(out var source);
                if (!string.Equals(path, destination, StringComparison.OrdinalIgnoreCase) ||
                    !Uri.TryCreate(source, UriKind.Absolute, out var uri) || SystemTransfer.Fingerprint(uri) != ticket.AddressHash)
                    throw Mismatch();
            }
            finally { Marshal.ReleaseComObject(file); }
        }
        finally { Marshal.ReleaseComObject(files); }
        ((IHttpOptions)job).GetSecurityFlags(out uint flags);
        job.GetProperty(MaxBytes, out var cap);
        if (flags != BlockRedirects || cap.Bytes != (ulong)ticket.Bytes) throw Mismatch();
    }

    internal static Snapshot Run(Guid owner, SystemTransfer ticket, string path, Operation operation) =>
        WithManager<Snapshot>(manager =>
        {
            if (!ticket.Valid() || owner == Guid.Empty) throw Mismatch();
            var id = ticket.Id;
            object raw;
            try { manager.GetJob(ref id, out raw); }
            catch (COMException e) when (e.HResult == NotFound)
            {
                if (operation == Operation.Cancel) return new(0, false, false, false);
                // The process may have closed after successful Complete and before attaching.
                if (File.Exists(path) && new FileInfo(path).Length == ticket.Bytes)
                    return new(ticket.Bytes, true, false, false);
                throw new InvalidDataException("Windows 已移除此任务，请取消后重新下载。");
            }
            try
            {
                var job = (IJob)raw;
                Verify(job, owner, ticket, path);
                job.GetState(out var state);
                if (operation == Operation.Cancel)
                {
                    job.Cancel();
                    return new(0, false, false, false);
                }
                if (File.Exists(path) || Directory.Exists(path)) throw Mismatch();
                if (operation == Operation.Suspend)
                {
                    if (state is State.Queued or State.Connecting or State.Transferring or State.TransientError) job.Suspend();
                    return new(0, false, false, true);
                }
                job.GetProgress(out var progress);
                if (progress.Files != 1 || progress.Received > (ulong)ticket.Bytes ||
                    progress.Total != ulong.MaxValue && progress.Total != (ulong)ticket.Bytes)
                    throw new InvalidDataException("服务器返回的文件大小已变化，请取消后重试。");
                if (state == State.Transferred)
                {
                    if (progress.Done != 1 || progress.Received != (ulong)ticket.Bytes) throw Mismatch();
                    job.Complete();
                    return new(ticket.Bytes, true, false, false);
                }
                if (operation == Operation.Resume && state is (State.Suspended or State.Error))
                {
                    job.Resume();
                    job.GetState(out state);
                }
                uint code = 0;
                if (state is State.Error or State.TransientError)
                {
                    job.GetError(out var error);
                    try { error.GetError(out _, out code); }
                    finally { Marshal.ReleaseComObject(error); }
                }
                if (state == State.Error) throw new InvalidDataException($"系统下载失败（{code:X8}），请检查网络或改用应用内下载。");
                if (state is State.Cancelled or State.Acknowledged) throw new InvalidDataException("系统任务已结束，请重选来源。");
                return new((long)progress.Received, false, state == State.TransientError, state == State.Suspended, code);
            }
            finally { Marshal.ReleaseComObject(raw); }
        });
}
