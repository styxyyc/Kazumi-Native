namespace Kazumi.Core;

/// <summary>Page destinations in DIPs, excluding matching leading and trailing shelf insets.</summary>
public readonly record struct ShelfPage(double? Previous, double? Next)
{
    public static ShelfPage Measure(double contentWidth, double viewport, double offset, double itemWidth, double spacing)
    {
        const double tolerance = 1;
        double pitch = itemWidth + spacing;
        double end = contentWidth - viewport;
        if (!(itemWidth > tolerance && spacing >= 0 && viewport > 0 && end > tolerance)
            || !double.IsFinite(pitch) || !double.IsFinite(viewport) || !double.IsFinite(end) || !double.IsFinite(offset))
            return default;

        // N whole cards need N - 1 gaps. The final page may be shorter than this stride.
        double stride = Math.Max(1, Math.Floor((viewport + spacing) / pitch + 1e-9)) * pitch;
        double current = Math.Clamp(offset, 0, end);
        double back = (Math.Ceiling((current - tolerance) / stride) - 1) * stride;
        double forward = (Math.Floor((current + tolerance) / stride) + 1) * stride;
        return new(current <= tolerance ? null : back <= tolerance ? 0 : back,
                   current >= end - tolerance ? null : forward >= end - tolerance ? end : forward);
    }
}
