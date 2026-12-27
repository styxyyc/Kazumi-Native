using Kazumi.Core;

namespace Kazumi.Tests;

public static class ImportTests
{
    public static void Run()
    {
        static void Check(bool condition, string message)
        {
            if (!condition) throw new InvalidOperationException("MediaImport: " + message);
        }

        var root = Directory.CreateTempSubdirectory("Kazumi-import-");
        string Touch(string name)
        {
            var path = Path.Combine(root.FullName, name);
            File.WriteAllBytes(path, []);
            return path;
        }
        try
        {
            var tenth = Touch("[Group] 暮色湖畔 S01E10 - 归鸟 [1080p].MKV");
            var second = Touch("暮色湖畔 - 02 · 末班车.mp4");
            var fourth = Touch("暮色湖畔 第04话.m4v");
            var sixth = Touch("暮色湖畔 [06][2160p].mp4");
            var eighth = Touch("暮色湖畔 E08.mp4");
            var exact = Touch("暮色湖畔 - 02 · 末班车.srt");
            Touch("暮色湖畔 - 02 · 末班车.zh.ass");
            var language = Touch("暮色湖畔 第04话.zh-Hans.ass");
            Touch("暮色湖畔 第04话.en.srt");
            Touch("暮色湖畔 E08.2.srt");
            Touch(".hidden.mp4");
            Touch("text.mp4.txt");
            root.CreateSubdirectory("extras");
            Touch(Path.Combine("extras", "预告片.mp4"));

            var season = MediaImport.Scan([root.FullName, second, root.FullName, exact]);
            Check(season.Select(i => i.Number).SequenceEqual([2, 4, 6, 8, 10]), "keep gaps, ignore nested files and duplicates");
            Check(season.Select(i => i.Path).SequenceEqual([second, fourth, sixth, eighth, tenth]), "episode formats");
            Check(season[0].Name == "末班车" && season[^1].Name == "归鸟", "clean episode titles");
            Check(MediaImport.SuggestTitle(season) == "暮色湖畔", "common title");
            Check(season[0].Subtitle == exact && season[1].Subtitle == language, "prefer exact, then Chinese subtitles");
            Check(season[3].Subtitle == null, "do not confuse a second episode number with language");
            Check(MediaImport.Scan([fourth]).Single().Subtitle == language, "single file and sibling subtitle");

            var dup = Touch("暮色湖畔 E02.mkv");
            var first = Touch("暮色湖畔 E01.mkv");
            var duplicates = MediaImport.Scan([dup, second, first]);
            Check(duplicates.Select(i => i.Number).SequenceEqual([1, 2, 3]) && duplicates[0].Path == first, "reserve distinct numbers");

            var high = Touch("clip10 2025-05-03 [1080].mp4");
            var low = Touch("clip2 [720] 2024.mp4");
            var extras = MediaImport.Scan([high, low]);
            Check(extras[0].Path == low && extras[0].Number == 1 && extras[1].Number == 2, "natural sort, skip years and resolutions");
            var numericTitle = MediaImport.Scan([Touch("86 - 02 [1080p].mp4")]);
            Check(numericTitle.Single().Number == 2 && MediaImport.SuggestTitle(numericTitle) == "86", "numeric title");
            var wrapped = MediaImport.Scan([Touch("[Group][暮色湖畔][04v2][720p].mp4")]);
            Check(wrapped.Single().Number == 4 && MediaImport.SuggestTitle(wrapped) == "暮色湖畔", "bracketed title");
            Check(MediaImport.Scan(["", "\0", Path.Combine(root.FullName, "missing.mp4")]).Count == 0, "invalid paths");
            foreach (var ext in "mp4 m4v MKV webm mov avi ts m2ts mts mpg mpeg wmv flv ogv 3gp vob m2v rmvb".Split(' '))
                Check(MediaImport.IsVideo("movie." + ext), "video extension " + ext);
            Check(!MediaImport.IsVideo("movie.mkv.exe"), "reject non-video extension");
            try
            {
                MediaImport.Scan([root.FullName], new CancellationToken(canceled: true));
                throw new InvalidOperationException("MediaImport: ignored cancellation");
            }
            catch (OperationCanceledException) { }
        }
        finally
        {
            root.Delete(recursive: true);
        }
    }
}
