#include "Destination.h"

using namespace kazumi;

namespace {
UINT Report(MSIHANDLE session, const wstring& reason) {
    PMSIHANDLE record = MsiCreateRecord(1);
    MsiRecordSetStringW(record, 0, L"[1]");
    MsiRecordSetStringW(record, 1, reason.c_str());
    MsiProcessMessage(session, INSTALLMESSAGE_ERROR, record);
    return ERROR_INSTALL_FAILURE;
}
}

// Immediate, impersonated check. No deferred or elevated code, no file writes.
// It runs for command-line installs as well as for the embedded interface.
extern "C" __declspec(dllexport) UINT WINAPI CheckDestination(MSIHANDLE session) {
    try {
        if (Property(session,L"KAZUMI_CONFIRMED") == L"Cancel") return ERROR_INSTALL_USEREXIT;
        Setup info(session);
        if (!info.testRoot.empty() && !Inside(info.initialPath,info.testRoot))
            return Report(session, L"测试包只能写入本次测试目录。");
        const auto requested = TrimSlash(Property(session, L"INSTALLFOLDER"));
        if (info.Upgrade() && !requested.empty() && !Equal(requested, info.existingPath))
            return Report(session, L"请使用原安装目录更新。如需更换目录，请先卸载再安装。");
        unsigned long long freeBytes;
        auto problem = info.Check(info.initialPath, freeBytes);
        if (!problem.empty()) return Report(session, problem);
        if (info.Upgrade() && info.testRoot.empty() && AppRunning())
            return Report(session, L"请先关闭 Kazumi 再更新。");
        const auto folder = info.initialPath + L"\\";
        if (MsiSetPropertyW(session, L"INSTALLFOLDER", folder.c_str()) != ERROR_SUCCESS ||
            MsiSetPropertyW(session, L"ARPINSTALLLOCATION", folder.c_str()) != ERROR_SUCCESS)
            return ERROR_INSTALL_FAILURE;
        return ERROR_SUCCESS;
    } catch (...) {
        return Report(session, L"无法检查目标文件夹，安装已停止。");
    }
}
