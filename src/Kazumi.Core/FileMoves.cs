namespace Kazumi.Core;

// A completed temporary file may still be locked by a background reader. Keep the old target intact
// until an atomic move succeeds. Only invoked on transfer workers or the separate update process.
internal static class FileMoves
{
    internal static void Replace(string temp, string destination, CancellationToken ct) => RetryBusy(() =>
    {
        ct.ThrowIfCancellationRequested();
        if ((File.GetAttributes(Path.GetDirectoryName(temp)!) & FileAttributes.ReparsePoint) != 0 ||
            (File.GetAttributes(temp) & FileAttributes.ReparsePoint) != 0)
            throw new InvalidDataException("临时目录或文件已变化。");
        File.Move(temp, destination, true);
    }, ct);

    internal static void RetryBusy(Action move, CancellationToken ct = default)
    {
        for (int attempt = 0; ; attempt++)
        {
            try { move(); return; }
            catch (Exception e) when (attempt < 7 && (e is IOException or UnauthorizedAccessException) &&
                (e.HResult & 0xffff) is 5 or 32 or 33)
            {
                int delay = Math.Min(800, 50 << attempt);
                if (ct.CanBeCanceled) { if (ct.WaitHandle.WaitOne(delay)) ct.ThrowIfCancellationRequested(); }
                else Thread.Sleep(delay);
            }
        }
    }
}
