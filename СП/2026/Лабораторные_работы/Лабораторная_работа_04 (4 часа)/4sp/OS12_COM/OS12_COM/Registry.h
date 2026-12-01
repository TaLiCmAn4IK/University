#pragma once
#include "pch.h"

void    CLSIDtochar(const CLSID& clsid, WCHAR* out, int len);
LONG    recursiveDeleteKey(HKEY parent, const WCHAR* child);
BOOL    setKeyAndValue(const WCHAR* key, const WCHAR* sub, const WCHAR* val);

HRESULT RegisterServer(
    HMODULE h,
    const CLSID& clsid,
    const WCHAR* fname,
    const WCHAR* verInd,
    const WCHAR* progId
);

HRESULT UnregisterServer(
    const CLSID& clsid,
    const WCHAR* verInd,
    const WCHAR* progId
);