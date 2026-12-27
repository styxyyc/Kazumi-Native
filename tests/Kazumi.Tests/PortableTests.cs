using System.IO.Compression;
using System.Reflection;
using System.Security.Cryptography;
using Kazumi.Core;

internal static class PortableTests
{
    public static void RejectBadArchives()
    {
        string root = "Kazumi-1.0.0-win-x64";
        foreach (var path in new[] { "../elsewhere", "/outside", "C:/other", "con.ini", "bad:file", "Kazumi.exe", "nested/../other" })
        {
            using var data = new MemoryStream();
            using (var zip = new ZipArchive(data,ZipArchiveMode.Create,true))
            {
                foreach (string required in new[] { "Kazumi.exe","Kazumi.dll","Kazumi.Core.dll","Kazumi.runtimeconfig.json",
                    "coreclr.dll","PresentationFramework.dll","libvlc/win-x64/libvlc.dll","Assets/Dusk.mp4","Kazumi.portable",path })
                    zip.CreateEntry(root+"/"+required);
            }
            data.Position = 0;
            using var check = new ZipArchive(data,ZipArchiveMode.Read);
            try { PortableUpdate.Inspect(check,root); throw new Exception($"Accepted unsafe ZIP entry {path}"); }
            catch (InvalidDataException) { }
        }
        int attempts = 0;
        FileMoves.RetryBusy(() =>
        {
            if (++attempts == 1) throw new IOException("sharing", unchecked((int)0x80070020));
            if (attempts == 2) throw new UnauthorizedAccessException();
        });
        if (attempts != 3) throw new Exception("Transient Windows lock not retried");
        int invalid = 0;
        try { FileMoves.RetryBusy(() => { invalid++; throw new InvalidDataException("invalid"); }); }
        catch (InvalidDataException) { }
        if (invalid != 1) throw new Exception("Do not retry a validation failure");
        Console.WriteLine("Portable ZIP layout, invalid entry guards and bounded file lock retry passed.");
    }

    public static async Task Run(string file,string? previous,bool remote)
    {
        var root = Directory.CreateTempSubdirectory("KazumiPublish-");
        try
        {
            var current = Version.Parse(BuildInfo.Version);
            string sha = (await File.ReadAllTextAsync(file+".sha256")).Split(' ')[0].Trim();
            if (remote)
            {
                var service = new GitHubUpdates();
                var latest = await service.LatestAsync(true);
                if (latest?.Version != current || !sha.Equals(latest.Sha256,StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException("The public feed does not yet match this Windows release.");
                var installer = await service.LatestAsync(true,installer:true);
                var msiFile = Path.ChangeExtension(file,".msi");
                var msiSha = (await File.ReadAllTextAsync(msiFile+".sha256")).Split(' ')[0].Trim();
                if (installer is not { Installer:true } || installer.Version != current ||
                    !msiSha.Equals(installer.Sha256,StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException("The public MSI and this build do not match.");
                var setup = await service.DownloadAsync(installer,root.FullName);
                if (!Path.GetFileName(setup).Equals(Path.GetFileName(msiFile),StringComparison.Ordinal) ||
                    new FileInfo(setup).Length != new FileInfo(msiFile).Length)
                    throw new InvalidDataException("Installer length or name mismatch.");
                Console.WriteLine($"GitHub {installer.FileName} downloaded with verified digest {msiSha}");
                file = await service.DownloadAsync(latest,root.FullName);
                Console.WriteLine($"GitHub {latest.Tag} downloaded with verified digest {sha}");
            }
            else
            {
                try
                {
                    await PortableUpdate.ExtractAsync(file,new string('0',64),current,root.FullName);
                    throw new Exception("Accepted invalid package digest");
                }
                catch (InvalidDataException) { }
            }
            string extracted = await PortableUpdate.ExtractAsync(file,sha,current,root.FullName);
            PortableUpdate.ValidateDirectory(extracted,current);
            if (Directory.EnumerateFiles(extracted,"*.msi",SearchOption.AllDirectories).Any())
                throw new InvalidDataException("Installer must be separate from portable ZIP.");
            string stray = Path.Combine(extracted,"unmanaged.user");
            File.WriteAllText(stray,"sample");
            try { PortableUpdate.ValidateDirectory(extracted,current); throw new Exception("Extra file not blocked"); }
            catch (InvalidDataException) { }
            File.Delete(stray);
            Console.WriteLine("Verified portable inventory, Windows assemblies and package digest.");
            if (previous == null) return;
            var previousVersion = Version.Parse(AssemblyName.GetAssemblyName(Path.Combine(previous,"Kazumi.dll")).Version!.ToString(3));
            string primary = Path.Combine(root.FullName,"App");
            if (File.Exists(previous + ".zip") && File.Exists(previous + ".zip.sha256"))
            {
                var oldDigest = (await File.ReadAllTextAsync(previous + ".zip.sha256")).Split(' ')[0].Trim();
                var old = await PortableUpdate.ExtractAsync(previous + ".zip", oldDigest, previousVersion, root.FullName);
                PortableUpdate.MoveVerified(old, primary, previousVersion);
                Console.WriteLine($"Extracted complete previous release {previousVersion}.");
            }
            else
            {
                Directory.CreateDirectory(primary);
                var paths = new List<string>();
                foreach (string relative in new[] { "Kazumi.exe","Kazumi.dll","Kazumi.Core.dll","Kazumi.runtimeconfig.json",
                    "coreclr.dll","PresentationFramework.dll","libvlc/win-x64/libvlc.dll","Assets/Dusk.mp4" })
                {
                    string destination = Path.Combine(primary,relative);
                    Directory.CreateDirectory(Path.GetDirectoryName(destination)!);
                    File.Copy(Path.Combine(previous,relative),destination);
                    paths.Add(relative);
                }
                File.WriteAllLines(Path.Combine(primary,PortableUpdate.Inventory),
                    new[] { "Kazumi Native Windows " + previousVersion.ToString(3) }.Concat(paths));
            }
            string staging = Path.Combine(root.FullName,".Kazumi-new-" + Guid.NewGuid().ToString("N"));
            PortableUpdate.MoveVerified(extracted, staging, current);
            var copy = PortableUpdate.Swap(primary,previousVersion,staging,current);
            PortableUpdate.ValidateDirectory(copy,previousVersion);
            PortableUpdate.ValidateDirectory(primary,current);
            if (Directory.Exists(staging)) throw new Exception("Stage not moved");
            PortableUpdate.MoveVerified(primary, staging, current);
            PortableUpdate.MoveVerified(copy, primary, previousVersion);
            PortableUpdate.ValidateDirectory(primary, previousVersion);
            PortableUpdate.ValidateDirectory(staging, current);
            Console.WriteLine($"Isolated replacement {previousVersion} -> {current} and restore -> {previousVersion} verified.");
        }
        finally
        {
            // Never remove anything outside the private, generated test directory.
            if (PortableUpdate.IsChild(Path.GetTempPath(),root.FullName) && root.Name.StartsWith("KazumiPublish-"))
                root.Delete(true);
        }
    }
}
