#include "Destination.h"
#include <shlobj.h>
#include <algorithm>
#include <stdexcept>

namespace kazumi {
wstring Property(MSIHANDLE handle, const wchar_t* name) {
    DWORD length = 0;
    wchar_t empty = L'\0';
    UINT result = MsiGetPropertyW(handle, name, &empty, &length);
    if (result == ERROR_SUCCESS) return {};
    if (result != ERROR_MORE_DATA || length > 32767) throw std::runtime_error("MSI property");
    wstring value(++length, 0);
    if (MsiGetPropertyW(handle, name, value.data(), &length) != ERROR_SUCCESS)
        throw std::runtime_error("MSI property");
    value.resize(length);
    return value;
}

static wstring Read(const wstring& key, const wchar_t* value) {
    wchar_t buffer[1024]{};
    DWORD size = sizeof(buffer);
    return RegGetValueW(HKEY_CURRENT_USER, key.c_str(), value, RRF_RT_REG_SZ, nullptr,
                        buffer, &size) == ERROR_SUCCESS ? buffer : L"";
}

wstring TrimSlash(wstring path) {
    std::replace(path.begin(), path.end(), L'/', L'\\');
    while (path.size() > 3 && path.back() == L'\\') path.pop_back();
    return path;
}

bool Equal(const wstring& a, const wstring& b) {
    return CompareStringOrdinal(a.c_str(), -1, b.c_str(), -1, TRUE) == CSTR_EQUAL;
}

bool Inside(const wstring& path, const wstring& parent) {
    return !parent.empty() && path.size() > parent.size() && path[parent.size()] == L'\\'
        && Equal(path.substr(0, parent.size()), parent);
}

bool HasContent(const wstring& path) {
    WIN32_FIND_DATAW entry{};
    HANDLE files = FindFirstFileW((path + L"\\*").c_str(), &entry);
    if (files == INVALID_HANDLE_VALUE) return GetLastError() != ERROR_FILE_NOT_FOUND;
    bool any = false;
    do {
        if (wcscmp(entry.cFileName, L".") && wcscmp(entry.cFileName, L"..")) {
            any = true;
            break;
        }
    } while (FindNextFileW(files, &entry));
    FindClose(files);
    return any;
}

bool AppRunning() {
    HANDLE object = OpenMutexW(SYNCHRONIZE, FALSE, L"Local\\Kazumi.Native.Windows.0.1");
    if (!object) return GetLastError() == ERROR_ACCESS_DENIED;
    CloseHandle(object);
    return true;
}

Setup::Setup(MSIHANDLE session) {
    name = Property(session, L"ProductName");
    version = Property(session, L"ProductVersion");
    product = Property(session, L"ProductCode");
    const auto family = Property(session, L"UpgradeCode");
    const auto key = Property(session, L"KazumiRegistration");
    bytes = std::stoull(Property(session, L"KazumiBytes"));
    suffix = std::stoul(Property(session, L"KazumiLongestPath"));
    testRoot = Property(session, L"KazumiTestRoot");
    wchar_t local[MAX_PATH]{};
    if (FAILED(SHGetFolderPathW(nullptr, CSIDL_LOCAL_APPDATA, nullptr, SHGFP_TYPE_CURRENT, local)))
        throw std::runtime_error("LocalAppData");
    dataRoot = wstring(local) + L"\\Kazumi.Native";
    defaultPath = testRoot.empty() ? wstring(local) + L"\\Programs\\Kazumi Native" : testRoot + L"\\app";
    initialPath = TrimSlash(Property(session, L"INSTALLFOLDER"));
    if (initialPath.empty()) initialPath = defaultPath;

    // The previous per-user product owns the destination during repair and
    // upgrades. Never use an unverified registry value to redirect a new install.
    const auto registered = Read(key, L"Product");
    wchar_t related[39]{};
    for (DWORD i = 0;; ++i) {
        UINT status = MsiEnumRelatedProductsW(family.c_str(), 0, i, related);
        if (status == ERROR_NO_MORE_ITEMS) break;
        if (status != ERROR_SUCCESS) throw std::runtime_error("Product family");
        if (MsiQueryProductStateW(related) != INSTALLSTATE_DEFAULT) continue;
        if (!Equal(related, registered) || Upgrade()) {
            issue = L"原安装记录不完整，请先修复或卸载已安装的 Kazumi。";
            break;
        }
        existingPath = TrimSlash(Read(key, L"Location"));
        existingVersion = Read(key, L"Version");
        installed = Equal(related, product);
        if (existingPath.empty() || existingVersion.empty()) {
            issue = L"找不到原安装位置，请先修复或卸载已安装的 Kazumi。";
            break;
        }
        initialPath = existingPath;
    }
}

static bool BadPart(const wstring& part) {
    if (part.empty() || part.back() == L'.' || part.back() == L' ') return true;
    auto stem = part.substr(0, part.find(L'.'));
    while (!stem.empty() && stem.back() == L' ') stem.pop_back();
    return Equal(stem, L"CON") || Equal(stem, L"PRN") || Equal(stem, L"AUX") || Equal(stem, L"NUL") ||
        (stem.size() == 4 && (Equal(stem.substr(0, 3), L"COM") || Equal(stem.substr(0, 3), L"LPT"))
         && wcschr(L"0123456789¹²³", stem[3]) != nullptr);
}

// MSI moves removed files to a protected, volume-local rollback directory.
// A stale inaccessible directory can cause 1926 for every file, even on exit 0.
// Inspect only. Never create this directory, follow links or modify its ACL.
static bool RollbackConflict(const wstring& drive) {
    const auto folder = drive + L"Config.Msi";
    const DWORD flags = GetFileAttributesW(folder.c_str());
    if (flags == INVALID_FILE_ATTRIBUTES) {
        const DWORD error = GetLastError();
        return error != ERROR_FILE_NOT_FOUND && error != ERROR_PATH_NOT_FOUND;
    }
    if (!(flags & FILE_ATTRIBUTE_DIRECTORY) || (flags & FILE_ATTRIBUTE_REPARSE_POINT)) return true;
    HANDLE handle = CreateFileW(folder.c_str(), READ_CONTROL | FILE_ADD_FILE,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING,
        FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
    if (handle == INVALID_HANDLE_VALUE) return true;
    CloseHandle(handle);
    return false;
}

// The UI uses this before confirmation. The MSI execute sequence repeats it
// for quiet installs and to catch a destination changed since confirmation.
wstring Setup::Check(const wstring& text, unsigned long long& freeBytes) const {
    freeBytes = 0;
    if (!issue.empty()) return issue;
    const auto path = TrimSlash(text);
    if (path.size() <= 3 || !((path[0] >= L'A' && path[0] <= L'Z') || (path[0] >= L'a' && path[0] <= L'z')) ||
        path[1] != L':' || path[2] != L'\\') return L"请输入本机完整目录，例如 D:\\Apps\\Kazumi。";
    if (path.size() + 1 + suffix >= MAX_PATH) return L"路径过长，请选择层级更少的文件夹。";
    if (path.find_first_of(L"<>:\"|?*", 2) != wstring::npos ||
        std::any_of(path.begin(), path.end(), [](wchar_t c) { return c < 32; }))
        return L"路径包含无效字符，请检查后重试。";
    if (Upgrade() && !Equal(path, existingPath)) return L"更新时需要沿用原安装位置。";
    if (Equal(path, dataRoot) || Inside(path, dataRoot)) return L"请选择媒体库目录以外的位置。";
    const auto drive = path.substr(0, 3);
    UINT type = GetDriveTypeW(drive.c_str());
    if (type != DRIVE_FIXED && type != DRIVE_REMOVABLE) return L"请选择可用的本地磁盘。";
    if (!Upgrade() && RollbackConflict(drive))
        return drive.substr(0, 2) + L" 的安装回滚目录不可用，卸载时可能报错 1926。请选择其他磁盘或使用便携版。";

    wstring parent = drive;
    bool found = true;
    for (size_t pos = 3; pos < path.size();) {
        auto end = path.find(L'\\', pos);
        if (end == wstring::npos) end = path.size();
        if (BadPart(path.substr(pos, end - pos))) return L"文件夹名称无效，请去掉相对路径、保留名称或末尾的空格。";
        if (found) {
            auto part = path.substr(0, end);
            DWORD flags = GetFileAttributesW(part.c_str());
            if (flags == INVALID_FILE_ATTRIBUTES) {
                DWORD error = GetLastError();
                if (error != ERROR_FILE_NOT_FOUND && error != ERROR_PATH_NOT_FOUND) return L"无法访问此目录，请选择其他位置。";
                found = false;
            } else {
                if (!(flags & FILE_ATTRIBUTE_DIRECTORY)) return L"路径中已有同名文件，请选择其他位置。";
                if (flags & FILE_ATTRIBUTE_REPARSE_POINT) return L"请选择本机实际文件夹，避开链接或重定向目录。";
                parent = part;
            }
        }
        pos = end + 1;
    }

    if (found) {
        if (GetFileAttributesW((path + L"\\Kazumi.portable").c_str()) != INVALID_FILE_ATTRIBUTES)
            return L"此处有便携版，请另选空文件夹。";
        if (!Upgrade() && HasContent(path)) return L"文件夹已有内容，请选择空文件夹或输入新目录。";
    }
    HANDLE access = CreateFileW(parent.c_str(), FILE_ADD_SUBDIRECTORY | (found ? FILE_ADD_FILE : 0),
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, nullptr);
    if (access == INVALID_HANDLE_VALUE) return L"当前账户无法写入此位置，请选择其他文件夹。";
    CloseHandle(access);
    ULARGE_INTEGER available{};
    if (!GetDiskFreeSpaceExW(parent.c_str(), &available, nullptr, nullptr)) return L"无法读取磁盘空间，请检查目录。";
    freeBytes = available.QuadPart;
    if (freeBytes < bytes) return L"此磁盘空间不足，请先释放空间或更换位置。";
    return {};
}
}
