namespace Kazumi.Core;

public sealed record Show(int Id, string Title, string Original = "", string Image = "",
    string Summary = "", double Rating = 0, int Episodes = 0, string Date = "",
    string Banner = "", string[]? Tags = null);
