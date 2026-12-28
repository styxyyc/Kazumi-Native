#include "Destination.h"
#include <algorithm>
#include <atomic>
#include <commctrl.h>
#include <dwmapi.h>
#include <shobjidl.h>
#include <thread>
#include <stdexcept>
#include <windowsx.h>
#include "Appearance.h"

extern "C" IMAGE_DOS_HEADER __ImageBase;

namespace kazumi {
namespace {
constexpr UINT Finish = WM_APP + 1, Progress = WM_APP + 2;
constexpr int PathId = 101, BrowseId = 102, ResetId = 103, ActionId = 104, CancelId = 105;
constexpr int CloseId = 106, MinimizeId = 107, InfoId = 108, TitleId = 109;
constexpr int HeadingId = 110, DetailId = 111, FooterId = 112;
constexpr wchar_t ClassName[] = L"Kazumi.Native.Setup";
constexpr int Width = 596, Height = 322;
const auto module = reinterpret_cast<HINSTANCE>(&__ImageBase);

enum class Page { Choose, Working, Done, Stopped };

wstring Text(HWND edit) {
    wstring buffer(static_cast<size_t>(GetWindowTextLengthW(edit)) + 1, 0);
    int length = GetWindowTextW(edit, buffer.data(), static_cast<int>(buffer.size()));
    buffer.resize(length);
    return buffer;
}

wstring Size(unsigned long long bytes) {
    const auto mb = (bytes + 1048575) / 1048576;
    if (mb < 1024) return std::to_wstring(mb) + L" MB";
    wchar_t text[40]{};
    swprintf_s(text, L"%.1f GB", static_cast<double>(bytes) / 1073741824.0);
    return text;
}

struct Wizard {
    explicit Wizard(MSIHANDLE session) : setup(session) {
        if (!setup.testRoot.empty()) {
            auto mode = Property(session, L"KAZUMITESTTHEME");
            preview = mode == L"Dark" ? 1 : mode == L"Light" ? 2 : 0;
        }
    }

    Setup setup;
    int preview = 0;
    HANDLE confirmed = nullptr;
    std::thread worker;
    std::atomic_bool aborted{false};
    std::atomic<HWND> target{nullptr};
    bool accepted = false;
    wstring destination;
    // The installer calls the three exports serially. Only the UI thread
    // manipulates windows. Exchange the chosen folder via the event above.
    int outcome = 0, percent = -1;
    long long total = 0, ticks = 0, step = 0;
    bool backwards = false, preparing = true;
    wstring error;
    Page page = Page::Choose;
    HWND window{}, title{}, info{}, heading{}, path{}, browse{}, reset{}, detail{}, footer{};
    HWND action{}, cancel{}, close{}, minimize{};
    HFONT regular{}, detailFont{}, bold{}, display{};
    HBRUSH backdrop{}, field{};
    HICON icon{};
    Palette colors{};
    Artwork logo;
    int dpi = 96, shown = 0;
    bool warning = false, initialized = false, keyboard = false, drawEdge = false;

    int Px(int units) const { return MulDiv(units, dpi, 96); }

    void ReleaseStyles() {
        for (auto object : {regular,detailFont,bold,display}) if (object) DeleteObject(object);
        if (backdrop) DeleteObject(backdrop);
        if (field) DeleteObject(field);
    }

    void Style() {
        ReleaseStyles();
        colors = Palette::Load(preview);
        BOOL dark = colors.dark;
        DwmSetWindowAttribute(window, 20, &dark, sizeof(dark));
        // System-managed outer corners on Windows 11. Windows 10 ignores this.
        DWORD corners = 2;
        drawEdge = FAILED(DwmSetWindowAttribute(window, 33, &corners, sizeof(corners))) || colors.contrast;
        // Keep native non-client composition for a shadow around the custom caption.
        const MARGINS frame{1,1,1,1};
        DwmExtendFrameIntoClientArea(window,&frame);
        logo.Load(module, colors.dark);
        backdrop = CreateSolidBrush(colors.background);
        field = CreateSolidBrush(colors.field);
        auto font = [&](int size, int weight, const wchar_t* name) {
            return CreateFontW(-Px(size), 0, 0, 0, weight, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
                OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, DEFAULT_PITCH, name);
        };
        display = font(26, FW_SEMIBOLD, L"Segoe UI");
        regular = font(14, FW_NORMAL, L"Microsoft YaHei UI");
        detailFont = font(13, FW_NORMAL, L"Microsoft YaHei UI");
        bold = font(15, FW_BOLD, L"Microsoft YaHei UI");
        for (auto h : {path,browse,cancel,action}) SendMessageW(h, WM_SETFONT, reinterpret_cast<WPARAM>(regular), FALSE);
        for (auto h : {info,detail,footer,reset}) SendMessageW(h, WM_SETFONT, reinterpret_cast<WPARAM>(detailFont), FALSE);
        SendMessageW(heading, WM_SETFONT, reinterpret_cast<WPARAM>(bold), FALSE);
        SendMessageW(title, WM_SETFONT, reinterpret_cast<WPARAM>(display), FALSE);
    }

    void Position() {
        auto place = [this](HWND h, int x, int y, int w, int hgt) {
            SetWindowPos(h, nullptr, Px(x), Px(y), Px(w), Px(hgt), SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOCOPYBITS);
        };
        // Leave the outermost pixel available for the outline even at fractional DPI.
        const int inset = drawEdge ? 1 : 0;
        const UINT flags = SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOCOPYBITS;
        SetWindowPos(close,nullptr,Px(Width-43),inset,Px(Width)-Px(Width-43)-inset,Px(34)-inset,flags);
        SetWindowPos(minimize,nullptr,Px(Width-86),inset,Px(Width-43)-Px(Width-86),Px(34)-inset,flags);
        place(title,112,33,340,37);
        place(info,113,72,440,23);
        place(heading,32,119,425,26);
        place(reset,Width-104,117,76,28);
        int fieldWidth = setup.Upgrade() ? Width-64 : Width-160;
        place(path,73,165,fieldWidth-54,22);
        place(browse,Width-116,154,84,44);
        if (page == Page::Stopped) place(detail,33,158,Width-66,66);
        else place(detail,33,205,Width-66,24);
        place(footer,32,264,310,37);
        place(cancel,page == Page::Working ? Width-120 : Width-244,262,88,40);
        place(action,Width-146,262,114,40);
        InvalidateRect(window, nullptr, TRUE);
    }

    static LRESULT CALLBACK Hover(HWND h,UINT msg,WPARAM wp,LPARAM lp,UINT_PTR id,DWORD_PTR) {
        if (msg == WM_MOUSEMOVE && !GetPropW(h,L"KazumiHover")) {
            TRACKMOUSEEVENT track{sizeof(track),TME_LEAVE,h,0};
            TrackMouseEvent(&track);
            SetPropW(h,L"KazumiHover",reinterpret_cast<HANDLE>(1));
            InvalidateRect(h,nullptr,FALSE);
        }
        if (msg == WM_MOUSELEAVE || msg == WM_NCDESTROY) {
            RemovePropW(h,L"KazumiHover");
            if (msg == WM_NCDESTROY) RemoveWindowSubclass(h,Hover,id);
            else InvalidateRect(h,nullptr,FALSE);
        }
        if (msg == WM_SETCURSOR) {
            SetCursor(LoadCursorW(nullptr,IDC_HAND));
            return TRUE;
        }
        return DefSubclassProc(h,msg,wp,lp);
    }

    // A long destination should still show the drive and final folder. The
    // underlying edit always holds the complete value for copying and editing.
    static LRESULT CALLBACK EditProc(HWND h,UINT msg,WPARAM wp,LPARAM lp,UINT_PTR id,DWORD_PTR context) {
        auto view = reinterpret_cast<Wizard*>(context);
        if ((msg == WM_PAINT || msg == WM_PRINTCLIENT) && GetFocus() != h && view->initialized) {
            PAINTSTRUCT ps{};
            auto dc = msg == WM_PAINT ? BeginPaint(h,&ps) : reinterpret_cast<HDC>(wp);
            RECT area{};
            GetClientRect(h,&area);
            FillRect(dc,&area,view->field);
            auto old = SelectObject(dc,view->regular);
            SetTextColor(dc,view->colors.ink);
            SetBkMode(dc,TRANSPARENT);
            wchar_t text[1025]{};
            GetWindowTextW(h,text,static_cast<int>(std::size(text)));
            DrawTextW(dc,text,-1,&area,DT_VCENTER|DT_SINGLELINE|DT_NOPREFIX|DT_PATH_ELLIPSIS|DT_END_ELLIPSIS);
            SelectObject(dc,old);
            if (msg == WM_PAINT) EndPaint(h,&ps);
            return 0;
        }
        if (msg == WM_NCDESTROY) RemoveWindowSubclass(h,EditProc,id);
        auto result = DefSubclassProc(h,msg,wp,lp);
        if (msg == WM_KILLFOCUS || msg == WM_SETFOCUS || msg == WM_SETTEXT) InvalidateRect(h,nullptr,FALSE);
        return result;
    }

    void CreateControls() {
        auto child = [&](const wchar_t* cls,int id,const wchar_t* text,DWORD style) {
            HWND h = CreateWindowExW(0,cls,text,WS_CHILD|WS_VISIBLE|style,0,0,1,1,window,
                reinterpret_cast<HMENU>(static_cast<INT_PTR>(id)),module,nullptr);
            if (!h) throw std::runtime_error("control");
            return h;
        };
        auto label = [&](int id,const wchar_t* text) {
            return child(L"STATIC",id,text,SS_LEFT | SS_CENTERIMAGE | SS_NOPREFIX | SS_ENDELLIPSIS);
        };
        auto button = [&](int id,const wchar_t* text,bool tab = true) {
            HWND h = child(L"BUTTON",id,text,BS_OWNERDRAW|(tab ? WS_TABSTOP : 0));
            SetWindowSubclass(h,Hover,1,0);
            return h;
        };
        title = label(TitleId,L"Kazumi");
        info = label(InfoId,(L"Windows 预览版 " + setup.version + L"   ·   x64").c_str());
        heading = label(HeadingId,L"安装位置");
        path = child(L"EDIT",PathId,setup.initialPath.c_str(),WS_TABSTOP|ES_AUTOHSCROLL|(setup.Upgrade() ? ES_READONLY : 0));
        SetWindowSubclass(path,EditProc,1,reinterpret_cast<DWORD_PTR>(this));
        SendMessageW(path,EM_SETLIMITTEXT,1024,0);
        SendMessageW(path,EM_SETMARGINS,EC_LEFTMARGIN|EC_RIGHTMARGIN,0);
        browse = button(BrowseId,L"浏览…");
        reset = button(ResetId,L"恢复默认");
        detail = label(DetailId,L"");
        footer = label(FooterId,L"仅为当前用户安装");
        cancel = button(CancelId,L"取消");
        action = button(ActionId,setup.installed ? L"修复" : setup.Upgrade() ? L"更新" : L"安装");
        minimize = button(MinimizeId,L"最小化",false);
        close = button(CloseId,L"关闭",false);
        if (setup.Upgrade()) {
            SetWindowTextW(heading,setup.installed ? L"修复当前安装" : L"当前安装位置");
            SetWindowTextW(footer,setup.installed ? L"保留媒体库和个人设置" :
                (L"当前版本 " + setup.existingVersion + L"   ·   保留媒体库和设置").c_str());
            ShowWindow(browse,SW_HIDE);
        }
        initialized = true;
        Style();
        Position();
        Validate(false);
    }

    void Message(const wstring& content, bool problem = false) {
        warning = problem;
        SetWindowTextW(detail,content.c_str());
        InvalidateRect(window,nullptr,FALSE);
    }

    bool Validate(bool final) {
        if (!initialized || page != Page::Choose) return false;
        const auto value = TrimSlash(Text(path));
        ShowWindow(reset,!setup.Upgrade() && !Equal(value,setup.defaultPath) ? SW_SHOWNA : SW_HIDE);
        unsigned long long space;
        auto problem = setup.Check(value,space);
        if (problem.empty() && final && !setup.testRoot.empty() && !Inside(value, setup.testRoot))
            problem = L"测试包只能写入本次测试目录。";
        if (problem.empty() && final && setup.Upgrade() && setup.testRoot.empty() && AppRunning())
            problem = L"请退出正在运行的 Kazumi，然后重试。";
        if (!problem.empty()) {
            Message(problem, true);
            if (final && !setup.Upgrade()) SetFocus(path);
            return false;
        }
        if (setup.Upgrade()) Message(L"将沿用原目录。如需更换位置，请先卸载再安装。");
        else Message(L"需要 " + Size(setup.bytes) + L"     ·     " + value.substr(0,1) + L" 盘可用 " + Size(space));
        if (final) destination = value;
        return true;
    }

    void ChangePath(const wstring& folder) {
        SetWindowTextW(path,folder.c_str());
        SetFocus(path);
        SendMessageW(path,EM_SETSEL,folder.size(),static_cast<LPARAM>(folder.size()));
        SendMessageW(path,EM_SCROLLCARET,0,0);
        Validate(false);
    }

    void Browse() {
        IFileOpenDialog* chooser = nullptr;
        if (FAILED(CoCreateInstance(CLSID_FileOpenDialog,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&chooser)))) {
            Message(L"无法打开系统文件夹选择器，请直接输入路径。",true);
            return;
        }
        DWORD flags = 0;
        chooser->GetOptions(&flags);
        chooser->SetOptions(flags | FOS_PICKFOLDERS | FOS_FORCEFILESYSTEM | FOS_DONTADDTORECENT | FOS_PATHMUSTEXIST);
        chooser->SetTitle(L"选择 Kazumi 安装位置");
        chooser->SetOkButtonLabel(L"选择文件夹");
        auto start = TrimSlash(Text(path));
        if (start.size() >= 3 && start[1] == L':' && start[2] == L'\\') {
            while (start.size() > 3 && GetFileAttributesW(start.c_str()) == INVALID_FILE_ATTRIBUTES)
                start.resize((std::max)(size_t{3},start.find_last_of(L'\\')));
            IShellItem* initial = nullptr;
            if (SUCCEEDED(SHCreateItemFromParsingName(start.c_str(),nullptr,IID_PPV_ARGS(&initial)))) {
                chooser->SetFolder(initial);
                initial->Release();
            }
        }
        if (SUCCEEDED(chooser->Show(window))) {
            IShellItem* selection = nullptr;
            if (SUCCEEDED(chooser->GetResult(&selection))) {
                PWSTR filename = nullptr;
                if (SUCCEEDED(selection->GetDisplayName(SIGDN_FILESYSPATH,&filename))) {
                    auto folder = TrimSlash(filename);
                    CoTaskMemFree(filename);
                    // A drive or populated parent gets a dedicated subdirectory.
                    // An existing empty folder is already the user's exact choice.
                    bool append = folder.size() == 3 ||
                        (HasContent(folder) && !Equal(folder.substr(folder.find_last_of(L'\\') + 1),L"Kazumi Native")
                         && GetFileAttributesW((folder + L"\\Kazumi.exe").c_str()) == INVALID_FILE_ATTRIBUTES);
                    if (append) {
                        if (folder.back() != L'\\') folder += L"\\";
                        folder += L"Kazumi Native";
                    }
                    ChangePath(folder);
                }
                selection->Release();
            }
        }
        chooser->Release();
    }

    void DrawButton(const DRAWITEMSTRUCT& item) const {
        auto h = item.hwndItem;
        const bool primary = h == action;
        const bool caption = h == close || h == minimize;
        const bool hovered = GetPropW(h,L"KazumiHover") != nullptr;
        const bool focused = keyboard && GetFocus() == h;
        const bool down = (item.itemState & ODS_SELECTED) != 0;
        const bool disabled = (item.itemState & ODS_DISABLED) != 0;
        auto fg = primary ? colors.onAccent : h == reset ? colors.accent : colors.ink;
        auto bg = primary ? colors.accent : caption || h == reset ? colors.background : colors.field;
        if (disabled) fg = colors.muted;
        else if (h == close && (hovered || down)) {
            bg = RGB(197,43,38);
            fg = RGB(255,255,255);
        } else if (hovered || down) bg = Blend(bg,fg,down ? 16 : 7);
        HDC dc = item.hDC;
        RECT r = item.rcItem;
        int w = r.right, height = r.bottom;
        FillRect(dc,&r,backdrop);
        {
            Gdiplus::Graphics g(dc);
            g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
            if (caption) {
                Gdiplus::SolidBrush fill(ColorOf(bg));
                g.FillRectangle(&fill,0,0,w,height);
                const int cx = w/2, cy = height/2;
                int size = Px(5);
                Gdiplus::Pen pen(ColorOf(fg),dpi/96.f);
                if (h == close) {
                    g.DrawLine(&pen,cx-size,cy-size,cx+size,cy+size);
                    g.DrawLine(&pen,cx+size,cy-size,cx-size,cy+size);
                } else g.DrawLine(&pen,cx-size,cy,cx+size,cy);
            } else {
                auto outline = colors.contrast || focused ? (primary ? colors.onAccent : colors.accent) : CLR_INVALID;
                Rounded(g,1,1,w-2,height-2,Px(h == browse || h == reset ? 10 : 19),bg,outline);
                if (primary && focused) {
                    const int inset = Px(3);
                    Rounded(g,inset,inset,w-2*inset,height-2*inset,Px(17),bg,fg);
                }
            }
        }
        if (caption) return;
        auto old = SelectObject(dc,h == reset ? detailFont : regular);
        SetTextColor(dc,fg);
        SetBkMode(dc,TRANSPARENT);
        const auto label = Text(h);
        DrawTextW(dc,label.c_str(),-1,&r,DT_CENTER|DT_VCENTER|DT_SINGLELINE|DT_NOPREFIX);
        SelectObject(dc,old);
    }

    void Paint(HDC dc) const {
        RECT area{};
        GetClientRect(window,&area);
        FillRect(dc,&area,backdrop);
        if (drawEdge) {
            // FrameRect clears alpha. DWM would then mix the extended pixel
            // with the desktop, losing the light edge or tinting the dark one.
            BITMAPINFO edgeBitmap{};
            auto& header = edgeBitmap.bmiHeader;
            header.biSize = sizeof(header);
            header.biWidth = header.biHeight = 1;
            header.biPlanes = 1;
            header.biBitCount = 32;
            header.biCompression = BI_RGB;
            const DWORD pixel = 0xff000000u | RGB(GetBValue(colors.line),GetGValue(colors.line),GetRValue(colors.line));
            auto line = [&](int x,int y,int w,int h) {
                StretchDIBits(dc,x,y,w,h,0,0,1,1,&pixel,&edgeBitmap,DIB_RGB_COLORS,SRCCOPY);
            };
            line(0,0,area.right,1);
            line(0,area.bottom-1,area.right,1);
            line(0,0,1,area.bottom);
            line(area.right-1,0,1,area.bottom);
        }
        Gdiplus::Graphics g(dc);
        g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
        g.SetInterpolationMode(Gdiplus::InterpolationModeHighQualityBicubic);
        if (logo.bitmap)
            g.DrawImage(logo.bitmap.get(),Px(26),Px(27),Px(76),Px(76));
        Gdiplus::Pen hairline(ColorOf(colors.line));
        g.DrawLine(&hairline,Px(32),Px(243),Px(Width-32),Px(243));
        if (page == Page::Choose) {
            const auto border = warning ? colors.danger : GetFocus()==path ? colors.accent : colors.line;
            Rounded(g,Px(32),Px(155),Px(setup.Upgrade() ? Width-64 : Width-160),Px(42),Px(10),
                colors.field,border,GetFocus()==path ? Px(1) : 1);
            // Match the small outline folder in the media library.
            const Gdiplus::Point points[] = {
                { Px(47),Px(183) }, { Px(47),Px(169) }, { Px(54),Px(169) },
                { Px(57),Px(172) }, { Px(64),Px(172) }, { Px(64),Px(183) }, { Px(47),Px(183) }
            };
            Gdiplus::Pen pen(ColorOf(colors.muted),1.35f*dpi/96.f);
            pen.SetLineJoin(Gdiplus::LineJoinRound);
            g.DrawLines(&pen,points,static_cast<int>(std::size(points)));
            g.DrawLine(&pen,Px(47),Px(175),Px(64),Px(175));
        } else if (page == Page::Working || page == Page::Done) {
            int w = Px(Width-64);
            Rounded(g,Px(32),Px(171),w,Px(8),Px(4),colors.field);
            if (shown > 0) Rounded(g,Px(32),Px(171),MulDiv(w,shown,100),Px(8),Px(4),colors.accent);
        }
    }

    void RenderPercent(int next) {
        if (page != Page::Working || aborted || next <= shown) return;
        shown = next;
        Message(L"已完成 " + std::to_wstring(shown) + L"%");
    }

    void Start() {
        if (!Validate(true)) return;
        page = Page::Working;
        KillTimer(window,1);
        for (auto h : {path,browse,reset,action}) ShowWindow(h,SW_HIDE);
        SetWindowTextW(heading,setup.installed ? L"正在修复 Kazumi" :
            setup.Upgrade() ? L"正在更新 Kazumi" : L"正在安装 Kazumi");
        SetWindowTextW(footer,L"");
        Message(L"正在准备安装文件…");
        SetFocus(window);
        Position();
        UpdateWindow(window);
        accepted = true;
        SetEvent(confirmed);
    }

    void End(bool success) {
        page = success ? Page::Done : Page::Stopped;
        shown = success ? 100 : 0;
        EnableWindow(close,TRUE);
        EnableWindow(cancel,TRUE);
        SetWindowTextW(heading,success ? (setup.installed ? L"修复完成" : setup.Upgrade() ? L"更新完成" : L"安装完成") :
            aborted ? L"安装已取消" : L"未能完成安装");
        Message(success ? L"可以从开始菜单打开 Kazumi。" :
            aborted ? L"安装已停止。你的媒体库和设置会保留。" :
            error.empty() ? L"请退出 Kazumi，检查文件夹权限和磁盘空间后重试。" : error, !success && !aborted);
        if (!success) SetWindowLongPtrW(detail,GWL_STYLE,GetWindowLongPtrW(detail,GWL_STYLE) & ~SS_CENTERIMAGE);
        SetWindowTextW(cancel,L"完成");
        SetWindowTextW(action,success ? L"打开 Kazumi" : L"关闭");
        if (!success) ShowWindow(cancel,SW_HIDE);
        ShowWindow(action,SW_SHOWNA);
        Position();
        SetFocus(success ? cancel : action);
        RedrawWindow(window,nullptr,nullptr,RDW_INVALIDATE|RDW_ALLCHILDREN|RDW_ERASE|RDW_UPDATENOW);
    }

    void Dismiss() {
        if (page != Page::Working) {
            DestroyWindow(window);
        } else if (!aborted.exchange(true)) {
            EnableWindow(cancel,FALSE);
            EnableWindow(close,FALSE);
            SetWindowTextW(heading,L"正在取消安装");
            Message(L"正在等待 Windows 完成回滚…");
        }
    }

    void Launch() {
        if (!setup.testRoot.empty()) { DestroyWindow(window); return; }
        STARTUPINFOW si{};
        si.cb = sizeof(si);
        PROCESS_INFORMATION process{};
        wstring app = destination + L"\\Kazumi.exe";
        if (!CreateProcessW(app.c_str(),nullptr,nullptr,nullptr,FALSE,0,nullptr,destination.c_str(),&si,&process)) {
            Message(L"启动失败，请稍后从开始菜单打开 Kazumi。",true);
            return;
        }
        CloseHandle(process.hThread);
        CloseHandle(process.hProcess);
        DestroyWindow(window);
    }

    void Command(int id, int code) {
        if (id == PathId) {
            if (code == EN_CHANGE && initialized) SetTimer(window,1,200,nullptr);
            if (code == EN_SETFOCUS || code == EN_KILLFOCUS) InvalidateRect(window,nullptr,FALSE);
            return;
        }
        if (code != BN_CLICKED) return;
        if (id == CancelId || id == CloseId || id == IDCANCEL) Dismiss();
        else if (id == MinimizeId) ShowWindow(window,SW_MINIMIZE);
        else if (id == ActionId || id == IDOK) {
            if (page == Page::Choose) Start();
            else if (page == Page::Done) Launch();
            else if (page == Page::Stopped) Dismiss();
        } else if (page == Page::Choose && !setup.Upgrade()) {
            if (id == BrowseId) Browse();
            if (id == ResetId) ChangePath(setup.defaultPath);
        }
    }

    LRESULT Dispatch(UINT msg, WPARAM wp, LPARAM lp) {
        switch (msg) {
        case WM_NCCALCSIZE: return 0;
        case WM_NCHITTEST: {
            POINT point{GET_X_LPARAM(lp),GET_Y_LPARAM(lp)};
            ScreenToClient(window,&point);
            return point.y < Px(104) && !(point.x >= Px(Width-86) && point.y <= Px(34)) ? HTCAPTION : HTCLIENT;
        }
        case WM_DPICHANGED: {
            if (!initialized) break;
            dpi = HIWORD(wp);
            auto rect = reinterpret_cast<RECT*>(lp);
            SetWindowPos(window,nullptr,rect->left,rect->top,Px(Width),Px(Height),SWP_NOACTIVATE|SWP_NOZORDER);
            Style();
            Position();
            RedrawWindow(window,nullptr,nullptr,RDW_INVALIDATE|RDW_ALLCHILDREN|RDW_ERASE);
            return 0;
        }
        case WM_SETTINGCHANGE:
        case WM_DWMCOMPOSITIONCHANGED:
        case WM_THEMECHANGED:
            if (initialized) {
                Style();
                Position();
                RedrawWindow(window,nullptr,nullptr,RDW_INVALIDATE|RDW_ALLCHILDREN|RDW_ERASE);
            }
            return 0;
        case WM_CTLCOLORSTATIC:
        case WM_CTLCOLOREDIT: {
            auto h = reinterpret_cast<HWND>(lp);
            auto dc = reinterpret_cast<HDC>(wp);
            SetTextColor(dc,h == detail && warning ? colors.danger :
                h == detail || h == info || h == footer ? colors.muted : colors.ink);
            SetBkColor(dc,h == path ? colors.field : colors.background);
            return reinterpret_cast<LRESULT>(h == path ? field : backdrop);
        }
        case WM_COMMAND: Command(LOWORD(wp),HIWORD(wp)); return 0;
        case WM_TIMER:
            if (wp == 1) { KillTimer(window,1); Validate(false); }
            return 0;
        case WM_CLOSE: Dismiss(); return 0;
        case WM_ERASEBKGND: return TRUE;
        case WM_PAINT: {
            PAINTSTRUCT ps{};
            HDC dc = BeginPaint(window,&ps);
            if (initialized) Paint(dc);
            EndPaint(window,&ps);
            return 0;
        }
        case WM_PRINTCLIENT:
            if (initialized) Paint(reinterpret_cast<HDC>(wp));
            return 0;
        case WM_DRAWITEM:
            if (initialized) DrawButton(*reinterpret_cast<DRAWITEMSTRUCT*>(lp));
            return TRUE;
        case Progress: RenderPercent(static_cast<int>(wp)); return 0;
        case Finish: End(wp != 0); return 0;
        case WM_DESTROY:
            initialized = false;
            target = nullptr;
            PostQuitMessage(0);
            return 0;
        }
        return DefWindowProcW(window,msg,wp,lp);
    }

    static LRESULT CALLBACK WindowProc(HWND hwnd,UINT msg,WPARAM wp,LPARAM lp) {
        Wizard* view = reinterpret_cast<Wizard*>(GetWindowLongPtrW(hwnd,GWLP_USERDATA));
        if (msg == WM_NCCREATE) {
            view = static_cast<Wizard*>(reinterpret_cast<CREATESTRUCTW*>(lp)->lpCreateParams);
            view->window = hwnd;
            SetWindowLongPtrW(hwnd,GWLP_USERDATA,reinterpret_cast<LONG_PTR>(view));
        }
        if (!view) return DefWindowProcW(hwnd,msg,wp,lp);
        try { return view->Dispatch(msg,wp,lp); }
        catch (...) {
            view->aborted = true;
            PostMessageW(hwnd,WM_CLOSE,0,0);
            return 0;
        }
    }

    bool Key(const MSG& msg) {
        if (msg.message != WM_KEYDOWN) return false;
        if (msg.wParam == VK_ESCAPE) Dismiss();
        else if (msg.wParam == VK_TAB) {
            keyboard = true;
            auto h = GetNextDlgTabItem(window,GetFocus(),GetKeyState(VK_SHIFT)<0);
            if (h) SetFocus(h);
        } else if (msg.wParam == VK_RETURN) {
            auto h = GetFocus();
            if (h && h != path && h != window && IsWindowVisible(h)) SendMessageW(h,BM_CLICK,0,0);
            else if (page == Page::Choose) Start();
        } else if (msg.wParam == 'A' && GetKeyState(VK_CONTROL)<0 && GetFocus()==path)
            SendMessageW(path,EM_SETSEL,0,-1);
        else return false;
        return true;
    }

    void Run() {
        CoInitializeEx(nullptr,COINIT_APARTMENTTHREADED|COINIT_DISABLE_OLE1DDE);
        SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
        Gdiplus::GdiplusStartupInput input;
        ULONG_PTR token = 0;
        Gdiplus::GdiplusStartup(&token,&input,nullptr);
        try {
            INITCOMMONCONTROLSEX cc{sizeof(cc),ICC_STANDARD_CLASSES};
            InitCommonControlsEx(&cc);
            icon = LoadIconW(module,MAKEINTRESOURCEW(101));
            WNDCLASSEXW cls{};
            cls.cbSize = sizeof(cls);
            cls.lpfnWndProc = WindowProc;
            cls.hInstance = module;
            cls.hIcon = icon;
            cls.hCursor = LoadCursorW(nullptr,IDC_ARROW);
            cls.lpszClassName = ClassName;
            if (!RegisterClassExW(&cls)) throw std::runtime_error("class");
            constexpr DWORD style = WS_POPUP|WS_CAPTION|WS_SYSMENU|WS_MINIMIZEBOX|WS_CLIPCHILDREN;
            if (!CreateWindowExW(WS_EX_APPWINDOW,ClassName,setup.name.c_str(),style,0,0,Width,Height,
                nullptr,nullptr,module,this)) throw std::runtime_error("window");
            dpi = static_cast<int>(GetDpiForWindow(window));
            RECT work{};
            SystemParametersInfoW(SPI_GETWORKAREA,0,&work,0);
            SetWindowPos(window,nullptr,work.left+(work.right-work.left-Px(Width))/2,
                work.top+(work.bottom-work.top-Px(Height))/2,Px(Width),Px(Height),SWP_FRAMECHANGED|SWP_NOZORDER);
            CreateControls();
            target = window;
            ShowWindow(window,SW_SHOWNORMAL);
            SetForegroundWindow(window);
            SetFocus(action);
            UpdateWindow(window);
            MSG msg{};
            while (GetMessageW(&msg,nullptr,0,0)>0) {
                if (msg.message == WM_LBUTTONDOWN && keyboard) {
                    keyboard = false;
                    if (auto h = GetFocus()) InvalidateRect(h,nullptr,FALSE);
                }
                if (Key(msg)) continue;
                TranslateMessage(&msg);
                DispatchMessageW(&msg);
            }
        } catch (...) {
            aborted = true;
            if (window && IsWindow(window)) DestroyWindow(window);
        }
        if (!accepted) SetEvent(confirmed);
        UnregisterClassW(ClassName,module);
        ReleaseStyles();
        logo.Reset();
        if (token) Gdiplus::GdiplusShutdown(token);
        CoUninitialize();
    }

    void UpdateTicks(MSIHANDLE record) {
        auto number = [&](UINT index) { return (std::max)(0,MsiRecordGetInteger(record,index)); };
        int count = number(2);
        switch (number(1)) {
        case 0:
            total = count;
            ticks = 0;
            step = 0;
            backwards = number(3) == 1;
            preparing = number(4) == 1;
            break;
        case 1: step = number(3) ? count : 0; break;
        case 2: ticks += count; break;
        case 3: total += count; break;
        }
    }

    int Handle(UINT kind,MSIHANDLE record) {
        switch (kind & 0xff000000) {
        case INSTALLMESSAGE_PROGRESS: UpdateTicks(record); break;
        case INSTALLMESSAGE_ACTIONDATA: ticks += step; break;
        case INSTALLMESSAGE_INSTALLEND:
            outcome = MsiRecordGetInteger(record,3);
            return 0;
        case INSTALLMESSAGE_ERROR:
        case INSTALLMESSAGE_FATALEXIT: {
            wchar_t formatted[1024]{};
            DWORD count = static_cast<DWORD>(std::size(formatted));
            if (MsiFormatRecordW(0,record,formatted,&count) == ERROR_SUCCESS && count)
                error = formatted;
            return 0;
        }
        case INSTALLMESSAGE_RMFILESINUSE:
        case INSTALLMESSAGE_FILESINUSE:
            error = L"部分程序文件正在使用。请先关闭 Kazumi，再重新安装。";
            return IDCANCEL;
        default: return 0;
        }
        if (aborted.load() && !backwards) return IDCANCEL;
        if (total > 0 && !backwards) {
            int next = static_cast<int>((std::min)(100LL,ticks * 100 / total));
            next = preparing ? next / 10 : 10 + 89 * next / 100;
            if (next > percent) {
                percent = next;
                if (auto hwnd = target.load()) PostMessageW(hwnd,Progress,percent,0);
            }
        }
        return IDOK;
    }
};

Wizard* active = nullptr;
void Shutdown(bool done) {
    std::unique_ptr<Wizard> view(active);
    active = nullptr;
    if (!view) return;
    if (auto hwnd = view->target.load()) PostMessageW(hwnd,Finish,done,0);
    if (view->worker.joinable()) view->worker.join();
    if (view->confirmed) CloseHandle(view->confirmed);
}
} // namespace
} // namespace kazumi

using namespace kazumi;

// Returning 1602 from InitializeEmbeddedUI becomes a generic 1603 in Windows
// Installer. Delegate a normal cancellation to the immediate pre-cost check,
// before the installation transaction starts or any files are created.
extern "C" __declspec(dllexport) int WINAPI InitializeEmbeddedUI(MSIHANDLE session,LPCWSTR,LPDWORD level) {
    try {
        if (!Property(session,L"REMOVE").empty() || !Property(session,L"UPGRADINGPRODUCTCODE").empty()) {
            *level = INSTALLUILEVEL_BASIC;
            return ERROR_SUCCESS;
        }
        active = new Wizard(session);
        auto& view = *active;
        view.confirmed = CreateEventW(nullptr,TRUE,FALSE,nullptr);
        if (!view.confirmed) { Shutdown(false); return ERROR_INSTALL_FAILURE; }
        view.worker = std::thread([&view] { view.Run(); });
        if (WaitForSingleObject(view.confirmed,INFINITE) != WAIT_OBJECT_0 || !view.accepted) {
            bool fault = view.aborted;
            Shutdown(false);
            if (fault || MsiSetPropertyW(session,L"KAZUMI_CONFIRMED",L"Cancel") != ERROR_SUCCESS)
                return ERROR_INSTALL_FAILURE;
            *level = INSTALLUILEVEL_NONE;
            return ERROR_SUCCESS;
        }
        if (MsiSetPropertyW(session,L"INSTALLFOLDER",view.destination.c_str()) != ERROR_SUCCESS ||
            MsiSetPropertyW(session,L"KAZUMI_CONFIRMED",L"1") != ERROR_SUCCESS ||
            (view.setup.installed && (MsiSetPropertyW(session,L"REINSTALL",L"ALL") != ERROR_SUCCESS ||
                                      MsiSetPropertyW(session,L"REINSTALLMODE",L"omus") != ERROR_SUCCESS))) {
            Shutdown(false);
            return ERROR_INSTALL_FAILURE;
        }
        *level = INSTALLUILEVEL_NONE;
        return ERROR_SUCCESS;
    } catch (...) { Shutdown(false); return ERROR_INSTALL_FAILURE; }
}

extern "C" __declspec(dllexport) INT WINAPI EmbeddedUIHandler(UINT kind,MSIHANDLE record) {
    try { return active ? active->Handle(kind,record) : 0; }
    catch (...) { return -1; }
}

extern "C" __declspec(dllexport) DWORD WINAPI ShutdownEmbeddedUI() {
    Shutdown(active && active->outcome == 1);
    return ERROR_SUCCESS;
}
