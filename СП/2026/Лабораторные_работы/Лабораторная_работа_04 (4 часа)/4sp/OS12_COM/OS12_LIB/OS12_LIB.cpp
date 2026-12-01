#include "pch.h"
#include "OS12_LIB.h"
#include <windows.h>
#include <objbase.h>
#include <combaseapi.h>
#include "D:\Документы 2026\University\СП\2026\Лабораторные_работы\Лабораторная_работа_04 (4 часа)\4sp\OS12_COM\Common/IMultiplier.h"
#include "D:\Документы 2026\University\СП\2026\Лабораторные_работы\Лабораторная_работа_04 (4 часа)\4sp\OS12_COM\Common/IAdder.h"
#include "D:\Документы 2026\University\СП\2026\Лабораторные_работы\Лабораторная_работа_04 (4 часа)\4sp\OS12_COM\Common/OS12_guids.h"

struct OS12Handle {
    IAdder* add;
    IMultiplier* mul;
};

static IAdder* GetAdder(OS12LIB h) {
    if (!h) throw (int)E_POINTER;
    return static_cast<OS12Handle*>(h)->add;
}
static IMultiplier* GetMul(OS12LIB h) {
    if (!h) throw (int)E_POINTER;
    return static_cast<OS12Handle*>(h)->mul;
}

namespace OS12 {

    OS12LIB Init() {
        HRESULT hr = CoInitialize(NULL);
        if (FAILED(hr) && hr != RPC_E_CHANGED_MODE)
            throw (int)hr;

        IUnknown* pUnk = nullptr;
        hr = CoCreateInstance(CLSID_OS12, NULL, CLSCTX_INPROC_SERVER,
            IID_IUnknown, (void**)&pUnk);
        if (FAILED(hr)) {
            CoUninitialize();
            throw (int)hr;
        }

        OS12Handle* h = new OS12Handle{ nullptr, nullptr };
        if (!h) { pUnk->Release(); CoUninitialize(); throw (int)E_OUTOFMEMORY; }

        hr = pUnk->QueryInterface(IID_IADDER, (void**)&h->add);
        if (FAILED(hr)) { pUnk->Release(); delete h; CoUninitialize(); throw (int)hr; }

        hr = pUnk->QueryInterface(IID_IMULTIPLIER, (void**)&h->mul);
        if (FAILED(hr)) {
            h->add->Release();
            pUnk->Release(); delete h; CoUninitialize();
            throw (int)hr;
        }

        pUnk->Release();
        return static_cast<OS12LIB>(h);
    }

    void Dispose(OS12LIB h) {
        if (!h) return;
        OS12Handle* p = static_cast<OS12Handle*>(h);
        if (p->add) p->add->Release();
        if (p->mul) p->mul->Release();
        delete p;
        CoUninitialize();
    }

    namespace Adder {
        double Add(OS12LIB h, double x, double y) {
            double z = 0.0;
            HRESULT hr = GetAdder(h)->Add(x, y, z);
            if (FAILED(hr)) throw (int)hr;
            return z;
        }
        double Sub(OS12LIB h, double x, double y) {
            double z = 0.0;
            HRESULT hr = GetAdder(h)->Sub(x, y, z);
            if (FAILED(hr)) throw (int)hr;
            return z;
        }
    }

    namespace Multiplier {
        double Mul(OS12LIB h, double x, double y) {
            double z = 0.0;
            HRESULT hr = GetMul(h)->Mul(x, y, z);
            if (FAILED(hr)) throw (int)hr;
            return z;
        }
        double Div(OS12LIB h, double x, double y) {
            double z = 0.0;
            HRESULT hr = GetMul(h)->Div(x, y, z);
            if (FAILED(hr)) throw (int)hr;
            return z;
        }
    }

}