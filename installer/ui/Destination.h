#pragma once

#include <windows.h>
#include <msi.h>
#include <msiquery.h>
#include <string>

namespace kazumi {
using std::wstring;

wstring Property(MSIHANDLE handle, const wchar_t* name);
wstring TrimSlash(wstring path);
bool Equal(const wstring& a, const wstring& b);
bool Inside(const wstring& path, const wstring& parent);
bool HasContent(const wstring& path);
bool AppRunning();

struct Setup {
    wstring name, version, product, defaultPath, initialPath, existingPath, existingVersion;
    wstring testRoot, dataRoot, issue;
    unsigned long long bytes = 0;
    size_t suffix = 0;
    bool installed = false;

    explicit Setup(MSIHANDLE session);
    bool Upgrade() const { return !existingPath.empty(); }
    wstring Check(const wstring& text, unsigned long long& freeBytes) const;
};
}
