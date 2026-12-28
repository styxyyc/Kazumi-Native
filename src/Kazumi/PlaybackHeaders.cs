using LibVLCSharp.Shared;

namespace Kazumi;

/// <summary>Only explicit, public rule metadata travels with playback. Never copy cookies or browser credentials.</summary>
internal readonly record struct PlaybackHeaders(string? UserAgent, string? Referer)
{
    internal static PlaybackHeaders From(RuleClient? rule)
    {
        if (rule == null) return default;
        string agent = rule.UserAgent;
        if (agent.Length == 0 || agent.Any(c => c is < ' ' or > '~')) agent = BuildInfo.UserAgent;
        string? referer = RuleClient.PublicHttps(rule.Referer, out var uri) && uri.Query.Length == 0
            ? uri.AbsoluteUri : null;
        return new(agent, referer);
    }

    internal HttpRequestMessage Get(Uri target)
    {
        var request = new HttpRequestMessage(HttpMethod.Get, target);
        request.Headers.TryAddWithoutValidation("User-Agent", UserAgent ?? BuildInfo.UserAgent);
        if (Referer != null) request.Headers.Referrer = new Uri(Referer);
        return request;
    }

    internal void Apply(Media media, int maxHeight, bool highest)
    {
        if (maxHeight > 0) media.AddOption($":adaptive-maxheight={maxHeight}");
        else if (highest) media.AddOption(":adaptive-logic=highest");
        if (UserAgent != null) media.AddOption(":http-user-agent=" + UserAgent);
        if (Referer != null) media.AddOption(":http-referrer=" + Referer);
    }
}
