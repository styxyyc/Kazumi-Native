#pragma once
#include <windows.h>
#include <gdiplus.h>
#include <shlwapi.h>
#include <memory>
#include <string>

namespace kazumi {
// Match the system appearance and default accent from src/Kazumi/Design.cs.
// The installer does not load, parse, or create a user's playback library.
struct Palette {
    bool dark, contrast;
    COLORREF background, ink, muted, surface, field, line, accent, onAccent, danger;

    static Palette Load(int preview) {
        HIGHCONTRASTW hc{ sizeof(HIGHCONTRASTW), 0, nullptr };
        if (SystemParametersInfoW(SPI_GETHIGHCONTRAST, sizeof(hc), &hc, 0) &&
            (hc.dwFlags & HCF_HIGHCONTRASTON)) {
            return {false, true, GetSysColor(COLOR_WINDOW), GetSysColor(COLOR_WINDOWTEXT),
                GetSysColor(COLOR_WINDOWTEXT), GetSysColor(COLOR_WINDOW), GetSysColor(COLOR_WINDOW),
                GetSysColor(COLOR_WINDOWTEXT), GetSysColor(COLOR_HIGHLIGHT), GetSysColor(COLOR_HIGHLIGHTTEXT),
                GetSysColor(COLOR_WINDOWTEXT)};
        }
        DWORD light = 1, size = sizeof(light);
        RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
            L"AppsUseLightTheme", RRF_RT_REG_DWORD, nullptr, &light, &size);
        if (preview == 1 || (!preview && !light))
            return {true, false, RGB(36,37,39), RGB(240,240,241), RGB(187,188,191), RGB(48,49,51),
                RGB(56,57,60), RGB(77,78,81), RGB(83,216,235), RGB(16,20,22), RGB(255,134,125)};
        return {false, false, RGB(255,255,255), RGB(32,33,35), RGB(96,98,103), RGB(247,247,248),
            RGB(241,241,243), RGB(224,224,227), RGB(0,107,128), RGB(255,255,255), RGB(176,46,42)};
    }
};

inline COLORREF Blend(COLORREF bg, COLORREF fg, int amount) {
    auto mix = [amount](int a,int b) { return (a * (100 - amount) + b * amount) / 100; };
    return RGB(mix(GetRValue(bg),GetRValue(fg)), mix(GetGValue(bg),GetGValue(fg)), mix(GetBValue(bg),GetBValue(fg)));
}

inline Gdiplus::Color ColorOf(COLORREF c) {
    return Gdiplus::Color(GetRValue(c), GetGValue(c), GetBValue(c));
}

inline void Rounded(Gdiplus::Graphics& g, int x, int y, int width, int height, int radius,
                    COLORREF background, COLORREF edge = CLR_INVALID, int stroke = 1) {
    if (width <= 0 || height <= 0) return;
    const int diameter = (std::min)({2 * radius, width, height});
    Gdiplus::GraphicsPath shape;
    shape.AddArc(x, y, diameter, diameter, 180, 90);
    shape.AddArc(x + width - diameter, y, diameter, diameter, 270, 90);
    shape.AddArc(x + width - diameter, y + height - diameter, diameter, diameter, 0, 90);
    shape.AddArc(x, y + height - diameter, diameter, diameter, 90, 90);
    shape.CloseFigure();
    Gdiplus::SolidBrush fill(ColorOf(background));
    g.FillPath(&fill, &shape);
    if (edge != CLR_INVALID) {
        Gdiplus::Pen border(ColorOf(edge), static_cast<float>(stroke));
        g.DrawPath(&border, &shape);
    }
}

struct Artwork {
    IStream* stream = nullptr;
    std::unique_ptr<Gdiplus::Image> bitmap;
    void Reset() {
        bitmap.reset();
        if (stream) stream->Release();
        stream = nullptr;
    }
    ~Artwork() { Reset(); }
    void Load(HINSTANCE module, bool dark) {
        Reset();
        HRSRC resource = FindResourceW(module, MAKEINTRESOURCEW(dark ? 103 : 102), RT_RCDATA);
        if (!resource) return;
        const auto bytes = static_cast<BYTE*>(LockResource(LoadResource(module, resource)));
        if (!bytes) return;
        stream = SHCreateMemStream(bytes, SizeofResource(module, resource));
        if (stream) bitmap.reset(Gdiplus::Image::FromStream(stream));
        if (bitmap && bitmap->GetLastStatus() != Gdiplus::Ok) bitmap.reset();
    }
};
}
