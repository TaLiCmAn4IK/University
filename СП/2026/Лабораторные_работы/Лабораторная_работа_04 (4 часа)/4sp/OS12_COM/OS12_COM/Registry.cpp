#include "pch.h"
#include "Registry.h"

static const int CLSID_STRING_SIZE = 39;

void CLSIDtochar(const CLSID& clsid, WCHAR* out, int len) {
    LPOLESTR s = nullptr;
    HRESULT hr = StringFromCLSID(clsid, &s);
    wcscpy_s(out, len, s);
    CoTaskMemFree(s);
}

LONG recursiveDeleteKey(HKEY parent, const WCHAR* child) {
    HKEY hChild;
    LONG r = RegOpenKeyEx(parent, child, 0, KEY_ALL_ACCESS, &hChild);
    if (r != ERROR_SUCCESS) return r;

    FILETIME t;
    WCHAR buf[256];
    DWORD sz = 256;
    while (RegEnumKeyEx(hChild, 0, buf, &sz, NULL, NULL, NULL, &t) == S_OK) {
        r = recursiveDeleteKey(hChild, buf);
        if (r != ERROR_SUCCESS) { RegCloseKey(hChild); return r; }
        sz = 256;
    }
    RegCloseKey(hChild);
    return RegDeleteKey(parent, child);
}

BOOL setKeyAndValue(const WCHAR* key, const WCHAR* sub, const WCHAR* val) {
    HKEY hKey;
    WCHAR buf[1024];
    wcscpy_s(buf, key);
    if (sub) { wcscat_s(buf, L"\\"); wcscat_s(buf, sub); }
    if (RegCreateKeyEx(HKEY_CLASSES_ROOT, buf, 0, NULL, REG_OPTION_NON_VOLATILE,
        KEY_ALL_ACCESS, NULL, &hKey, NULL) != ERROR_SUCCESS)
        return FALSE;
    if (val) RegSetValueEx(hKey, NULL, 0, REG_SZ, (BYTE*)val, (DWORD)(2 * wcslen(val) + 2));
    RegCloseKey(hKey);
    return TRUE;
}

HRESULT RegisterServer(HMODULE h, const CLSID& clsid,
    const WCHAR* fname, const WCHAR* verInd, const WCHAR* progId) {
    WCHAR mod[512];
    GetModuleFileName(h, mod, 512);
    WCHAR sid[CLSID_STRING_SIZE];
    CLSIDtochar(clsid, sid, CLSID_STRING_SIZE);

    WCHAR key[264];
    wcscpy_s(key, L"CLSID\\");
    wcscat_s(key, sid);

    setKeyAndValue(key, NULL, fname);
    setKeyAndValue(key, L"InprocServer32", mod);
    setKeyAndValue(key, L"ProgID", progId);
    setKeyAndValue(key, L"VersionIndependentProgID", verInd);
    setKeyAndValue(verInd, NULL, fname);
    setKeyAndValue(verInd, L"CLSID", sid);
    setKeyAndValue(verInd, L"CurVer", progId);
    setKeyAndValue(progId, NULL, fname);
    setKeyAndValue(progId, L"CLSID", sid);
    return S_OK;
}

HRESULT UnregisterServer(const CLSID& clsid, const WCHAR* verInd, const WCHAR* progId) {
    WCHAR sid[CLSID_STRING_SIZE];
    CLSIDtochar(clsid, sid, CLSID_STRING_SIZE);

    WCHAR key[264];
    wcscpy_s(key, L"CLSID\\");
    wcscat_s(key, sid);

    recursiveDeleteKey(HKEY_CLASSES_ROOT, key);
    recursiveDeleteKey(HKEY_CLASSES_ROOT, verInd);
    recursiveDeleteKey(HKEY_CLASSES_ROOT, progId);
    return S_OK;
}