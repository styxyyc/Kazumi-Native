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
        Console.WriteLine("Portable ZIP layout and invalid entry guards passed.");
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
            string stray = Path.Combine(extracted,"unmanaged.user");
            File.WriteAllText(stray,"sample");
            try { PortableUpdate.ValidateDirectory(extracted,current); throw new Exception("Extra file not blocked"); }
            catch (InvalidDataException) { }
            File.Delete(stray);
            Console.WriteLine("Verified portable inventory, Windows assemblies and package digest.");
            if (previous == null) return;
            // Use only the previous build's binaries, in an isolated test directory.
            var previousVersion = Version.Parse(AssemblyName.GetAssemblyName(Path.Combine(previous,"Kazumi.dll")).Version!.ToString(3));
            string primary = Path.Combine(root.FullName,"App");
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
            string staging = Path.Combine(root.FullName,".Kazumi-new-" + Guid.NewGuid().ToString("N"));
            Directory.Move(extracted,staging);
            var copy = PortableUpdate.Swap(primary,previousVersion,staging,current);
            PortableUpdate.ValidateDirectory(copy,previousVersion);
            PortableUpdate.ValidateDirectory(primary,current);
            if (Directory.Exists(staging)) throw new Exception("Stage not moved");
            Console.WriteLine($"Isolated replacement {previousVersion} -> {current} and previous files verified.");
        }
        finally
        {
            // Never remove anything outside the private, generated test directory.
            if (PortableUpdate.IsChild(Path.GetTempPath(),root.FullName) && root.Name.StartsWith("KazumiPublish-"))
                root.Delete(true);
        }
    }
}
