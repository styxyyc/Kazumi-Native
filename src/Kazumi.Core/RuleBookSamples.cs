namespace Kazumi.Core;

/// <summary>Reserved domains and synthetic response bodies. No media is fetched.</summary>
public static class RuleBookSamples
{
    public const string Template = """
        {
          "name": "本地练习",
          "version": "1.0",
          "api": "10",
          "type": "anime",
          "baseURL": "https://video.example.invalid/",
          "searchMode": "xpath",
          "searchURL": "https://video.example.invalid/search?q=@keyword",
          "searchList": "//article",
          "searchName": "//a",
          "searchResult": "//a",
          "chapterMode": "xpath",
          "chapterRoads": "//ul",
          "chapterResult": "//li/a",
          "useWebview": false,
          "useNativePlayer": true,
          "muliSources": true
        }
        """;

    public const string Search = """
        <html><body>
        <article><a href="/details/1">暮色湖畔</a></article>
        <article><a href="/details/2">月夜来信</a></article>
        </body></html>
        """;
    public const string Episodes = """
        <html><body>
        <ul><li><a href="/line-a/01.mp4">第 1 集</a></li><li><a href="/line-a/02.mp4">第 2 集</a></li></ul>
        <ul><li><a href="/line-b/01.m3u8">EP01</a></li><li><a href="/line-b/02.m3u8">EP02</a></li></ul>
        </body></html>
        """;
}
