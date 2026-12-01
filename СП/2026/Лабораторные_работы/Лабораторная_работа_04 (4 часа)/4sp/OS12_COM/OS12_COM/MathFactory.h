#pragma once
#include "pch.h"

class MathFactory : public IClassFactory {
private:
    ULONG m_ref;
public:
    MathFactory();

    HRESULT __stdcall QueryInterface(const IID& iid, void** ppv) override;
    ULONG   __stdcall AddRef() override;
    ULONG   __stdcall Release() override;

    HRESULT __stdcall CreateInstance(IUnknown* pUO, const IID& iid, void** ppv) override;
    HRESULT __stdcall LockServer(BOOL b) override;
};