namespace Kazumi.Core;

/// <summary>Only for independent, replay-safe public reads. The delegate must validate
/// the payload before returning. Only the caller commits the winning result.</summary>
public static class PublicRead
{
    public static async Task<(int Index, T Value)> FirstValidAsync<T>(
        int count, int delayMs, int budgetMs, Func<int,CancellationToken,Task<T>> read, CancellationToken ct)
    {
        if (count is < 1 or > 3 || delayMs < 0 || budgetMs <= 0)
            throw new ArgumentOutOfRangeException();
        using var scope = CancellationTokenSource.CreateLinkedTokenSource(ct);
        scope.CancelAfter(budgetMs);
        var token = scope.Token;
        var pending = new List<Task<(int Index, T Value)>>(2);
        int next = 0;
        try
        {
            token.ThrowIfCancellationRequested();
            pending.Add(Try(next++));
            if (count > 1 && !pending[0].IsCompleted)
            {
                await Task.WhenAny(pending[0], Task.Delay(delayMs, token)).ConfigureAwait(false);
                token.ThrowIfCancellationRequested();
                if (!pending[0].IsCompleted) pending.Add(Try(next++));
            }
            while (true)
            {
                var done = await Task.WhenAny(pending).WaitAsync(token).ConfigureAwait(false);
                token.ThrowIfCancellationRequested();
                pending.Remove(done);
                try
                {
                    var result = await done.ConfigureAwait(false);
                    token.ThrowIfCancellationRequested();
                    return result;
                }
                catch (HttpRequestException e) when (e.StatusCode is System.Net.HttpStatusCode.TooManyRequests
                    or System.Net.HttpStatusCode.Forbidden or System.Net.HttpStatusCode.Unauthorized)
                {
                    // Never start a further request to work around an explicit refusal.
                    throw;
                }
                catch (Exception e) when (!token.IsCancellationRequested &&
                    e is HttpRequestException or IOException or InvalidDataException or
                        System.Text.Json.JsonException or OperationCanceledException)
                {
                    if (next < count) pending.Add(Try(next++));
                    else if (pending.Count == 0) throw;
                }
            }
        }
        finally
        {
            scope.Cancel();
            foreach (var task in pending) _ = ObserveAsync(task);
        }

        async Task<(int, T)> Try(int index)
        {
            // Reserve time for a third repository even if the first two connections hang.
            using var attempt = CancellationTokenSource.CreateLinkedTokenSource(token);
            if (count == 3 && index < 2 && pending.Count == 0) attempt.CancelAfter(Math.Max(1, budgetMs / 2));
            return (index, await read(index, attempt.Token).ConfigureAwait(false));
        }
    }

    private static async Task ObserveAsync(Task task)
    {
        try { await task.ConfigureAwait(false); }
        catch (Exception) { /* Discard the cancelled or losing read. */ }
    }
}
