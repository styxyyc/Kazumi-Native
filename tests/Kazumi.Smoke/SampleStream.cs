using System.IO;
using System.Net;
using System.Net.Http;

internal sealed class SampleStream(string sample) : HttpMessageHandler
{
    public TaskCompletionSource Started { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
    public int Requests;
    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
    {
        if (request.RequestUri?.Host != "media.example.org" || request.Method != HttpMethod.Get)
            throw new Exception("Unexpected transfer request.");
        if (Interlocked.Increment(ref Requests) == 1)
        {
            Started.TrySetResult();
            await Task.Delay(TimeSpan.FromSeconds(20), ct);
            throw new Exception("Expected the first request to pause.");
        }
        return new HttpResponseMessage(HttpStatusCode.OK)
        {
            RequestMessage = request, Content = new ByteArrayContent(await File.ReadAllBytesAsync(sample, ct))
        };
    }
}
