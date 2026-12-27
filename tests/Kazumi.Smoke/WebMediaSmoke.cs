using System.IO;
using Kazumi;

public static class WebMediaSmoke
{
    public static async Task RunAsync(string root, CancellationToken ct = default)
    {
        foreach (var rejected in new[]
        {
            "file:///C:/invalid.mp4", "http://media.invalid/watch", "https://[::1]/private",
            "https://127.0.0.1/private", "https://192.168.1.1/private", "https://user@media.invalid/private"
        })
        {
            try { await WebMediaResolver.ResolveAsync(rejected, root, ct); }
            catch (InvalidDataException) { continue; }
            throw new InvalidOperationException("Expected an invalid playback URL to be rejected.");
        }

        using var cancelled = new CancellationTokenSource();
        cancelled.Cancel();
        try
        {
            await WebMediaResolver.SelfTestAsync(root, cancelled.Token);
            throw new InvalidOperationException("Expected cancellation.");
        }
        catch (OperationCanceledException) when (cancelled.IsCancellationRequested) { }

        var result = await WebMediaResolver.SelfTestAsync(root, ct);
        if (result != "https://media.invalid/stream?part=2&q=hd")
            throw new InvalidOperationException("Failed to select the offline video source by MIME type.");
        Console.WriteLine("InPrivate WebView2: public media HTML, MIME, cancellation and URL validation passed.");
    }
}
