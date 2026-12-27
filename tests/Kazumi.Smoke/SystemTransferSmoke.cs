using System.Diagnostics;
using System.IO;
using System.Security.Cryptography;
using Kazumi;
using Kazumi.Core;
using static Kazumi.WindowsTransfer;

internal static class SystemTransferSmoke
{
    // No server response is allowed until this separate process has exited.
    internal static int ResumeFixture(string folder, string jobId, string ownerId, string endpoint)
    {
        if (Path.GetFileName(folder) != folder || !folder.StartsWith("KazumiBits-", StringComparison.Ordinal) ||
            !Guid.TryParseExact(jobId, "N", out var job) || !Guid.TryParseExact(ownerId, "N", out var owner) ||
            !Uri.TryCreate(endpoint, UriKind.Absolute, out var address) || !address.IsLoopback ||
            address.Host != "127.0.0.1" || address.Scheme != "http") return 2;
        var sample = new FileInfo(Path.Combine(AppContext.BaseDirectory, "Assets", "Dusk.mp4"));
        var ticket = new SystemTransfer(job, sample.Length, SystemTransfer.Fingerprint(address));
        var state = Run(owner, ticket, Path.Combine(Path.GetTempPath(), folder, "video.mp4"), Operation.Resume);
        return state.Suspended || state.Finished ? 1 : 0;
    }

    internal static async Task RunAsync()
    {
        string sample = Path.Combine(AppContext.BaseDirectory, "Assets", "Dusk.mp4");
        var root = Directory.CreateTempSubdirectory("KazumiBits-");
        try
        {
            await Task.Run(async () =>
            {
                var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                using var server = LocalVideoShare.Loopback(sample, release.Task);
                string output = Path.Combine(root.FullName, "video.mp4");
                long bytes = new FileInfo(sample).Length;
                var owner = Guid.NewGuid();
                Console.WriteLine("Creating a suspended loopback test job.");
                var ticket = Create(owner, server.Address, output, bytes);
                try
                {
                    Console.WriteLine("Verifying that mismatched operations leave the test job untouched.");
                    void Reject(Action action)
                    {
                        try { action(); }
                        catch (InvalidDataException) { return; }
                        throw new Exception("Unrelated transfer accepted");
                    }
                    Reject(() => Run(Guid.NewGuid(), ticket, output, Operation.Cancel));
                    Reject(() => Run(owner, ticket with { AddressHash = new string('0', 64) }, output, Operation.Cancel));
                    Reject(() => Run(owner, ticket, output + ".other", Operation.Cancel));
                    if (!Run(owner, ticket, output, Operation.Check).Suspended)
                        throw new Exception("Transfer started before consent was saved");
                    Run(owner, ticket, output, Operation.Resume);
                    Run(owner, ticket, output, Operation.Suspend);
                    Console.WriteLine("BITS resume and suspend acknowledged.");
                    var command = new ProcessStartInfo(Path.Combine(AppContext.BaseDirectory, "Kazumi.Smoke.exe"))
                    {
                        UseShellExecute = false, CreateNoWindow = true,
                        ArgumentList = { "--resume-bits-fixture", root.Name, ticket.Id.ToString("N"), owner.ToString("N"), server.Address.AbsoluteUri }
                    };
                    using var worker = Process.Start(command) ?? throw new Exception("Could not launch background fixture.");
                    using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(20));
                    await worker.WaitForExitAsync(timeout.Token);
                    if (worker.ExitCode != 0 || File.Exists(output)) throw new Exception("Unexpected early completion");
                    Console.WriteLine("Submitting process exited. Releasing local HTTP server and reacquiring job.");
                    release.TrySetResult();
                    var watch = Stopwatch.StartNew();
                    var state = Run(owner, ticket, output, Operation.Check);
                    uint reported = 0;
                    while (!state.Finished)
                    {
                        if (state.Error != reported)
                        {
                            reported = state.Error;
                            Console.WriteLine($"BITS transient {reported:X8}, server {server.Active}.");
                        }
                        if (watch.Elapsed > TimeSpan.FromSeconds(45))
                            throw new TimeoutException($"BITS loopback {state.Bytes}, waiting {state.Waiting}, paused {state.Suspended}, server {server.Active}, {state.Error:X8}");
                        await Task.Delay(300);
                        state = Run(owner, ticket, output, Operation.Check);
                    }
                    if (state.Bytes != bytes || !SHA256.HashData(File.ReadAllBytes(output)).SequenceEqual(SHA256.HashData(File.ReadAllBytes(sample))))
                        throw new Exception("BITS receipt did not match the test video.");
                    Console.WriteLine($"Windows BITS transferred {bytes} bytes over loopback, completion and SHA-256 verified.");
                }
                finally { Run(owner, ticket, output, Operation.Cancel); }
            });
        }
        finally
        {
            if (root.Parent?.FullName != Path.TrimEndingDirectorySeparator(Path.GetTempPath()) ||
                !root.Name.StartsWith("KazumiBits-", StringComparison.Ordinal) ||
                root.Attributes.HasFlag(FileAttributes.ReparsePoint)) throw new IOException("Unexpected fixture directory.");
            root.Delete(recursive: true);
        }
    }
}
