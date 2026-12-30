// Offline preview tool for the Direct2D side-menu renderer.
//   overlay_preview <model.json> <out.png> <width> <height> [scale] [backdrop] [alpha]
// Renders a "driftify:ui" model JSON to a PNG with the same Renderer the plugin
// uses, on a stand-in game-like backdrop, so the layout can be checked without
// launching the game.
#include "../driftify_overlay.hpp"

#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <sstream>

int wmain(int argc, wchar_t** argv)
{
    if (argc < 5) {
        std::fwprintf(stderr,
                      L"usage: overlay_preview <model.json> <out.png> <width> <height> [scale] [backdrop] [alpha]\n");
        return 1;
    }
    (void)CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    std::ifstream f(argv[1], std::ios::binary);
    if (!f) {
        std::fwprintf(stderr, L"cannot open model json\n");
        return 1;
    }
    std::stringstream ss;
    ss << f.rdbuf();

    driftify::overlay::UiModel m;
    if (!driftify::overlay::parse_ui_model_json(ss.str(), m)) {
        std::fwprintf(stderr, L"model parse failed\n");
        return 2;
    }
    const UINT w = static_cast<UINT>(_wtoi(argv[3]));
    const UINT h = static_cast<UINT>(_wtoi(argv[4]));
    const float s = argc > 5 ? static_cast<float>(_wtof(argv[5])) : 1.0f;
    const bool backdrop = argc > 6 ? (_wtoi(argv[6]) != 0) : true;
    const float alpha = argc > 7 ? static_cast<float>(_wtof(argv[7])) : 1.0f;

    driftify::overlay::Renderer r;
    if (!r.Init()) {
        std::fwprintf(stderr, L"renderer init failed\n");
        return 3;
    }
    IWICBitmap* bmp = nullptr;
    if (!r.CreateBitmap(w, h, &bmp)) {
        std::fwprintf(stderr, L"bitmap creation failed\n");
        return 4;
    }
    const bool rendered = r.RenderToWic(m, bmp, w, h, s, alpha, backdrop);
    const bool saved = rendered && r.SavePng(bmp, argv[2]);
    bmp->Release();
    if (!saved) {
        std::fwprintf(stderr, L"render/png save failed\n");
        return 5;
    }
    std::wprintf(L"saved %s (%ux%u)\n", argv[2], w, h);
    return 0;
}
