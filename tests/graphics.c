/* SPDX-License-Identifier: GPL-3.0-or-later */
#define COBJMACROS
#include <windows.h>
#include <d3d9.h>
#include <d3d11.h>
#include <stdio.h>
#include <string.h>

/* Compile twice. Wine's built-in utilities can run as native ARM binaries. */
_Static_assert(sizeof(void *) * 8 == TEST_BITS, "wrong target architecture");

int main(int argc, char **argv)
{
    char config[256] = {0}, path[MAX_PATH];
    DWORD length = GetEnvironmentVariableA("WINE_D3D_CONFIG", config, sizeof(config));
    if (!length || length >= sizeof(config) || strcmp(config, "renderer=gdi"))
        return 2;
    HMODULE proxy = LoadLibraryW(L"d3d9.dll");
    if (!proxy)
        return 3;
    length = GetModuleFileNameA(proxy, path, MAX_PATH);
    if (!length || length >= MAX_PATH)
        return 4;
    DWORD handle, bytes = GetFileVersionInfoSizeA(path, &handle);
    printf("Win%d %s %s version bytes=%lu\n", TEST_BITS, config, path, bytes);
    FreeLibrary(proxy);
    if (TEST_BITS == 32 && !bytes)
        return 5;
    if (argc == 1)
        return 0;
    if (argc != 2 || strcmp(argv[1], "--graphics"))
        return 6;

    IDirect3D9 *d3d = Direct3DCreate9(D3D_SDK_VERSION);
    UINT adapters = d3d ? IDirect3D9_GetAdapterCount(d3d) : 0;
    if (d3d)
        IDirect3D9_Release(d3d);
    ID3D11Device *device = NULL;
    ID3D11DeviceContext *context = NULL;
    D3D_FEATURE_LEVEL level = 0;
    HRESULT hr = D3D11CreateDevice(NULL, D3D_DRIVER_TYPE_HARDWARE, NULL, 0, NULL, 0,
                                   D3D11_SDK_VERSION, &device, &level, &context);
    printf("D3D9 adapters=%u D3D11 result=%lx feature level=0x%x\n",
           adapters, (unsigned long)hr, (unsigned)level);
    if (context)
        ID3D11DeviceContext_Release(context);
    if (device)
        ID3D11Device_Release(device);
    return adapters && SUCCEEDED(hr) && level >= D3D_FEATURE_LEVEL_11_0 ? 0 : 7;
}
