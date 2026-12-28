using System.Diagnostics;
using System.Net;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Xml.XPath;
using HtmlAgilityPack;

namespace Kazumi.Core;

public sealed partial class RuleClient
{
    private static string Detection(JsonElement obj) => Text(obj, "captchaDetectValue") is { Length: > 0 } value
        ? value : Text(obj, "captchaImage");

    private void RegisterXPath(string name, bool relative = false, string? expression = null)
    {
        var value = expression ?? Text(rule, name);
        if (value == "//" && name == "chapterRoads") value = "/*";
        if (value.Length == 0 && name == "searchResult") value = ".";
        if (value.Length is 0 or > 2048 || value.Contains('\0') || value.Count(c => c is '[' or '(' or '|') > 40 ||
            value.Count(c => c == '/') > 80)
            throw new InvalidDataException("XPath 为空或过于复杂。");

        // Kazumi's old [@attr*='...'] syntax and nested // paths aren't standard XPath.
        value = Regex.Replace(value, """\[@([\w-]+)\s*\*=\s*('[^']*'|"[^"]*")\]""",
            "[contains(@$1,$2)]", RegexOptions.NonBacktracking);
        if (relative) value = Regex.Replace(value, @"(^|\|)\s*//", "$1.//", RegexOptions.NonBacktracking);
        var query = XPathExpression.Compile(value);
        if (query.ReturnType != XPathResultType.NodeSet) throw new InvalidDataException("XPath 需要返回节点。");
        selectors[name] = query;
    }

    // The HTML parser has no JS runtime, stylesheet loader, remote includes or external entity resolver.
    private sealed class Sample
    {
        public readonly XPathNavigator Root;
        private readonly Stopwatch elapsed = Stopwatch.StartNew();
        private int remaining = 1_500_000;
        private int remainingText = 16 * 1024 * 1024;
        private readonly CancellationToken ct;

        public Sample(string body, CancellationToken cancellation)
        {
            ct = cancellation;
            if (body.AsSpan().Count('<') > 120000)
                throw new InvalidDataException("网页包含过多标记。");
            HtmlDocument document = new() { OptionReadEncoding = false, OptionMaxNestedChildNodes = 160 };
            try { document.LoadHtml(body); }
            // HtmlAgilityPack raises a plain Exception for OptionMaxNestedChildNodes.
            catch (Exception ex) when (ex.GetType() == typeof(Exception) || ex is ApplicationException or System.Xml.XmlException)
            { throw new InvalidDataException("无法读取 HTML 或嵌套层次过深。", ex); }
            if (document.DocumentNode.Descendants().Take(60001).Count() > 60000)
                throw new InvalidDataException("网页包含过多节点。");
            ct.ThrowIfCancellationRequested();
            Root = new BoundedNavigator(document.CreateNavigator(), this);
        }

        private string ReadText(string value)
        {
            if ((remainingText -= value.Length) < 0)
                throw new InvalidDataException("网页选择器读取的文本过多。");
            return value;
        }

        private void Visit()
        {
            if ((--remaining & 511) != 0) return;
            ct.ThrowIfCancellationRequested();
            if (remaining <= 0 || elapsed.Elapsed > TimeSpan.FromSeconds(3))
                throw new InvalidDataException("网页选择器计算量过大，请简化规则。");
        }

        // The XPath evaluator may be scanning ancestors, siblings or predicates while no results
        // are returned. Count navigation operations across all clones, not only the output rows.
        private sealed class BoundedNavigator(XPathNavigator inner, Sample sample) : XPathNavigator
        {
            private XPathNavigator Navigator { get; } = inner;
            public override XPathNavigator Clone() => new BoundedNavigator(Navigator.Clone(), sample);
            public override bool IsSamePosition(XPathNavigator other) =>
                other is BoundedNavigator cursor && Navigator.IsSamePosition(cursor.Navigator);
            public override bool MoveTo(XPathNavigator other)
            {
                sample.Visit();
                return other is BoundedNavigator cursor && Navigator.MoveTo(cursor.Navigator);
            }
            public override bool MoveToFirstAttribute() { sample.Visit(); return Navigator.MoveToFirstAttribute(); }
            public override bool MoveToFirstChild() { sample.Visit(); return Navigator.MoveToFirstChild(); }
            public override bool MoveToFirstNamespace(XPathNamespaceScope scope) => false;
            public override bool MoveToId(string id) { sample.Visit(); return Navigator.MoveToId(id); }
            public override bool MoveToNext() { sample.Visit(); return Navigator.MoveToNext(); }
            public override bool MoveToNextAttribute() { sample.Visit(); return Navigator.MoveToNextAttribute(); }
            public override bool MoveToNextNamespace(XPathNamespaceScope scope) => false;
            public override bool MoveToParent() { sample.Visit(); return Navigator.MoveToParent(); }
            public override bool MoveToPrevious() { sample.Visit(); return Navigator.MoveToPrevious(); }
            public override string GetAttribute(string localName, string namespaceURI) => sample.ReadText(Navigator.GetAttribute(localName, namespaceURI) ?? "");
            public override string BaseURI => Navigator.BaseURI;
            public override bool IsEmptyElement => Navigator.IsEmptyElement;
            public override string LocalName => Navigator.LocalName;
            public override string Name => Navigator.Name;
            public override string NamespaceURI => Navigator.NamespaceURI;
            public override System.Xml.XmlNameTable NameTable => Navigator.NameTable;
            public override XPathNodeType NodeType => Navigator.NodeType;
            public override string Prefix => Navigator.Prefix;
            public override string Value { get { sample.Visit(); return sample.ReadText(Navigator.Value ?? ""); } }
        }
    }

    private static IEnumerable<XPathNavigator> Select(XPathNavigator root, XPathExpression expression, int limit)
    {
        var matches = root.Select(expression.Clone());
        while (limit-- > 0 && matches.MoveNext())
            if (matches.Current is { } node) yield return node.Clone();
    }

    private static string ReadNode(XPathNavigator? node, bool link = false)
    {
        if (node == null) return "";
        var value = link && node.NodeType == XPathNodeType.Element ? node.GetAttribute("href", "") : node.Value;
        return WebUtility.HtmlDecode(value ?? "").Trim();
    }

    private void CheckVerification(string body, XPathNavigator root)
    {
        if (Regex.IsMatch(body, @"<title[^>]*>\s*(?:搜索验证|安全验证|人机验证|驗證碼|人機驗證)", RegexOptions.IgnoreCase | RegexOptions.NonBacktracking))
            throw new RuleVerificationException();
        var guard = Field(rule, "antiCrawlerConfig");
        if (Flag(guard, "enabled") && Detection(guard) is { Length: > 0 } detect)
        {
            bool blocked = Text(guard, "captchaDetectType") switch
            {
                "2" => body.Contains(detect, StringComparison.Ordinal),
                "3" => false, // No third-party regex or challenge scripts.
                _ => Select(root, selectors["captcha"], 1).Any()
            };
            if (blocked) throw new RuleVerificationException();
        }
    }

    private IEnumerable<MatchResult> HtmlSearch(string body, CancellationToken ct)
    {
        var root = new Sample(body, ct).Root;
        CheckVerification(body, root);
        bool found = false;
        foreach (var row in Select(root, selectors["searchList"], MaxResults))
        {
            ct.ThrowIfCancellationRequested();
            var title = ReadNode(Select(row, selectors["searchName"], 1).FirstOrDefault());
            var href = ReadNode(Select(row, selectors["searchResult"], 1).FirstOrDefault(), true);
            if (title.Length == 0 || href.Length == 0 || (!apiChapter && Resolve(href) == null)) continue;
            found = true;
            yield return new(Short(title), href);
        }
        if (found || !LegacyVod) yield break;
        // Some older positional selectors lose a wrapper when a site's layout changes.
        // Accept only same-site detail links with an explicit poster title, never arbitrary links.
        foreach (var link in Select(root, XPathExpression.Compile("//a[@href][img[@alt]]"), MaxResults))
        {
            ct.ThrowIfCancellationRequested();
            string href = ReadNode(link, true);
            if (VodId(href) == null) continue;
            var title = ReadNode(Select(link, XPathExpression.Compile("./img/@alt"), 1).FirstOrDefault());
            if (title.Length > 0) yield return new(Short(title), href);
        }
    }

    private bool LegacyVod => !apiChapter && Text(rule, "searchURL").Contains("/vodsearch/") &&
        Text(rule, "searchList").Contains("/div[") && Text(rule, "chapterRoads").Contains("/div[");

    private string? VodId(string key)
    {
        if (Resolve(key) is not { } uri || uri.IdnHost != Host || uri.Query.Length != 0) return null;
        var id = Regex.Match(uri.AbsolutePath, @"^/voddetail/([0-9]{1,12})\.html$", RegexOptions.NonBacktracking);
        return id.Success ? id.Groups[1].Value : null;
    }

    private IEnumerable<SourceLine> HtmlRoads(string body, string key, CancellationToken ct)
    {
        var root = new Sample(body, ct).Root;
        int budget = 4 * 1024 * 1024, position = 0;
        foreach (var row in Select(root, selectors["chapterRoads"], MaxRoads))
        {
            List<SourceEpisode> episodes = [];
            HashSet<string> urls = new(StringComparer.Ordinal);
            foreach (var (index, node) in Select(row, selectors["chapterResult"], MaxEpisodes).Index())
            {
                ct.ThrowIfCancellationRequested();
                if (Resolve(ReadNode(node, true)) is not { } uri || !urls.Add(uri.AbsoluteUri)) continue;
                var title = string.Concat(ReadNode(node).Where(c => !char.IsWhiteSpace(c)));
                if ((budget -= title.Length + uri.AbsoluteUri.Length) < 0)
                    throw new InvalidDataException("网页包含过多分集。");
                episodes.Add(Episode(title, uri.AbsoluteUri, index));
            }
            if (episodes.Count > 0) yield return new($"线路 {++position}", episodes);
        }
        if (position > 0 || !LegacyVod || VodId(key) is not { } id) yield break;
        var pattern = new Regex(@"^/vodplay/" + id + @"-([0-9]{1,4})-([0-9]{1,6})\.html$", RegexOptions.NonBacktracking);
        Dictionary<string,List<SourceEpisode>> roads = [];
        HashSet<string> seen = new(StringComparer.Ordinal);
        foreach (var node in Select(root, XPathExpression.Compile("//a[contains(@href, '/vodplay/')]"), MaxEpisodes))
        {
            ct.ThrowIfCancellationRequested();
            if (Resolve(ReadNode(node, true)) is not { } url || url.IdnHost != Host || url.Query.Length != 0 ||
                !seen.Add(url.AbsoluteUri)) continue;
            var match = pattern.Match(url.AbsolutePath);
            if (!match.Success) continue;
            string name = match.Groups[1].Value;
            if (!roads.TryGetValue(name, out var list))
            {
                if (roads.Count >= MaxRoads) continue;
                roads.Add(name, list = []);
            }
            list.Add(Episode(ReadNode(node), url.AbsoluteUri, list.Count));
        }
        foreach (var road in roads) yield return new("线路 " + road.Key, road.Value);
    }
}
