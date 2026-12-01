#include "pch.h"
#include "MathFactory.h"
#include "OS12.h"

extern ULONG g_lLocks;

MathFactory::MathFactory() : m_ref(1) {}

HRESULT __stdcall MathFactory::QueryInterface(const IID& iid, void** ppv) {
    if (!ppv) return E_POINTER;
    if (iid == IID_IUnknown || iid == IID_IClassFactory)
        *ppv = static_cast<IClassFactory*>(this);
    else {
        *ppv = nullptr;
        return E_NOINTERFACE;
    }
    AddRef();
    return S_OK;
}

ULONG __stdcall MathFactory::AddRef() {
    return InterlockedIncrement(&m_ref);
}

ULONG __stdcall MathFactory::Release() {
    ULONG rc = InterlockedDecrement(&m_ref);
    if (rc == 0) delete this;
    return rc;
}

HRESULT __stdcall MathFactory::CreateInstance(IUnknown* pUO, const IID& iid, void** ppv) {
    if (!ppv) return E_POINTER;
    *ppv = nullptr;
    if (pUO != nullptr) return CLASS_E_NOAGGREGATION;

    OS12* p = new OS12();
    if (!p) return E_OUTOFMEMORY;

    HRESULT hr = p->QueryInterface(iid, ppv);
    p->Release();
    return hr;
}

HRESULT __stdcall MathFactory::LockServer(BOOL b) {
    if (b) InterlockedIncrement(&g_lLocks);
    else   InterlockedDecrement(&g_lLocks);
    return S_OK;
}