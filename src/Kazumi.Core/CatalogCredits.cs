using System.Text.Json;

namespace Kazumi.Core;

public sealed record CatalogCredit(int Id, string Name, string Job, string Image);
public sealed record RelatedTitle(Show Show, string Relation);

public sealed partial class Catalog
{
    private static string ReadStudio(JsonElement item)
    {
        var info = Field(item, "infobox");
        if (info.ValueKind != JsonValueKind.Array) return "";
        foreach (string key in new[] { "动画制作", "アニメーション制作", "制作公司", "制作" })
        {
            var names = new List<string>();
            foreach (var field in info.EnumerateArray().Where(x => Text(x, "key") == key))
            {
                var value = Field(field, "value");
                if (value.ValueKind == JsonValueKind.Array)
                    foreach (var name in value.EnumerateArray())
                        names.Add(name.ValueKind == JsonValueKind.String ? name.GetString()!.Trim() : Text(name, "v"));
                else names.Add(Text(field, "value"));
            }
            var result = string.Join("、", names.Where(s => s.Length > 0).Distinct().Take(6));
            if (result.Length > 0) return result;
        }
        return "";
    }

    public Task<List<CatalogCredit>> CreditsAsync(int id, bool staff, CancellationToken ct = default)
    {
        ArgumentOutOfRangeException.ThrowIfNegativeOrZero(id);
        string group = staff ? "persons" : "characters";
        return ReadAsync($"{group}-{id}", TimeSpan.FromHours(12),
            new(HttpMethod.Get, $"v0/subjects/{id}/{group}"), root => ReadCredits(root, staff), ct);
    }

    public Task<List<RelatedTitle>> RelatedAsync(int id, CancellationToken ct = default)
    {
        ArgumentOutOfRangeException.ThrowIfNegativeOrZero(id);
        return ReadAsync($"related-{id}", TimeSpan.FromHours(12),
            new(HttpMethod.Get, $"v0/subjects/{id}/subjects"), root => ReadRelated(root, id), ct);
    }

    private static string CreditImage(string url)
    {
        if (!Uri.TryCreate(url, UriKind.Absolute, out var uri) || !uri.IsDefaultPort ||
            uri.Scheme is not ("http" or "https") || uri.UserInfo.Length != 0) return "";
        if (uri.IdnHost == "api.bgm.tv") return CatalogNetwork.IsPublicPicture(uri) ? uri.AbsoluteUri : "";
        if (uri.IdnHost is not ("lain.bgm.tv" or "lain.bangumi.tv")) return "";
        return "https://" + uri.IdnHost + uri.AbsolutePath;
    }

    internal static List<CatalogCredit> ReadCredits(JsonElement items, bool staff)
    {
        if (items.ValueKind != JsonValueKind.Array) throw new JsonException();
        var credits = new List<CatalogCredit>();
        foreach (var item in items.EnumerateArray().Take(1000))
        {
            int id = Number(item, "id");
            var name = Text(item, "name");
            if (id <= 0 || name.Length == 0 || Field(item, "nsfw").ValueKind == JsonValueKind.True) continue;
            string job = Text(item, "relation");
            if (!staff && Field(item, "actors") is { ValueKind: JsonValueKind.Array } actors)
            {
                var names = actors.EnumerateArray().Select(x => Text(x, "name"))
                    .Where(s => s.Length > 0).Distinct().Take(6);
                var voices = string.Join("、", names);
                if (voices.Length > 0) job = "配音 · " + voices;
            }
            var images = Field(item, "images");
            var image = CreditImage(Text(images, "medium"));
            if (image.Length == 0) image = CreditImage(Text(images, "small"));
            credits.Add(new(id, name, job, image));
        }
        return credits.GroupBy(x => x.Id).Select(group => group.First() with
        {
            Job = string.Join("、", group.Select(c => c.Job).Where(s => s.Length > 0).Distinct().Take(8))
        }).Take(200).ToList();
    }

    internal static List<RelatedTitle> ReadRelated(JsonElement items, int id)
    {
        if (items.ValueKind != JsonValueKind.Array) throw new JsonException();
        var result = new List<RelatedTitle>();
        foreach (var item in items.EnumerateArray().Take(500))
        {
            if (ReadShow(item) is not { } show || show.Id == id) continue;
            result.Add(new(show with { Image = CreditImage(show.Image) }, Text(item, "relation")));
        }
        return result.DistinctBy(x => x.Show.Id).Take(100).ToList();
    }
}
