#pragma once
#include "pch.h"

class OS12 : public IAdder, public IMultiplier {
private:
    ULONG m_ref;
public:
    OS12();
    virtual ~OS12();

    HRESULT __stdcall QueryInterface(const IID& iid, void** ppv) override;
    ULONG   __stdcall AddRef() override;
    ULONG   __stdcall Release() override;

    HRESULT __stdcall Add(const double x, const double y, double& z) override;
    HRESULT __stdcall Sub(const double x, const double y, double& z) override;
    HRESULT __stdcall Mul(const double x, const double y, double& z) override;
    HRESULT __stdcall Div(const double x, const double y, double& z) override;
};