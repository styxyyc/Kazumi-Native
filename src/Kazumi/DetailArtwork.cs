using System.ComponentModel;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private const string TmdbKey = "TMDB";
    private CancellationTokenSource? artworkWork;
    private SeasonStills? detailStills;
    private bool artworkAttempted;
    private string? artworkError;

    private static bool TmdbFailure(Exception error) => error is HttpRequestException or OperationCanceledException
        or JsonException or Win32Exception or IOException or InvalidDataException or ArgumentException or UnauthorizedAccessException;

    private static string TmdbMessage(Exception error) => error switch
    {
        Win32Exception or IOException or UnauthorizedAccessException => "无法读写 Windows 凭据，请检查本机账户。",
        HttpRequestException { StatusCode: System.Net.HttpStatusCode.Unauthorized } or ArgumentException =>
            "读取令牌无效，请重新验证。",
        HttpRequestException { StatusCode: System.Net.HttpStatusCode.NotFound } => "未找到这个剧集或季，请核对编号。",
        HttpRequestException { StatusCode: System.Net.HttpStatusCode.TooManyRequests } => "请求频繁，请稍后重试。",
        InvalidDataException => error.Message,
        _ => "暂时无法读取 TMDB 资料，请稍后重试。"
    };

    private static TmdbArtwork TmdbClient() =>
        new(WindowsCredentialStore.Get(TmdbKey) ?? throw new InvalidDataException("请在本机验证 TMDB 读取令牌。"));

    private void ResetDetailArtwork()
    {
        artworkWork?.Cancel();
        artworkWork = null;
        artworkAttempted = false;
        artworkError = null;
        detailStills = null;
    }

    private async void LoadDetailArtwork(Entry entry)
    {
        var show = TmdbArtwork.PublicTitle(entry);
        if (show.Id <= 0 || !library.Online || !library.TmdbEnabled || artworkAttempted) return;
        var link = library.TmdbLinks.GetValueOrDefault(show.Id);
        if (link == null && (show.Date is not { Length: >= 4 } || string.IsNullOrWhiteSpace(show.Title))) return;
        using var work = CancellationTokenSource.CreateLinkedTokenSource(network.Token);
        artworkWork = work;
        artworkAttempted = true;
        await Task.Yield();
        try
        {
            work.Token.ThrowIfCancellationRequested();
            var stills = await TmdbClient().StillsAsync(show, link, work.Token);
            if (work.IsCancellationRequested || details != entry || entry.Show.Id != show.Id || !library.Online) return;
            detailStills = stills;
            if (stills?.Images.Count is not > 0) return;
        }
        catch (Exception error) when (TmdbFailure(error))
        {
            if (work.IsCancellationRequested)
            {
                if (artworkWork != work || network.IsCancellationRequested || !IsLoaded) return;
                artworkAttempted = false;
            }
            else { artworkError = TmdbMessage(error); return; }
        }
        finally
        {
            if (artworkWork == work) artworkWork = null;
        }
        Refresh();
    }

    private static int ArtworkNumber(Entry entry, int number) =>
        entry.Private && entry.Show.Id > 0 ? entry.CatalogStart + number - 1 : number;

    private async void LoadEpisodeStill(Entry entry, int number, Border tile, TextBlock? ordinal = null, bool selected = false)
    {
        var episode = entry.Find(number);
        string? path = episode?.Sources.FirstOrDefault(x => !x.Online)?.Address;
        string? url = detailStills?.Images.GetValueOrDefault(ArtworkNumber(entry, number));
        if (path == null && url == null) return;
        // The row or sheet has not been attached to the tree yet. Wait past WPF's Loaded pass.
        await System.Windows.Threading.Dispatcher.Yield(System.Windows.Threading.DispatcherPriority.Background);
        if (detailOwner != entry || !tile.IsLoaded) return;
        BitmapSource? frame = path == null ? null : await LocalThumbnail.LoadAsync(path);
        if (frame == null && url != null && library.Online && library.TmdbEnabled && tile.IsLoaded)
            frame = await art.GetAsync(url, ordinal == null ? 600 : 240);
        if (frame == null || detailOwner != entry || !tile.IsLoaded) return;
        tile.Background = new ImageBrush(frame) { Stretch = Stretch.UniformToFill };
        tile.Visibility = Visibility.Visible;
        if (ordinal == null) return;
        if (tile.Parent is Grid badge) badge.Width = 89;
        tile.CornerRadius = new(8);
        tile.Child = null;
        if (selected)
        {
            tile.BorderThickness = new(2);
            tile.BorderBrush = Ink(Amber);
        }
        ordinal.Foreground = Ink("#FFFFFF");
        ordinal.FontSize = 11;
        tile.Child = new Border
        {
            Child = ordinal, Background = Ink("#B508090E"), CornerRadius = new(5),
            Padding = new(5, 1, 5, 1), VerticalAlignment = VerticalAlignment.Top, HorizontalAlignment = HorizontalAlignment.Left
        }.Gap(4, 4);
    }

    private void EditSeason(Entry entry)
    {
        if (!library.TmdbEnabled || entry.Show.Id <= 0) { OpenTmdbSettings(); return; }
        var ct = ShowSheet("分集剧照");
        var show = TmdbArtwork.PublicTitle(entry);
        var manual = library.TmdbLinks.GetValueOrDefault(show.Id);
        var current = detailOwner == entry ? detailStills : null;
        var source = manual ?? current?.Source;
        Dialog.Children.Add(Para(entry.Show.Title, 16, Pale).Gap(b: 7));
        string summary = artworkError ?? (!library.Online ? "请先在设置中打开在线资料。" :
            artworkWork != null ? "正在匹配剧照…" : current?.Images.Count > 0
                ? $"{(manual == null ? "自动" : "手动")}匹配   ·   第 {current.Source.Season} 季   ·   {current.Images.Count} 张剧照"
                : "未匹配到剧照，可以指定 TMDB 剧集与季号。");
        Dialog.Children.Add(Para(summary, 13).Gap(b: 8));
        if (source?.IsValid() == true)
            Dialog.Children.Add(DetailLink("link", "在 TMDB 核对", () =>
                OpenDetailPage($"https://www.themoviedb.org/tv/{source.Series}/season/{source.Season}")).Gap(b: 6));

        var series = Field("TMDB 剧集 ID", source?.Series.ToString() ?? "", focus: true);
        var season = Field("季号", (source?.Season ?? 1).ToString());
        var offset = Field("集数偏移", (source?.Offset ?? 0).ToString());
        series.MaxLength = 9;
        season.MaxLength = 4;
        offset.MaxLength = 5;
        Dialog.Children.Add(Para("例如 Bangumi 第 1 集对应 TMDB 第 13 集，请填 12。偏移只影响剧照，播放和进度保持原编号。", 12));
        var message = Para("", 13, Amber);
        Dialog.Children.Add(message.Gap(t: 6));
        var apply = Pill("验证并保存", "check", null, true);
        apply.IsEnabled = library.Online;
        apply.Click += async (_, _) =>
        {
            if (!int.TryParse(series.Text.Trim(), out int id) || !int.TryParse(season.Text.Trim(), out int n) ||
                !int.TryParse(offset.Text.Trim(), out int delta) || !new TmdbSeason(id, n, delta).IsValid())
            {
                message.Text = "请填写有效剧集 ID、季号（0 至 9999）和偏移（−5000 至 5000）。";
                return;
            }
            if (!library.Online || !library.TmdbEnabled) { message.Text = "请先启用在线资料和 TMDB 剧照。"; return; }
            apply.IsEnabled = series.IsEnabled = season.IsEnabled = offset.IsEnabled = false;
            message.Text = "正在核对剧照…";
            using var work = CancellationTokenSource.CreateLinkedTokenSource(ct, network.Token);
            try
            {
                var result = await TmdbClient().StillsAsync(show, new(id, n, delta), work.Token);
                if (work.IsCancellationRequested || entry.Show.Id != show.Id || !library.Online || !library.TmdbEnabled) return;
                var directory = CatalogEpisode.DirectoryFor(entry, detailOwner == entry ? detailCatalog : []);
                if (result == null || result.Images.Count == 0 || directory.Count > 0 &&
                    !directory.Any(x => result.Images.ContainsKey(ArtworkNumber(entry, x.Number))))
                {
                    message.Text = "对应集数没有可用剧照，请核对季号和偏移。";
                    return;
                }
                library.TmdbLinks[show.Id] = result.Source;
                if (detailOwner == entry)
                {
                    ResetDetailArtwork();
                    detailStills = result;
                    artworkAttempted = true;
                }
                Save();
                Dismiss();
                Refresh();
                Notify("已更新分集剧照");
            }
            catch (Exception error) when (TmdbFailure(error))
            { if (!ct.IsCancellationRequested) message.Text = TmdbMessage(error); }
            finally
            {
                series.IsEnabled = season.IsEnabled = offset.IsEnabled = true;
                apply.IsEnabled = library.Online;
            }
        };
        var reset = Pill("恢复自动匹配", null, () =>
        {
            library.TmdbLinks.Remove(show.Id);
            ResetDetailArtwork();
            Save();
            Dismiss();
            Refresh();
        });
        Dialog.Children.Add(Row(apply, reset.Gap(l: 10)).Gap(t: 12));
        Dialog.Children.Add(DetailLink("setup", "TMDB 剧照设置", OpenTmdbSettings).Gap(t: 12));
    }
}
