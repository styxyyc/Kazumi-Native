namespace Kazumi.Core;

public sealed record Show(int Id, string Title, string Original = "", string Image = "",
    string Summary = "", double Rating = 0, int Episodes = 0, string Date = "",
    string Banner = "", string[]? Tags = null, int Rank = 0, int Votes = 0, string Studio = "");
