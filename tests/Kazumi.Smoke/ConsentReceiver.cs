using System.Net;
using System.Net.Http;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using Kazumi;
using Kazumi.Core;
using LibVLCSharp.Shared;

internal sealed class ConsentReceiver : HttpMessageHandler
{
    private const string Description = """
        <root><device>
          <deviceType>urn:schemas-upnp-org:device:MediaRenderer:1</deviceType><friendlyName>客厅电视</friendlyName>
          <serviceList><service>
            <serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType><controlURL>/av</controlURL>
          </service></serviceList>
        </device></root>
        """;
    private const string Endpoint = "http://192.168.1.20:1400/device.xml";
    private int calls;
    protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
    {
        calls++;
        if (request.Method != HttpMethod.Get || request.RequestUri?.AbsoluteUri != Endpoint)
            throw new Exception("Sent playback before consent");
        return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(Description) });
    }

    public async Task Check(PlayerWindow player, Action<Button> click, Action<string> choose, Action<FrameworkElement, string> capture)
    {
        static IEnumerable<DependencyObject> Tree(DependencyObject parent)
        {
            yield return parent;
            for (int i = 0; i < VisualTreeHelper.GetChildrenCount(parent); i++)
                foreach (var child in Tree(VisualTreeHelper.GetChild(parent, i))) yield return child;
        }
        T? Find<T>(string label) where T : UIElement => Tree(player.Overlay).OfType<T>()
            .LastOrDefault(node => node.IsVisible && node.IsEnabled && AutomationProperties.GetName(node) == label);
        async Task Press(string label)
        {
            for (int i = 0; i < 60 && Find<Button>(label) == null; i++) await Task.Delay(40);
            click(Find<Button>(label) ?? throw new Exception("Missing casting control: " + label));
        }
        click(player.MoreButton);
        choose("共享与外部播放");
        choose("DLNA 投屏");
        await Task.Delay(100);
        var address = Find<TextBox>("设备描述网址") ?? throw new Exception("No receiver field");
        address.Text = Endpoint;
        if (calls != 0) throw new Exception("Contacted receiver without checking");
        await Press("检查设备");
        await Press("开始投屏");
        await Task.Delay(150);
        if (calls != 1 || Find<Button>("有权分享，开始投屏") == null)
            throw new Exception("No explicit local consent");
        capture(player.Overlay, "cast-confirm");
        await Press("取消");
        await Press("关闭");
        if (calls != 1 || player.CurrentPlayer?.State != VLCState.Paused)
            throw new Exception("Cancelled local casting changed playback or sent a request");
        Console.WriteLine("WPF local casting: synthetic identification, explicit consent and cancellation without handoff passed.");
    }
}
