namespace Kazumi.Core;

public static class BuildInfo
{
    public static string Version => typeof(BuildInfo).Assembly.GetName().Version!.ToString(3);
    public static string UserAgent => $"styxyyc-Kazumi-Windows/{Version} (https://github.com/styxyyc/Kazumi-Native)";
}
