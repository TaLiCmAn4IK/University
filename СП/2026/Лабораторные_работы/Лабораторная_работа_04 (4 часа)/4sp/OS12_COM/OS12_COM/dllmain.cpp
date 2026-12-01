#include "pch.h"
#include "MathFactory.h"
#include "Registry.h"

HMODULE g_hModule = nullptr;
ULONG   g_lObjs = 0;
ULONG   g_lLocks = 0;

BOOL APIENTRY DllMain(HMODULE h, DWORD reason, LPVOID) {
    if (reason == DLL_PROCESS_ATTACH) g_hModule = h;
    return TRUE;
}

STDAPI DllCanUnloadNow() {
    return (g_lObjs == 0 && g_lLocks == 0) ? S_OK : S_FALSE;
}

STDAPI DllGetClassObject(const CLSID& clsid, const IID& iid, void** ppv) {
    if (!ppv) return E_POINTER;
    *ppv = nullptr;
    if (clsid != CLSID_OS12) return CLASS_E_CLASSNOTAVAILABLE;

    MathFactory* f = new (std::nothrow) MathFactory();
    if (!f) return E_OUTOFMEMORY;

    HRESULT hr = f->QueryInterface(iid, ppv);
    f->Release();
    return hr;
}

STDAPI DllRegisterServer() {
    return RegisterServer(g_hModule, CLSID_OS12, OS12_FNAME, OS12_VERIND, OS12_PROGID);
}

STDAPI DllUnregisterServer() {
    return UnregisterServer(CLSID_OS12, OS12_VERIND, OS12_PROGID);
}

STDAPI DllInstall(BOOL, PCWSTR) { return S_OK; }