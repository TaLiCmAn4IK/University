#include "pch.h"
#include "OS12.h"

extern ULONG g_lObjs;

OS12::OS12() : m_ref(1) {
    InterlockedIncrement(&g_lObjs);
}

OS12::~OS12() {
    InterlockedDecrement(&g_lObjs);
}

HRESULT __stdcall OS12::QueryInterface(const IID& iid, void** ppv) {
    if (!ppv) return E_POINTER;
    if (iid == IID_IUnknown || iid == IID_IADDER)
        *ppv = static_cast<IAdder*>(this);
    else if (iid == IID_IMULTIPLIER)
        *ppv = static_cast<IMultiplier*>(this);
    else {
        *ppv = nullptr;
        return E_NOINTERFACE;
    }
    AddRef();
    return S_OK;
}

ULONG __stdcall OS12::AddRef() {
    return InterlockedIncrement(&m_ref);
}

ULONG __stdcall OS12::Release() {
    ULONG rc = InterlockedDecrement(&m_ref);
    if (rc == 0) delete this;
    return rc;
}

HRESULT __stdcall OS12::Add(const double x, const double y, double& z) {
    z = x + y; return S_OK;
}

HRESULT __stdcall OS12::Sub(const double x, const double y, double& z) {
    z = x - y; return S_OK;
}

HRESULT __stdcall OS12::Mul(const double x, const double y, double& z) {
    z = x * y; return S_OK;
}

HRESULT __stdcall OS12::Div(const double x, const double y, double& z) {
    if (y == 0.0) return E_INVALIDARG;
    z = x / y; return S_OK;
}