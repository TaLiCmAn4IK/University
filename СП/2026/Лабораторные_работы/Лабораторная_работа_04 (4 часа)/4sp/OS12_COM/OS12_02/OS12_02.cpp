#include <iostream>
#include <objbase.h>
#include "D:\Документы 2026\University\СП\2026\Лабораторные_работы\Лабораторная_работа_04 (4 часа)\4sp\OS12_COM\Common/IMultiplier.h"
#include "D:\Документы 2026\University\СП\2026\Лабораторные_работы\Лабораторная_работа_04 (4 часа)\4sp\OS12_COM\Common/IAdder.h"
#include "D:\Документы 2026\University\СП\2026\Лабораторные_работы\Лабораторная_работа_04 (4 часа)\4sp\OS12_COM\Common/OS12_guids.h"

#define IERR(s) std::cout << "error: " << s << std::endl
#define IRES(s,r) std::cout << s << r << std::endl

int main() {
    CoInitialize(NULL);

    IUnknown* pUnk = nullptr;
    HRESULT hr = CoCreateInstance(CLSID_OS12, NULL, CLSCTX_INPROC_SERVER,
        IID_IUnknown, (void**)&pUnk);
    if (FAILED(hr)) { IERR("CoCreateInstance"); CoUninitialize(); return 1; }

    IAdder* pAdd = nullptr;
    if (SUCCEEDED(pUnk->QueryInterface(IID_IADDER, (void**)&pAdd))) {
        double z = 0.0;
        if (SUCCEEDED(pAdd->Add(2.0, 3.0, z))) IRES("2 + 3 = ", z); else IERR("IAdder::Add");
        if (SUCCEEDED(pAdd->Sub(6.0, 3.0, z))) IRES("6 - 3 = ", z); else IERR("IAdder::Sub");
    }
    else IERR("QueryInterface(IID_IADDER)");

    IMultiplier* pMul = nullptr;
    if (SUCCEEDED(pUnk->QueryInterface(IID_IMULTIPLIER, (void**)&pMul))) {
        double z = 0.0;
        if (SUCCEEDED(pMul->Mul(2.0, 3.0, z))) IRES("2 * 3 = ", z); else IERR("IMultiplier::Mul");
        if (SUCCEEDED(pMul->Div(6.0, 3.0, z))) IRES("6 / 3 = ", z); else IERR("IMultiplier::Div");
    }
    else IERR("QueryInterface(IID_IMULTIPLIER)");

    if (pAdd) pAdd->Release();
    if (pMul) pMul->Release();
    pUnk->Release();
    CoUninitialize();
    return 0;
}

//regedit
//Компьютер\HKEY_CLASSES_ROOT\CLSID\{02fe8a5e-281b-4e3a-8f87-6c544deda994}\InprocServer32