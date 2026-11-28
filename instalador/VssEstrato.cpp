// Build x64 with the Windows SDK: cl /std:c++17 /O2 /MT /EHsc /Brepro VssEstrato.cpp ole32.lib vssapi.lib
// One volatile, unexposed NTFS shadow belongs to this process until stdin closes.
#define WIN32_LEAN_AND_MEAN
#define _WIN32_DCOM
#include <windows.h>
#include <vss.h>
#include <vswriter.h>
#include <vsserror.h>
#include <vsbackup.h>
#include <cwchar>
#include <cstdio>
#include <wrl/client.h>

using Microsoft::WRL::ComPtr;

static void require(HRESULT hr) {
    if (FAILED(hr)) throw hr;
}
static void freeze(const wchar_t *drive) {
    wchar_t original[MAX_PATH], fs[MAX_PATH];
    if (GetDriveTypeW(drive) != DRIVE_FIXED ||
        !GetVolumeNameForVolumeMountPointW(drive, original, MAX_PATH) ||
        !GetVolumeInformationW(drive, nullptr, 0, nullptr, nullptr, nullptr, fs, MAX_PATH) ||
        _wcsicmp(fs, L"NTFS") != 0) throw HRESULT_FROM_WIN32(ERROR_NOT_SUPPORTED);

    ComPtr<IVssBackupComponents> request;
    require(CreateVssBackupComponents(request.GetAddressOf()));
    require(request->InitializeForBackup());
    require(request->SetContext(VSS_CTX_FILE_SHARE_BACKUP));
    require(request->SetBackupState(false, false, VSS_BT_COPY, false));
    // Fix the provider to Microsoft's local system provider.
    const GUID provider = {0xb5946137,0x7b9f,0x4925,{0xaf,0x80,0x51,0xab,0xd6,0x0b,0x20,0xd5}};
    BOOL supported = FALSE;
    require(request->IsVolumeSupported(provider, original, &supported));
    if (!supported) throw VSS_E_VOLUME_NOT_SUPPORTED;
    VSS_ID setId, shadowId;
    require(request->StartSnapshotSet(&setId));
    require(request->AddToSnapshotSet(original, provider, &shadowId));
    ComPtr<IVssAsync> task;
    require(request->DoSnapshotSet(task.GetAddressOf()));
    require(task->Wait(90000));
    HRESULT result = E_PENDING;
    require(task->QueryStatus(&result, nullptr));
    if (result != VSS_S_ASYNC_FINISHED) {
        task->Cancel();
        throw FAILED(result) ? result : HRESULT_FROM_WIN32(ERROR_TIMEOUT);
    }
    VSS_SNAPSHOT_PROP properties = {};
    require(request->GetSnapshotProperties(shadowId, &properties));
    const bool owned = properties.m_SnapshotId == shadowId && properties.m_SnapshotSetId == setId &&
        properties.m_ProviderId == provider && properties.m_eStatus == VSS_SS_CREATED &&
        (properties.m_lSnapshotAttributes & (VSS_VOLSNAP_ATTR_PERSISTENT | VSS_VOLSNAP_ATTR_NO_AUTO_RELEASE |
          VSS_VOLSNAP_ATTR_EXPOSED_LOCALLY | VSS_VOLSNAP_ATTR_EXPOSED_REMOTELY)) == 0 &&
        properties.m_pwszOriginalVolumeName && !_wcsicmp(original, properties.m_pwszOriginalVolumeName) &&
        properties.m_pwszSnapshotDeviceObject;
    if (owned) {
        std::wprintf(L"OK|%ls|%ls\n", original, properties.m_pwszSnapshotDeviceObject);
        std::fflush(stdout);
    }
    VssFreeSnapshotProperties(&properties);
    if (!owned) throw E_UNEXPECTED;
    // Only an inherited anonymous pipe is accepted. No command protocol, names,
    // mounted drive letters or persisted copy IDs. Releasing request deletes this copy.
    // A framework StreamWriter can emit its encoding preamble before any user
    // input. Data is deliberately ignored; only EOF ends ownership of the copy.
    char discard[128];
    DWORD count;
    while (ReadFile(GetStdHandle(STD_INPUT_HANDLE), discard, sizeof(discard), &count, nullptr) && count) {}
}

int wmain(int argc, wchar_t **argv) {
    if (argc != 2 || wcslen(argv[1]) != 2 || argv[1][0] < L'A' || argv[1][0] > L'Z' || argv[1][1] != L':' ||
        GetFileType(GetStdHandle(STD_INPUT_HANDLE)) != FILE_TYPE_PIPE ||
        GetFileType(GetStdHandle(STD_OUTPUT_HANDLE)) != FILE_TYPE_PIPE) return 2;
    const wchar_t root[] = {argv[1][0], L':', L'\\', 0};
    HRESULT hr = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    if (FAILED(hr)) return 3;
    int status = 0;
    try {
        require(CoInitializeSecurity(nullptr, -1, nullptr, nullptr, RPC_C_AUTHN_LEVEL_PKT_PRIVACY,
            RPC_C_IMP_LEVEL_IMPERSONATE, nullptr, EOAC_STATIC_CLOAKING, nullptr));
        freeze(root);
    } catch (HRESULT reason) {
        std::wprintf(L"ERROR|0x%08lX\n", static_cast<unsigned long>(reason));
        status = 1;
    } catch (...) { status = 2; }
    CoUninitialize();
    return status;
}
