#pragma once
// driftify_overlay.hpp - Driftify Direct2D side-menu overlay.
//
// Self-contained Win32 + Direct2D 1.0 + DirectWrite + WIC renderer and layered
// click-through overlay window. Included by driftify_core.cpp (the VISE plugin)
// and by the offline preview tool (plugin/test/overlay_preview.cpp).
//
// The game renders with D3D12, so instead of hooking its Present we draw the
// side menu into a premultiplied BGRA WIC bitmap with Direct2D and present it
// with UpdateLayeredWindow from a small, click-through, no-activate window that
// is owned by the game window and tracks its client area (the same pattern
// VISE's ViceHook compatibility layer uses for its Direct2D overlay).

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif

#include <windows.h>
#include <d2d1.h>
#include <dwrite.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <cwchar>
#include <map>
#include <mutex>
#include <string>
#include <thread>
#include <utility>
#include <vector>

#pragma comment(lib, "d2d1.lib")
#pragma comment(lib, "dwrite.lib")
#pragma comment(lib, "windowscodecs.lib")
#pragma comment(lib, "ole32.lib")
#pragma comment(lib, "user32.lib")
#pragma comment(lib, "gdi32.lib")

namespace driftify::overlay {

// ---------------------------------------------------------------------------
// Minimal JSON reader (the payload is a serialized Luau model table, at most
// VISE_EVENT_MAX_PAYLOAD_BYTES = 32 KiB).
// ---------------------------------------------------------------------------

struct JVal {
    enum Type { Null, Bool, Num, Str, Arr, Obj };
    Type type = Null;
    bool b = false;
    double n = 0.0;
    std::string s;
    std::vector<JVal> arr;
    std::vector<std::pair<std::string, JVal>> obj;

    const JVal* find(const char* key) const noexcept
    {
        if (type != Obj)
            return nullptr;
        for (const auto& kv : obj) {
            if (kv.first == key)
                return &kv.second;
        }
        return nullptr;
    }
};

class JsonParser {
public:
    explicit JsonParser(const std::string& text) : t_(text) {}

    bool parse(JVal& out)
    {
        skip_ws();
        if (!value(out))
            return false;
        skip_ws();
        return pos_ == t_.size();
    }

private:
    void skip_ws() noexcept
    {
        while (pos_ < t_.size()) {
            const char c = t_[pos_];
            if (c == ' ' || c == '\t' || c == '\n' || c == '\r')
                ++pos_;
            else
                break;
        }
    }

    bool literal(const char* lit) noexcept
    {
        const std::size_t n = std::strlen(lit);
        if (t_.compare(pos_, n, lit) != 0)
            return false;
        pos_ += n;
        return true;
    }

    bool string(std::string& out)
    {
        if (pos_ >= t_.size() || t_[pos_] != '"')
            return false;
        ++pos_;
        out.clear();
        while (pos_ < t_.size()) {
            const unsigned char c = static_cast<unsigned char>(t_[pos_++]);
            if (c == '"')
                return true;
            if (c != '\\') {
                out.push_back(static_cast<char>(c));
                continue;
            }
            if (pos_ >= t_.size())
                return false;
            const char e = t_[pos_++];
            switch (e) {
            case '"': out.push_back('"'); break;
            case '\\': out.push_back('\\'); break;
            case '/': out.push_back('/'); break;
            case 'b': out.push_back('\b'); break;
            case 'f': out.push_back('\f'); break;
            case 'n': out.push_back('\n'); break;
            case 'r': out.push_back('\r'); break;
            case 't': out.push_back('\t'); break;
            case 'u': {
                if (pos_ + 4u > t_.size())
                    return false;
                unsigned cp = 0;
                for (int i = 0; i < 4; ++i) {
                    const char h = t_[pos_++];
                    cp <<= 4;
                    if (h >= '0' && h <= '9') cp |= static_cast<unsigned>(h - '0');
                    else if (h >= 'a' && h <= 'f') cp |= static_cast<unsigned>(h - 'a' + 10);
                    else if (h >= 'A' && h <= 'F') cp |= static_cast<unsigned>(h - 'A' + 10);
                    else return false;
                }
                // UTF-8 encode the code point (BMP only; surrogate pairs are
                // passed through as-is, which is enough for menu text).
                if (cp < 0x80u) {
                    out.push_back(static_cast<char>(cp));
                } else if (cp < 0x800u) {
                    out.push_back(static_cast<char>(0xC0u | (cp >> 6)));
                    out.push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
                } else {
                    out.push_back(static_cast<char>(0xE0u | (cp >> 12)));
                    out.push_back(static_cast<char>(0x80u | ((cp >> 6) & 0x3Fu)));
                    out.push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
                }
                break;
            }
            default:
                return false;
            }
        }
        return false;
    }

    bool value(JVal& out)
    {
        skip_ws();
        if (pos_ >= t_.size())
            return false;
        const char c = t_[pos_];
        if (c == '{') {
            ++pos_;
            out.type = JVal::Obj;
            out.obj.clear();
            skip_ws();
            if (pos_ < t_.size() && t_[pos_] == '}') {
                ++pos_;
                return true;
            }
            for (;;) {
                skip_ws();
                std::string key;
                if (!string(key))
                    return false;
                skip_ws();
                if (pos_ >= t_.size() || t_[pos_] != ':')
                    return false;
                ++pos_;
                JVal v;
                if (!value(v))
                    return false;
                out.obj.emplace_back(std::move(key), std::move(v));
                skip_ws();
                if (pos_ < t_.size() && t_[pos_] == ',') {
                    ++pos_;
                    continue;
                }
                if (pos_ < t_.size() && t_[pos_] == '}') {
                    ++pos_;
                    return true;
                }
                return false;
            }
        }
        if (c == '[') {
            ++pos_;
            out.type = JVal::Arr;
            out.arr.clear();
            skip_ws();
            if (pos_ < t_.size() && t_[pos_] == ']') {
                ++pos_;
                return true;
            }
            for (;;) {
                JVal v;
                if (!value(v))
                    return false;
                out.arr.push_back(std::move(v));
                skip_ws();
                if (pos_ < t_.size() && t_[pos_] == ',') {
                    ++pos_;
                    continue;
                }
                if (pos_ < t_.size() && t_[pos_] == ']') {
                    ++pos_;
                    return true;
                }
                return false;
            }
        }
        if (c == '"') {
            out.type = JVal::Str;
            return string(out.s);
        }
        if (c == 't') {
            out.type = JVal::Bool;
            out.b = true;
            return literal("true");
        }
        if (c == 'f') {
            out.type = JVal::Bool;
            out.b = false;
            return literal("false");
        }
        if (c == 'n') {
            out.type = JVal::Null;
            return literal("null");
        }
        // number
        const char* start = t_.c_str() + pos_;
        char* end = nullptr;
        const double d = std::strtod(start, &end);
        if (end == start || !std::isfinite(d))
            return false;
        pos_ += static_cast<std::size_t>(end - start);
        out.type = JVal::Num;
        out.n = d;
        return true;
    }

    const std::string& t_;
    std::size_t pos_ = 0;
};

inline bool parse_json(const std::string& text, JVal& out)
{
    JsonParser p(text);
    return p.parse(out);
}

inline std::wstring utf8_to_wide(const std::string& text)
{
    if (text.empty())
        return {};
    const int n = MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0);
    if (n <= 0)
        return {};
    std::wstring out(static_cast<std::size_t>(n), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), out.data(), n);
    return out;
}

// ---------------------------------------------------------------------------
// Menu view-model sent by driftify.luau on the "driftify:ui" host event.
// ---------------------------------------------------------------------------

struct UiRow {
    std::wstring kind = L"action"; // action | toggle | slider | choice | submenu | info | header
    std::wstring label;
    std::wstring value; // badge / info text / choice option / slider value / ON|OFF
    std::wstring desc;
    bool selected = false;
    bool disabled = false;
    bool on = false;
    float frac = 0.0f; // slider fill 0..1
};

struct UiKey {
    std::wstring text;
    int width = 1; // key units
    bool selected = false;
};

struct UiModel {
    bool open = false;
    std::wstring kind = L"page"; // page | menu | kb
    std::wstring title;
    std::wstring overline;
    std::vector<std::wstring> tabs;
    int tab = 0;
    std::vector<UiRow> rows;
    std::wstring detail;
    bool pad = false; // last input device: true = controller hints
    // Text-entry (keyboard) modal
    std::wstring kb_title;
    std::wstring kb_value;
    int kb_max = 0;
    std::vector<std::vector<UiKey>> kb_rows;
};

inline std::wstring jstr(const JVal& obj, const char* key)
{
    const JVal* v = obj.find(key);
    if (!v)
        return {};
    if (v->type == JVal::Str)
        return utf8_to_wide(v->s);
    if (v->type == JVal::Num)
        return utf8_to_wide(std::to_string(static_cast<long long>(v->n)));
    if (v->type == JVal::Bool)
        return v->b ? L"true" : L"false";
    return {};
}

inline double jnum(const JVal& obj, const char* key, double def)
{
    const JVal* v = obj.find(key);
    if (!v)
        return def;
    if (v->type == JVal::Num)
        return v->n;
    if (v->type == JVal::Bool)
        return v->b ? 1.0 : 0.0;
    return def;
}

inline bool jbool(const JVal& obj, const char* key, bool def = false)
{
    const JVal* v = obj.find(key);
    if (!v)
        return def;
    if (v->type == JVal::Bool)
        return v->b;
    if (v->type == JVal::Num)
        return v->n != 0.0;
    return def;
}

inline bool parse_ui_model_json(const std::string& json_text, UiModel& out)
{
    JVal root;
    if (!parse_json(json_text, root) || root.type != JVal::Obj)
        return false;
    UiModel m;
    m.open = jbool(root, "open", false) || jnum(root, "open", 0.0) != 0.0;
    if (!m.open) {
        out = std::move(m);
        return true;
    }
    m.kind = jstr(root, "kind");
    if (m.kind.empty())
        m.kind = L"page";
    m.title = jstr(root, "title");
    m.overline = jstr(root, "overline");
    m.tab = static_cast<int>(jnum(root, "tab", 0.0));
    m.detail = jstr(root, "detail");
    m.pad = jbool(root, "pad", false);

    if (const JVal* tabs = root.find("tabs")) {
        if (tabs->type == JVal::Arr) {
            for (const auto& t : tabs->arr) {
                if (t.type == JVal::Str)
                    m.tabs.push_back(utf8_to_wide(t.s));
            }
        }
    }
    if (const JVal* rows = root.find("rows")) {
        if (rows->type == JVal::Arr) {
            for (const auto& r : rows->arr) {
                if (r.type != JVal::Obj)
                    continue;
                UiRow row;
                const std::wstring kind = jstr(r, "k");
                if (!kind.empty())
                    row.kind = kind;
                row.label = jstr(r, "l");
                row.value = jstr(r, "v");
                row.desc = jstr(r, "d");
                row.selected = jbool(r, "sel", false);
                row.disabled = jbool(r, "dis", false);
                row.on = jbool(r, "on", false);
                row.frac = static_cast<float>(jnum(r, "f", 0.0));
                if (row.frac < 0.0f) row.frac = 0.0f;
                if (row.frac > 1.0f) row.frac = 1.0f;
                if (row.kind == L"submenu" && row.value.empty())
                    row.value = L"\u203A"; // single right-pointing angle quote
                m.rows.push_back(std::move(row));
            }
        }
    }
    if (m.kind == L"kb") {
        m.kb_title = jstr(root, "title");
        m.kb_value = jstr(root, "value");
        m.kb_max = static_cast<int>(jnum(root, "max", 0.0));
        if (const JVal* krows = root.find("keys")) {
            if (krows->type == JVal::Arr) {
                for (const auto& kr : krows->arr) {
                    if (kr.type != JVal::Arr)
                        continue;
                    std::vector<UiKey> row;
                    for (const auto& k : kr.arr) {
                        if (k.type != JVal::Obj)
                            continue;
                        UiKey key;
                        key.text = jstr(k, "t");
                        key.width = std::max(1, static_cast<int>(jnum(k, "w", 1.0)));
                        key.selected = jbool(k, "sel", false);
                        row.push_back(std::move(key));
                    }
                    m.kb_rows.push_back(std::move(row));
                }
            }
        }
    }
    out = std::move(m);
    return true;
}

// ---------------------------------------------------------------------------
// Driving HUD view-model sent by driftify.luau on the "driftify:hud" event.
// ---------------------------------------------------------------------------

enum class CardStyle {
    Drift,
    Speed,
    Notice,
    Trick,
    Tyres,
    Leaderboard,
};

struct UiLbRow {
    std::wstring rank;
    std::wstring name;
    std::wstring score;
    bool me = false;
};

struct UiHudCard {
    bool visible = false;
    std::wstring title;
    std::wstring value;
    std::vector<std::wstring> lines;
    // Notice-only fields (ignored by the drift and speedometer cards):
    // progress < 0 hides the progress bar, 0..1 draws it; tone picks the accent.
    float progress = -1.0f;
    std::wstring tone; // "info" | "ok" | "warn"
    // Full drift card (drift only, "full": true): slip angle vs target angle,
    // signed slip (nose vs travel direction, degrees), yaw rate (deg/s),
    // state 0 = in target / 1 = near limit / 2 = over target, rising = angle
    // still growing, assist = assist status line.
    bool full = false;
    float slip = -1.0f;
    float target = 38.0f;
    float ssl = 0.0f;
    float yaw = 0.0f;
    int state = 0;
    int rising = 0;
    std::wstring assist;
    // Tyre temperatures card (CardStyle::Tyres): FL, FR, RL, RR in deg C.
    float wheels[4] = {0.0f, 0.0f, 0.0f, 0.0f};
    // Leaderboard panel (CardStyle::Leaderboard): board title, your rank+score,
    // live/cached status and top rows (rank / name / score / own-row flag).
    std::wstring lb_board;
    std::wstring lb_you;
    std::wstring lb_status;
    std::wstring lb_message;
    std::vector<UiLbRow> lb_rows;
};

struct UiHudModel {
    UiHudCard drift;
    UiHudCard speed;
    UiHudCard notice;
    UiHudCard trick;
    UiHudCard tyres;
    UiHudCard leaderboard;
};

inline bool parse_hud_json(const std::string& json_text, UiHudModel& out)
{
    JVal root;
    if (!parse_json(json_text, root) || root.type != JVal::Obj)
        return false;
    UiHudModel m;
    const auto parse_card = [](const JVal& obj, UiHudCard& card) {
        card.visible = jbool(obj, "visible", false);
        card.title = jstr(obj, "title");
        card.value = jstr(obj, "value");
        card.lines.clear();
        if (const JVal* lines = obj.find("lines")) {
            if (lines->type == JVal::Arr)
                for (const auto& ln : lines->arr)
                    if (ln.type == JVal::Str)
                        card.lines.push_back(utf8_to_wide(ln.s));
        }
        card.progress = std::clamp(static_cast<float>(jnum(obj, "progress", -1.0)), -1.0f, 1.0f);
        card.tone = jstr(obj, "tone");
        card.full = jbool(obj, "full", false);
        card.slip = static_cast<float>(jnum(obj, "slip", -1.0));
        card.target = static_cast<float>(jnum(obj, "target", 38.0));
        card.ssl = static_cast<float>(jnum(obj, "ssl", 0.0));
        card.yaw = static_cast<float>(jnum(obj, "yaw", 0.0));
        card.state = static_cast<int>(jnum(obj, "state", 0.0));
        card.rising = jbool(obj, "rising", false) ? 1 : 0;
        card.assist = jstr(obj, "assist");
        if (const JVal* wh = obj.find("wheels")) {
            if (wh->type == JVal::Arr) {
                for (std::size_t i = 0; i < 4u && i < wh->arr.size(); ++i)
                    if (wh->arr[i].type == JVal::Num)
                        card.wheels[i] = static_cast<float>(wh->arr[i].n);
            }
        }
        card.lb_board = jstr(obj, "board");
        card.lb_you = jstr(obj, "you");
        card.lb_status = jstr(obj, "status");
        card.lb_message = jstr(obj, "message");
        card.lb_rows.clear();
        if (const JVal* lrows = obj.find("rows")) {
            if (lrows->type == JVal::Arr) {
                for (const auto& rr : lrows->arr) {
                    if (rr.type != JVal::Obj)
                        continue;
                    UiLbRow row;
                    row.rank = jstr(rr, "r");
                    row.name = jstr(rr, "n");
                    row.score = jstr(rr, "s");
                    row.me = jbool(rr, "me", false);
                    card.lb_rows.push_back(std::move(row));
                }
            }
        }
    };
    if (const JVal* d = root.find("drift"))
        parse_card(*d, m.drift);
    if (const JVal* s = root.find("speed"))
        parse_card(*s, m.speed);
    if (const JVal* n = root.find("notice"))
        parse_card(*n, m.notice);
    if (const JVal* t = root.find("trick"))
        parse_card(*t, m.trick);
    if (const JVal* ty = root.find("tyres"))
        parse_card(*ty, m.tyres);
    if (const JVal* lb = root.find("leaderboard"))
        parse_card(*lb, m.leaderboard);
    out = std::move(m);
    return true;
}

// ---------------------------------------------------------------------------
// Direct2D / DirectWrite renderer
// ---------------------------------------------------------------------------

class Renderer {
public:
    bool Init()
    {
        if (!d2d_) {
            if (FAILED(D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, IID_PPV_ARGS(&d2d_))))
                return false;
        }
        if (!dwrite_) {
            if (FAILED(DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory),
                                           reinterpret_cast<IUnknown**>(dwrite_.GetAddressOf()))))
                return false;
        }
        if (!wic_) {
            (void)CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
                                   IID_PPV_ARGS(&wic_));
        }
        return wic_ != nullptr;
    }

    void ResetScroll() noexcept
    {
        layout_key_.clear();
        scroll_first_ = 0;
    }

    // Draw the panel into an existing render target of size (w, h) pixels.
    // alpha fades the whole panel; slide_x shifts it horizontally (pixels).
    void Draw(ID2D1RenderTarget* rt, const UiModel& m, float w, float h, float s, float alpha, float slide_x)
    {
        if (!rt || !dwrite_)
            return;
        EnsureBrush(rt);
        if (!brush_)
            return;
        const float a = std::clamp(alpha, 0.0f, 1.0f);
        rt->SetTransform(D2D1::Matrix3x2F::Identity());
        rt->PushAxisAlignedClip(D2D1::RectF(0, 0, w, h), D2D1_ANTIALIAS_MODE_PER_PRIMITIVE);
        rt->SetTransform(D2D1::Matrix3x2F::Translation(slide_x, 0.0f));
        if (m.kind == L"kb")
            DrawKeyboard(rt, m, w, h, s, a);
        else
            DrawMenu(rt, m, w, h, s, a);
        rt->SetTransform(D2D1::Matrix3x2F::Identity());
        rt->PopAxisAlignedClip();
    }

    bool CreateBitmap(UINT w, UINT h, IWICBitmap** out)
    {
        if (!Init() || !wic_ || !out || w == 0 || h == 0)
            return false;
        Microsoft::WRL::ComPtr<IWICBitmap> bmp;
        if (FAILED(wic_->CreateBitmap(w, h, GUID_WICPixelFormat32bppPBGRA, WICBitmapCacheOnLoad, &bmp)))
            return false;
        *out = bmp.Detach();
        return true;
    }

    bool RenderToWic(const UiModel& m, IWICBitmap* target, UINT w, UINT h, float s, float alpha, bool backdrop)
    {
        if (!Init() || !target || w == 0 || h == 0)
            return false;
        ID2D1RenderTarget* rt = WicTarget(target, w, h);
        if (!rt)
            return false;
        rt->BeginDraw();
        rt->Clear(backdrop ? D2D1::ColorF(0.19f, 0.22f, 0.27f, 1.0f) : D2D1::ColorF(0, 0, 0, 0));
        if (backdrop) {
            // Preview-only stand-in for the game scene behind the side panel.
            const D2D1_GRADIENT_STOP stops[3] = {
                {0.0f, D2D1::ColorF(0.30f, 0.36f, 0.44f, 1.0f)},
                {0.55f, D2D1::ColorF(0.24f, 0.28f, 0.35f, 1.0f)},
                {1.0f, D2D1::ColorF(0.12f, 0.14f, 0.18f, 1.0f)},
            };
            Microsoft::WRL::ComPtr<ID2D1GradientStopCollection> cs;
            Microsoft::WRL::ComPtr<ID2D1LinearGradientBrush> gb;
            if (SUCCEEDED(rt->CreateGradientStopCollection(stops, 3, &cs)) &&
                SUCCEEDED(rt->CreateLinearGradientBrush(
                    D2D1::LinearGradientBrushProperties(D2D1::Point2F(0, 0),
                                                        D2D1::Point2F(static_cast<float>(w), static_cast<float>(h))),
                    cs.Get(), &gb))) {
                rt->FillRectangle(D2D1::RectF(0.0f, 0.0f, static_cast<float>(w), static_cast<float>(h)), gb.Get());
            }
        }
        Draw(rt, m, static_cast<float>(w), static_cast<float>(h), s, alpha, 0.0f);
        const HRESULT hr = rt->EndDraw();
        if (hr == D2DERR_RECREATE_TARGET)
            DropTarget(rt);
        return SUCCEEDED(hr);
    }

    // Draw one HUD card (drift meter, speedometer or startup/update notice) into
    // the target bitmap of size (w, h) pixels, transparent background, no backdrop.
    bool RenderCardToWic(const UiHudCard& card, CardStyle style, IWICBitmap* target, UINT w, UINT h, float s)
    {
        if (!Init() || !target || w == 0 || h == 0)
            return false;
        ID2D1RenderTarget* rt = WicTarget(target, w, h);
        if (!rt)
            return false;
        rt->BeginDraw();
        rt->Clear(D2D1::ColorF(0, 0, 0, 0));
        EnsureBrush(rt);
        DrawCard(rt, card, static_cast<float>(w), static_cast<float>(h), s, 1.0f, style);
        const HRESULT hr = rt->EndDraw();
        if (hr == D2DERR_RECREATE_TARGET)
            DropTarget(rt);
        return SUCCEEDED(hr);
    }

    // Save a WIC bitmap as PNG (preview / tests).
    bool SavePng(IWICBitmapSource* src, const wchar_t* path)
    {
        if (!Init() || !wic_ || !src)
            return false;
        Microsoft::WRL::ComPtr<IWICStream> stream;
        Microsoft::WRL::ComPtr<IWICBitmapEncoder> encoder;
        Microsoft::WRL::ComPtr<IWICBitmapFrameEncode> frame;
        if (FAILED(wic_->CreateStream(&stream)) ||
            FAILED(stream->InitializeFromFilename(path, GENERIC_WRITE)) ||
            FAILED(wic_->CreateEncoder(GUID_ContainerFormatPng, nullptr, &encoder)) ||
            FAILED(encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache)) ||
            FAILED(encoder->CreateNewFrame(&frame, nullptr)) ||
            FAILED(frame->Initialize(nullptr)))
            return false;
        UINT w = 0, h = 0;
        if (FAILED(src->GetSize(&w, &h)))
            return false;
        Microsoft::WRL::ComPtr<IWICFormatConverter> conv;
        if (FAILED(wic_->CreateFormatConverter(&conv)) ||
            FAILED(conv->Initialize(src, GUID_WICPixelFormat32bppBGRA, WICBitmapDitherTypeNone, nullptr, 0.0,
                                    WICBitmapPaletteTypeCustom)))
            return false;
        if (FAILED(frame->SetSize(w, h)))
            return false;
        WICPixelFormatGUID fmt = GUID_WICPixelFormat32bppBGRA;
        if (FAILED(frame->SetPixelFormat(&fmt)))
            return false;
        if (FAILED(frame->WriteSource(conv.Get(), nullptr)) ||
            FAILED(frame->Commit()) ||
            FAILED(encoder->Commit()))
            return false;
        return true;
    }

private:
    // ------------------------------------------------------------------ helpers

    static D2D1_COLOR_F Col(uint32_t rgb, float alpha, float fade = 1.0f) noexcept
    {
        auto ch = [](uint32_t v) { return static_cast<float>(v & 0xFFu) / 255.0f; };
        return D2D1::ColorF(ch(rgb >> 16), ch(rgb >> 8), ch(rgb), std::clamp(alpha * fade, 0.0f, 1.0f));
    }

    // WIC render targets are not cheap to create (Direct2D sets up a software
    // rasterizer per target), and the HUD used to create and throw one away on
    // every card repaint (~15 per second while drifting). Keep up to four of
    // them keyed by target bitmap + pixel size: the menu uses one, the drift
    // card one and the speedometer card one.
    struct CachedTarget {
        IWICBitmap* target = nullptr;
        UINT w = 0, h = 0;
        Microsoft::WRL::ComPtr<ID2D1RenderTarget> rt;
    };
    CachedTarget target_cache_[8];
    int target_next_ = 0;

    ID2D1RenderTarget* WicTarget(IWICBitmap* target, UINT w, UINT h)
    {
        for (auto& c : target_cache_) {
            if (c.rt && c.target == target && c.w == w && c.h == h)
                return c.rt.Get();
        }
        CachedTarget& slot = target_cache_[target_next_];
        target_next_ = (target_next_ + 1) & 7;
        slot.rt.Reset();
        slot.target = nullptr;
        slot.w = slot.h = 0;
        // A brush belongs to the render target that created it; drop it so it
        // does not keep the previous target alive.
        brush_.Reset();
        brush_rt_ = nullptr;
        const D2D1_RENDER_TARGET_PROPERTIES props = D2D1::RenderTargetProperties(
            D2D1_RENDER_TARGET_TYPE_DEFAULT,
            D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED),
            96.0f, 96.0f);
        if (FAILED(d2d_->CreateWicBitmapRenderTarget(target, props, &slot.rt)))
            return nullptr;
        slot.rt->SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
        slot.target = target;
        slot.w = w;
        slot.h = h;
        return slot.rt.Get();
    }

    void DropTarget(ID2D1RenderTarget* rt) noexcept
    {
        for (auto& c : target_cache_) {
            if (c.rt.Get() == rt) {
                c.rt.Reset();
                c.target = nullptr;
                c.w = c.h = 0;
            }
        }
        brush_.Reset();
        brush_rt_ = nullptr;
    }

    void EnsureBrush(ID2D1RenderTarget* rt)
    {
        if (brush_rt_ == rt && brush_)
            return;
        brush_.Reset();
        if (FAILED(rt->CreateSolidColorBrush(D2D1::ColorF(1, 1, 1, 1), &brush_)))
            return;
        brush_rt_ = rt;
    }

    IDWriteTextFormat* Format(float px, int weight, bool wrap, DWRITE_TEXT_ALIGNMENT align)
    {
        if (px < 6.0f)
            px = 6.0f;
        if (px > 120.0f)
            px = 120.0f;
        const int key = static_cast<int>(std::lround(px * 20.0f)) * 64 +
                        (weight / 50) * 8 + (wrap ? 4 : 0) + static_cast<int>(align);
        auto it = formats_.find(key);
        if (it != formats_.end())
            return it->second.Get();
        Microsoft::WRL::ComPtr<IDWriteTextFormat> fmt;
        if (FAILED(dwrite_->CreateTextFormat(L"Bahnschrift", nullptr,
                                             static_cast<DWRITE_FONT_WEIGHT>(weight),
                                             DWRITE_FONT_STYLE_NORMAL,
                                             DWRITE_FONT_STRETCH_SEMI_CONDENSED,
                                             px, L"en-us", &fmt)))
            return nullptr;
        fmt->SetParagraphAlignment(wrap ? DWRITE_PARAGRAPH_ALIGNMENT_NEAR
                                        : DWRITE_PARAGRAPH_ALIGNMENT_CENTER);
        fmt->SetTextAlignment(align);
        if (wrap) {
            fmt->SetWordWrapping(DWRITE_WORD_WRAPPING_WRAP);
        } else {
            fmt->SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP);
            Microsoft::WRL::ComPtr<IDWriteInlineObject> sign;
            if (SUCCEEDED(dwrite_->CreateEllipsisTrimmingSign(fmt.Get(), &sign))) {
                DWRITE_TRIMMING trim{DWRITE_TRIMMING_GRANULARITY_CHARACTER, 0, 0};
                fmt->SetTrimming(&trim, sign.Get());
            }
        }
        auto* raw = fmt.Get();
        formats_.emplace(key, std::move(fmt));
        return raw;
    }

    void Text(ID2D1RenderTarget* rt, const std::wstring& t, float x, float y, float w, float h,
              float px, int weight, DWRITE_TEXT_ALIGNMENT align, D2D1_COLOR_F color,
              bool wrap = false, DWRITE_TEXT_ALIGNMENT wrap_align = DWRITE_TEXT_ALIGNMENT_LEADING)
    {
        if (t.empty() || w <= 0.0f || h <= 0.0f)
            return;
        IDWriteTextFormat* fmt = Format(px, weight, wrap, wrap ? wrap_align : align);
        if (!fmt)
            return;
        brush_->SetColor(color);
        rt->DrawText(t.c_str(), static_cast<UINT32>(t.size()), fmt,
                     D2D1::RectF(x, y, x + w, y + h), brush_.Get(), D2D1_DRAW_TEXT_OPTIONS_CLIP);
    }

    float TextWidth(const std::wstring& t, float px, int weight)
    {
        if (t.empty())
            return 0.0f;
        IDWriteTextFormat* fmt = Format(px, weight, false, DWRITE_TEXT_ALIGNMENT_LEADING);
        if (!fmt)
            return static_cast<float>(t.size()) * px * 0.5f;
        Microsoft::WRL::ComPtr<IDWriteTextLayout> layout;
        if (FAILED(dwrite_->CreateTextLayout(t.c_str(), static_cast<UINT32>(t.size()), fmt, 4096.0f, 256.0f,
                                             &layout)))
            return static_cast<float>(t.size()) * px * 0.5f;
        DWRITE_TEXT_METRICS tm{};
        layout->GetMetrics(&tm);
        return tm.widthIncludingTrailingWhitespace;
    }

    void Fill(ID2D1RenderTarget* rt, float x, float y, float w, float h, D2D1_COLOR_F c)
    {
        if (w <= 0.0f || h <= 0.0f)
            return;
        brush_->SetColor(c);
        rt->FillRectangle(D2D1::RectF(x, y, x + w, y + h), brush_.Get());
    }

    void Round(ID2D1RenderTarget* rt, float x, float y, float w, float h, float r, D2D1_COLOR_F c)
    {
        if (w <= 0.0f || h <= 0.0f)
            return;
        brush_->SetColor(c);
        rt->FillRoundedRectangle(D2D1::RoundedRect(D2D1::RectF(x, y, x + w, y + h), r, r), brush_.Get());
    }

    void RoundStroke(ID2D1RenderTarget* rt, float x, float y, float w, float h, float r, float thickness,
                     D2D1_COLOR_F c)
    {
        if (w <= 0.0f || h <= 0.0f)
            return;
        brush_->SetColor(c);
        rt->DrawRoundedRectangle(D2D1::RoundedRect(D2D1::RectF(x, y, x + w, y + h), r, r), brush_.Get(),
                                 std::max(1.0f, thickness));
    }

    void Line(ID2D1RenderTarget* rt, float x0, float y0, float x1, float y1, float thick, D2D1_COLOR_F c)
    {
        brush_->SetColor(c);
        rt->DrawLine(D2D1::Point2F(x0, y0), D2D1::Point2F(x1, y1), brush_.Get(), std::max(1.0f, thick));
    }

    // Straight arrow (x0,y0) -> (x1,y1) with a V head of the given length.
    void Arrow(ID2D1RenderTarget* rt, float x0, float y0, float x1, float y1, float thick, float head, D2D1_COLOR_F c)
    {
        Line(rt, x0, y0, x1, y1, thick, c);
        const float dx = x1 - x0;
        const float dy = y1 - y0;
        const float len = std::sqrt(dx * dx + dy * dy);
        if (len < 0.001f)
            return;
        const float ux = dx / len;
        const float uy = dy / len;
        const float ca = 0.5f; // half-angle 60 deg
        const float sa = 0.8660254f;
        Line(rt, x1, y1, x1 - head * (ux * ca - uy * sa), y1 - head * (ux * sa + uy * ca), thick, c);
        Line(rt, x1, y1, x1 - head * (ux * ca + uy * sa), y1 - head * (-ux * sa + uy * ca), thick, c);
    }

    // ------------------------------------------------------------------ hud card

    // Right-edge leaderboard panel (CardStyle::Leaderboard), same visual style
    // as the left menu panel and matching its height/vertical position.
    void DrawLeaderboardCard(ID2D1RenderTarget* rt, const UiHudCard& c, float W, float H, float s, float a)
    {
        const float panel_r = 9.0f * s;
        Round(rt, 0, 0, W, H, panel_r, Col(0x0A0C10, 0.88f, a));
        RoundStroke(rt, 0.5f, 0.5f, W - 1.0f, H - 1.0f, panel_r, 1.0f * s, Col(0xFFFFFF, 0.13f, a));
        const float pad = 26.0f * s;
        const float inner_w = W - pad * 2.0f;
        float y = 22.0f * s;
        Text(rt, L"DRIFTIFY LEADERBOARD", pad, y, inner_w, 15.0f * s, 11.5f * s, 700,
             DWRITE_TEXT_ALIGNMENT_LEADING, Col(0x8E96A0, 0.95f, a));
        // Live / cached status on the right of the eyebrow.
        bool live = c.lb_status.rfind(L"LIVE", 0) == 0;
        Text(rt, c.lb_status, pad, y, inner_w, 15.0f * s, 10.5f * s, 600,
             DWRITE_TEXT_ALIGNMENT_TRAILING, Col(live ? 0x7FE0A2 : 0xF2B84B, 0.98f, a));
        y += 18.0f * s;
        Text(rt, c.lb_board, pad, y, inner_w, 38.0f * s, 27.0f * s, 700,
             DWRITE_TEXT_ALIGNMENT_LEADING, Col(0xF5F6F8, 1.0f, a));
        y += 42.0f * s;
        Fill(rt, pad, y, inner_w, 1.0f, Col(0xFFFFFF, 0.10f, a));
        y += 14.0f * s;
        // Your position and score at the top.
        Text(rt, L"YOUR RANK", pad, y, inner_w, 15.0f * s, 11.0f * s, 700,
             DWRITE_TEXT_ALIGNMENT_LEADING, Col(0x8E96A0, 0.95f, a));
        y += 16.0f * s;
        Text(rt, c.lb_you, pad, y, inner_w, 34.0f * s, 21.0f * s, 700,
             DWRITE_TEXT_ALIGNMENT_LEADING, Col(0xF5F6F8, 1.0f, a));
        y += 42.0f * s;
        Fill(rt, pad, y, inner_w, 1.0f, Col(0xFFFFFF, 0.10f, a));
        y += 10.0f * s;

        // List: clipped above the admin message footer (or to the panel bottom).
        const bool has_msg = !c.lb_message.empty();
        const float foot_h = has_msg ? 74.0f * s : 0.0f;
        const float list_top = y;
        const float list_bottom = H - (has_msg ? foot_h + 4.0f * s : 16.0f * s);
        if (list_bottom > list_top) {
            rt->PushAxisAlignedClip(D2D1::RectF(0.0f, list_top, W, list_bottom),
                                    D2D1_ANTIALIAS_MODE_PER_PRIMITIVE);
            if (c.lb_rows.empty()) {
                Text(rt, L"No scores yet - bank a drift!", pad, list_top + 18.0f * s, inner_w, 24.0f * s,
                     14.0f * s, 400, DWRITE_TEXT_ALIGNMENT_CENTER, Col(0x8E96A0, 0.98f, a));
            } else {
                const float row_h = 36.0f * s;
                const float rank_w = 48.0f * s;
                float ry = list_top + 2.0f * s;
                for (const auto& row : c.lb_rows) {
                    if (ry + row_h > list_bottom + 0.5f)
                        break;
                    if (row.me) {
                        Round(rt, pad - 8.0f * s, ry + 2.0f * s, inner_w + 16.0f * s, row_h - 4.0f * s,
                              5.0f * s, Col(0xFFFFFF, 0.10f, a));
                        Round(rt, pad - 8.0f * s, ry + 7.0f * s, 3.0f * s, row_h - 14.0f * s,
                              1.5f * s, Col(0x7FE0A2, 0.98f, a));
                    }
                    const float text_y = ry + 7.0f * s;
                    Text(rt, row.rank, pad, text_y, rank_w, 22.0f * s, 13.5f * s, 700,
                         DWRITE_TEXT_ALIGNMENT_LEADING,
                         Col(row.me ? 0x7FE0A2 : 0x8E96A0, 0.98f, a));
                    Text(rt, row.name, pad + rank_w, text_y, inner_w - rank_w - 120.0f * s, 22.0f * s,
                         15.0f * s, 600, DWRITE_TEXT_ALIGNMENT_LEADING,
                         Col(row.me ? 0xFFFFFF : 0xE9EBEE, 0.98f, a));
                    Text(rt, row.score, pad, text_y, inner_w, 22.0f * s, 14.0f * s, 700,
                         DWRITE_TEXT_ALIGNMENT_TRAILING, Col(0xF5F6F8, 0.98f, a));
                    ry += row_h;
                }
            }
            rt->PopAxisAlignedClip();
        }
        if (has_msg) {
            const float sep_y = H - foot_h;
            Fill(rt, pad, sep_y, inner_w, 1.0f, Col(0xFFFFFF, 0.10f, a));
            Text(rt, L"NOTICE", pad, sep_y + 8.0f * s, inner_w, 14.0f * s, 10.5f * s, 700,
                 DWRITE_TEXT_ALIGNMENT_LEADING, Col(0x8E96A0, 0.95f, a));
            Text(rt, c.lb_message, pad, sep_y + 22.0f * s, inner_w, 46.0f * s, 12.5f * s, 600,
                 DWRITE_TEXT_ALIGNMENT_LEADING, Col(0xF2B84B, 0.98f, a), true,
                 DWRITE_TEXT_ALIGNMENT_LEADING);
        }
    }

    void DrawCard(ID2D1RenderTarget* rt, const UiHudCard& c, float W, float H, float s, float a, CardStyle style)
    {
        if (style == CardStyle::Leaderboard) {
            DrawLeaderboardCard(rt, c, W, H, s, a);
            return;
        }
        if (style == CardStyle::Tyres) {
            DrawTyresCard(rt, c, W, H, s, a);
            return;
        }
        if (style == CardStyle::Notice) {
            DrawNoticeCard(rt, c, W, H, s, a);
            return;
        }
        if (style == CardStyle::Trick) {
            DrawTrickCard(rt, c, W, H, s, a);
            return;
        }
        if (style == CardStyle::Drift && c.full) {
            DrawDriftCard(rt, c, W, H, s, a);
            return;
        }
        const bool speed = style == CardStyle::Speed;
        (void)H;
        const float r = 8.0f * s;
        Round(rt, 0, 0, W, H, r, Col(0x0A0C10, 0.84f, a));
        RoundStroke(rt, 0.5f, 0.5f, W - 1.0f, H - 1.0f, r, 1.0f * s, Col(0xFFFFFF, 0.13f, a));
        const float pad = 20.0f * s;
        const float inner_w = W - pad * 2.0f;
        // Eyebrow / title.
        Text(rt, c.title, pad, 11.0f * s, inner_w, 14.0f * s, 11.0f * s, 700,
             DWRITE_TEXT_ALIGNMENT_LEADING, Col(0x8E96A0, 0.98f, a));
        // Big value.
        const float val_px = (speed ? 26.0f : 23.0f) * s;
        Text(rt, c.value, pad, 27.0f * s, inner_w, 34.0f * s, val_px, 700,
             DWRITE_TEXT_ALIGNMENT_LEADING, Col(0xF5F6F8, 1.0f, a));
        // Detail lines.
        float y = 63.0f * s;
        const float line_h = 16.0f * s;
        for (const auto& ln : c.lines) {
            if (ln.empty())
                continue;
            if (y + line_h + 4.0f * s > H - 6.0f * s)
                break;
            Text(rt, ln, pad, y, inner_w, line_h, 12.5f * s, 400,
                 DWRITE_TEXT_ALIGNMENT_LEADING, Col(0xA9B0B9, 0.98f, a));
            y += 16.0f * s;
        }
    }

    // Full drift card (Options > Full drift HUD ON, 400 x 210 design units):
    // points, slip-angle bar vs the nose target (green / amber / red zones),
    // nose-vs-travel arrows with a yaw rotation arc, details and assist line.
    // Same colour scheme as the rest of the HUD.
    void DrawDriftCard(ID2D1RenderTarget* rt, const UiHudCard& c, float W, float H, float s, float a)
    {
        (void)H;
        const float r = 8.0f * s;
        Round(rt, 0, 0, W, H, r, Col(0x0A0C10, 0.84f, a));
        RoundStroke(rt, 0.5f, 0.5f, W - 1.0f, H - 1.0f, r, 1.0f * s, Col(0xFFFFFF, 0.13f, a));
        const float pad = 18.0f * s;
        const float inner_w = W - pad * 2.0f;
        uint32_t state_rgb = 0x46D39A;
        const wchar_t* state_txt = L"IN TARGET";
        if (c.state == 1) {
            state_rgb = 0xF2B84B;
            state_txt = L"NEAR LIMIT";
        } else if (c.state == 2) {
            state_rgb = 0xF26D6D;
            state_txt = c.rising ? L"ROTATION" : L"OVER TARGET";
        }
        Text(rt, c.title, pad, 10.0f * s, inner_w * 0.5f, 14.0f * s, 11.0f * s, 700,
             DWRITE_TEXT_ALIGNMENT_LEADING, Col(0x8E96A0, 0.98f, a));
        if (c.slip >= 0.0f) {
            const float st_px = 10.5f * s;
            const float st_w = TextWidth(state_txt, st_px, 700) + 18.0f * s;
            const float st_x = W - pad - st_w;
            if (c.state == 2)
                Round(rt, st_x, 8.0f * s, st_w, 17.0f * s, 8.5f * s, Col(0xF26D6D, 0.94f, a));
            Text(rt, state_txt, st_x, 8.0f * s, st_w, 17.0f * s, st_px, 700, DWRITE_TEXT_ALIGNMENT_CENTER,
                 c.state == 2 ? Col(0x0A0C10, 1.0f, a) : Col(state_rgb, 0.98f, a));
        }
        Text(rt, c.value, pad, 23.0f * s, inner_w, 30.0f * s, 23.0f * s, 700,
             DWRITE_TEXT_ALIGNMENT_LEADING, Col(0xF5F6F8, 1.0f, a));
        if (c.slip >= 0.0f) {
            const float target = std::clamp(c.target, 5.0f, 80.0f);
            const float slip = c.slip;
            const float bar_y = 78.0f * s;
            const float bar_h = 8.0f * s;
            const float max_deg = 90.0f;
            wchar_t lb[48]{};
            std::swprintf(lb, 48, L"SLIP %.0f\u00B0", static_cast<double>(slip));
            Text(rt, lb, pad, 55.0f * s, inner_w * 0.6f, 18.0f * s, 14.0f * s, 700,
                 DWRITE_TEXT_ALIGNMENT_LEADING, Col(state_rgb, 0.98f, a));
            std::swprintf(lb, 48, L"TARGET %.0f\u00B0", static_cast<double>(target));
            Text(rt, lb, pad + inner_w * 0.4f, 58.0f * s, inner_w * 0.6f, 15.0f * s, 10.5f * s, 600,
                 DWRITE_TEXT_ALIGNMENT_TRAILING, Col(0x8E96A0, 0.98f, a));
            auto xdeg = [&](float d) {
                return pad + inner_w * std::clamp(d / max_deg, 0.0f, 1.0f);
            };
            const float x_t = xdeg(target);
            const float x_a = xdeg(target + 8.0f);
            Round(rt, pad, bar_y, inner_w, bar_h, bar_h * 0.5f, Col(0xFFFFFF, 0.10f, a));
            Round(rt, pad, bar_y, std::max(bar_h, x_t - pad), bar_h, bar_h * 0.5f, Col(0x46D39A, 0.52f, a));
            Fill(rt, x_t, bar_y, std::max(0.0f, x_a - x_t), bar_h, Col(0xF2B84B, 0.55f, a));
            Fill(rt, x_a, bar_y, std::max(0.0f, pad + inner_w - x_a), bar_h, Col(0xF26D6D, 0.48f, a));
            Fill(rt, x_t - 1.0f * s, bar_y - 3.5f * s, 2.0f * s, bar_h + 7.0f * s, Col(0xF5F6F8, 0.85f, a));
            const float xm = xdeg(slip);
            Round(rt, xm - 2.5f * s, bar_y - 4.5f * s, 5.0f * s, bar_h + 9.0f * s, 2.5f * s,
                  Col(0xF5F6F8, 1.0f, a));
        }
        // Nose-vs-travel diagram: white = where the nose points, blue = where
        // the car is actually going (rotated by the signed slip), amber arc =
        // which way the nose is rotating (yaw).
        {
            const float cx = pad + 34.0f * s;
            const float cy = 134.0f * s;
            const float rad = 27.0f * s;
            RoundStroke(rt, cx - rad - 4.0f * s, cy - rad - 4.0f * s, (rad + 4.0f * s) * 2.0f,
                        (rad + 4.0f * s) * 2.0f, rad + 4.0f * s, 1.0f * s, Col(0xFFFFFF, 0.12f, a));
            Arrow(rt, cx, cy, cx, cy - 21.0f * s, 3.0f * s, 7.5f * s, Col(0xF5F6F8, 0.98f, a));
            const float ang = c.ssl * 3.14159265f / 180.0f;
            Arrow(rt, cx, cy, cx - std::sin(ang) * 19.0f * s, cy - std::cos(ang) * 19.0f * s, 2.5f * s, 6.5f * s,
                  Col(0x5AA7FF, 0.98f, a));
            if (std::fabs(c.yaw) >= 8.0f) {
                const float rr = rad + 2.0f * s;
                const float a0 = c.yaw > 0.0f ? 0.7f : -0.7f;
                const float a1 = -a0;
                float px = cx + std::sin(a0) * rr;
                float py = cy - std::cos(a0) * rr;
                for (int i = 1; i <= 10; ++i) {
                    const float t = a0 + (a1 - a0) * (static_cast<float>(i) / 10.0f);
                    const float qx = cx + std::sin(t) * rr;
                    const float qy = cy - std::cos(t) * rr;
                    Line(rt, px, py, qx, qy, 2.5f * s, Col(0xF2B84B, 0.95f, a));
                    px = qx;
                    py = qy;
                }
                const float sd = c.yaw > 0.0f ? -1.0f : 1.0f;
                Arrow(rt, px, py, px + sd * std::cos(a1) * 6.0f * s, py + sd * std::sin(a1) * 6.0f * s, 2.5f * s,
                      5.5f * s, Col(0xF2B84B, 0.95f, a));
            }
            float dy = 100.0f * s;
            const float tx = pad + 80.0f * s;
            for (const auto& ln : c.lines) {
                if (ln.empty())
                    continue;
                if (dy > 150.0f * s)
                    break;
                Text(rt, ln, tx, dy, inner_w - 80.0f * s, 15.0f * s, 12.0f * s, 400,
                     DWRITE_TEXT_ALIGNMENT_LEADING, Col(0xA9B0B9, 0.98f, a));
                dy += 15.5f * s;
            }
        }
        if (!c.assist.empty()) {
            Fill(rt, pad, 177.0f * s, inner_w, 1.0f * s, Col(0xFFFFFF, 0.08f, a));
            Text(rt, c.assist, pad, 182.0f * s, inner_w, 16.0f * s, 11.5f * s, 700,
                 DWRITE_TEXT_ALIGNMENT_LEADING, Col(0x5AA7FF, 0.95f, a));
        }
    }

    // Tyre temperatures card (300 x 92 design units, stacked above the
    // speedometer): title + overall state label and four wheel columns with
    // integer deg C, a colour by temperature (blue cold, green optimal, amber
    // hot, red greasy) and a 20..140 C bar.
    void DrawTyresCard(ID2D1RenderTarget* rt, const UiHudCard& c, float W, float H, float s, float a)
    {
        (void)H;
        const float r = 8.0f * s;
        Round(rt, 0, 0, W, H, r, Col(0x0A0C10, 0.84f, a));
        RoundStroke(rt, 0.5f, 0.5f, W - 1.0f, H - 1.0f, r, 1.0f * s, Col(0xFFFFFF, 0.13f, a));
        const float pad = 16.0f * s;
        const float inner_w = W - pad * 2.0f;
        Text(rt, c.title.empty() ? std::wstring(L"TYRES") : c.title, pad, 8.0f * s, inner_w * 0.5f,
             14.0f * s, 10.5f * s, 700, DWRITE_TEXT_ALIGNMENT_LEADING, Col(0x8E96A0, 0.98f, a));
        uint32_t st_rgb = 0x5AA7FF;
        if (c.value == L"OPTIMAL")
            st_rgb = 0x46D39A;
        else if (c.value == L"WARMING")
            st_rgb = 0x6FB7FF;
        else if (c.value == L"HOT")
            st_rgb = 0xF2B84B;
        else if (c.value == L"GREASY")
            st_rgb = 0xF26D6D;
        if (!c.value.empty())
            Text(rt, c.value, pad, 8.0f * s, inner_w, 14.0f * s, 10.5f * s, 700,
                 DWRITE_TEXT_ALIGNMENT_TRAILING, Col(st_rgb, 0.98f, a));
        static const wchar_t* const kNames[4] = {L"FL", L"FR", L"RL", L"RR"};
        const float col_w = inner_w / 4.0f;
        const float bar_y = 66.0f * s;
        const float bar_h = 5.0f * s;
        for (int i = 0; i < 4; ++i) {
            const float t = c.wheels[i];
            uint32_t rgb = 0x46D39A;
            if (t < 68.0f)
                rgb = 0x5AA7FF;
            else if (t > 112.0f)
                rgb = 0xF26D6D;
            else if (t > 100.0f)
                rgb = 0xF2B84B;
            const float x = pad + col_w * static_cast<float>(i);
            Text(rt, kNames[i], x, 27.0f * s, col_w - 6.0f * s, 12.0f * s, 9.5f * s, 700,
                 DWRITE_TEXT_ALIGNMENT_LEADING, Col(0x8E96A0, 0.98f, a));
            wchar_t tb[16]{};
            std::swprintf(tb, 16, L"%.0f\u00B0", static_cast<double>(t));
            Text(rt, tb, x, 39.0f * s, col_w - 6.0f * s, 22.0f * s, 15.0f * s, 700,
                 DWRITE_TEXT_ALIGNMENT_LEADING, Col(rgb, 1.0f, a));
            const float bw = col_w - 8.0f * s;
            Round(rt, x, bar_y, bw, bar_h, bar_h * 0.5f, Col(0xFFFFFF, 0.10f, a));
            const float p = std::clamp((t - 20.0f) / 120.0f, 0.0f, 1.0f);
            if (p > 0.0f) {
                const float fw = std::min(bw, std::max(bar_h, bw * p));
                Round(rt, x, bar_y, fw, bar_h, bar_h * 0.5f, Col(rgb, 0.92f, a));
            }
        }
    }

    // Trick popup at the top-centre (below the compass): big bold text only
    // with a soft shadow, no box, so it never covers the road.
    void DrawTrickCard(ID2D1RenderTarget* rt, const UiHudCard& c, float W, float H, float s, float a)
    {
        (void)H;
        if (c.value.empty())
            return;
        const float off = 1.6f * s;
        const D2D1_COLOR_F sh = Col(0x000000, 0.55f, a);
        const std::wstring eyebrow = c.title.empty() ? L"TRICK" : c.title;
        const float ex_px = 11.5f * s;
        const float val_px = 30.0f * s;
        Text(rt, eyebrow, off, off, W, 14.0f * s, ex_px, 700, DWRITE_TEXT_ALIGNMENT_CENTER, sh);
        Text(rt, eyebrow, 0.0f, 0.0f, W, 14.0f * s, ex_px, 700, DWRITE_TEXT_ALIGNMENT_CENTER,
             Col(0xF2B84B, 0.98f, a));
        Text(rt, c.value, off, 15.0f * s + off, W, 44.0f * s, val_px, 800, DWRITE_TEXT_ALIGNMENT_CENTER, sh);
        Text(rt, c.value, 0.0f, 15.0f * s, W, 44.0f * s, val_px, 800, DWRITE_TEXT_ALIGNMENT_CENTER,
             Col(0xF5F6F8, 1.0f, a));
        const float tw = std::min(TextWidth(c.value, val_px, 800) + 30.0f * s, W - 40.0f * s);
        Round(rt, (W - tw) * 0.5f, 61.0f * s, tw, 2.5f * s, 1.25f * s, Col(0xF2B84B, 0.90f, a));
    }

    // Startup / update notice: a wider card with a coloured accent rail, an
    // optional progress bar (loading) and up to two detail lines.
    void DrawNoticeCard(ID2D1RenderTarget* rt, const UiHudCard& c, float W, float H, float s, float a)
    {
        uint32_t accent_rgb = 0x8E96A0;
        if (c.tone == L"ok")
            accent_rgb = 0x46D39A; // loaded / ready
        else if (c.tone == L"warn")
            accent_rgb = 0xF2B84B; // update available
        else if (c.tone == L"info" || c.tone.empty())
            accent_rgb = 0x5AA7FF; // loading

        const float r = 10.0f * s;
        Round(rt, 0, 0, W, H, r, Col(0x090B10, 0.92f, a));
        RoundStroke(rt, 0.5f, 0.5f, W - 1.0f, H - 1.0f, r, 1.0f * s, Col(0xFFFFFF, 0.16f, a));
        // Accent rail inset on the left edge.
        Round(rt, 1.0f * s, 14.0f * s, 4.0f * s, H - 28.0f * s, 2.0f * s, Col(accent_rgb, 0.98f, a));

        const float pad = 26.0f * s;
        const float inner_w = W - pad - 22.0f * s;
        // Eyebrow / title.
        Text(rt, c.title, pad, 13.0f * s, inner_w, 15.0f * s, 11.0f * s, 700,
             DWRITE_TEXT_ALIGNMENT_LEADING, Col(accent_rgb, 0.98f, a));
        // Big value.
        Text(rt, c.value, pad, 32.0f * s, inner_w, 36.0f * s, 26.0f * s, 700,
             DWRITE_TEXT_ALIGNMENT_LEADING, Col(0xF5F6F8, 1.0f, a));

        const bool has_progress = c.progress >= 0.0f;
        const float bar_h = 6.0f * s;
        const float bar_y = H - 24.0f * s;
        const float pct_w = 44.0f * s;
        const float bar_w = std::max(inner_w - pct_w, 60.0f * s);
        const float line_h = 18.0f * s;
        const float lines_bottom = has_progress ? (bar_y - 8.0f * s) : (H - 10.0f * s);
        float y = 70.0f * s;
        for (const auto& ln : c.lines) {
            if (ln.empty())
                continue;
            if (y + line_h > lines_bottom + 1.0f * s)
                break;
            Text(rt, ln, pad, y, inner_w, line_h, 13.5f * s, 400,
                 DWRITE_TEXT_ALIGNMENT_LEADING, Col(0xB9C1CB, 0.98f, a));
            y += line_h;
        }

        if (has_progress) {
            const float p = std::clamp(c.progress, 0.0f, 1.0f);
            Round(rt, pad, bar_y, bar_w, bar_h, bar_h * 0.5f, Col(0xFFFFFF, 0.11f, a));
            if (p > 0.0f) {
                const float fill = std::max(bar_h, bar_w * p);
                Round(rt, pad, bar_y, fill, bar_h, bar_h * 0.5f, Col(accent_rgb, 0.98f, a));
            }
            wchar_t pct[16]{};
            std::swprintf(pct, 16, L"%d%%", static_cast<int>(std::lround(p * 100.0f)));
            Text(rt, pct, W - 22.0f * s - pct_w, bar_y - 7.0f * s, pct_w, 20.0f * s, 12.0f * s, 700,
                 DWRITE_TEXT_ALIGNMENT_TRAILING, Col(accent_rgb, 0.98f, a));
        }
    }

    // ------------------------------------------------------------------ menu

    void DrawMenu(ID2D1RenderTarget* rt, const UiModel& m, float W, float H, float s, float a)
    {
        (void)H;
        // Panel background, border and top accent.
        const float panel_r = 9.0f * s;
        Round(rt, 0, 0, W, H, panel_r, Col(0x0A0C10, 0.88f, a));
        RoundStroke(rt, 0.5f, 0.5f, W - 1.0f, H - 1.0f, panel_r, 1.0f * s, Col(0xFFFFFF, 0.13f, a));

        const float pad = 26.0f * s;
        const float inner_w = W - pad * 2.0f;
        const bool has_tabs = !m.tabs.empty() && m.kind == L"page";
        bool has_overline = !m.overline.empty() && m.kind != L"page" && !has_tabs;

        // Header: title + optional overline / tabs.
        float y = 22.0f * s;
        if (has_overline) {
            Text(rt, m.overline, pad, y, inner_w, 15.0f * s, 12.0f * s, 700,
                 DWRITE_TEXT_ALIGNMENT_LEADING, Col(0x8E96A0, 0.95f, a));
            y += 15.0f * s;
        }
        const float title_px = (has_overline ? 30.0f : 33.0f) * s;
        const float title_h = 42.0f * s;
        Text(rt, m.title, pad, y, inner_w, title_h, title_px, 700, DWRITE_TEXT_ALIGNMENT_LEADING,
             Col(0xF5F6F8, 1.0f, a));
        y += title_h;

        float tab_scale_x = 1.0f;
        if (has_tabs) {
            y += 2.0f * s;
            const float tab_px = 15.0f * s;
            const float gap = 20.0f * s;
            std::vector<float> widths;
            float total = 0.0f;
            for (size_t i = 0; i < m.tabs.size(); ++i) {
                const float tw = TextWidth(m.tabs[i], tab_px, 600);
                widths.push_back(tw);
                total += tw + (i + 1 < m.tabs.size() ? gap : 0.0f);
            }
            // Squeeze gaps when the tab strip is wider than the panel.
            if (total > inner_w && m.tabs.size() > 1) {
                const float sum = total - gap * static_cast<float>(m.tabs.size() - 1);
                const float g2 = std::max(8.0f * s, (inner_w - sum) / static_cast<float>(m.tabs.size() - 1));
                total = sum + g2 * static_cast<float>(m.tabs.size() - 1);
                tab_scale_x = g2 / gap;
            }
            const float gap_eff = gap * tab_scale_x;
            const float tab_h = 30.0f * s;
            float tx = pad;
            for (size_t i = 0; i < m.tabs.size(); ++i) {
                const bool active = static_cast<int>(i) == m.tab;
                Text(rt, m.tabs[i], tx, y, widths[i] + 6.0f * s, tab_h, tab_px, 600,
                     DWRITE_TEXT_ALIGNMENT_LEADING, Col(active ? 0xFFFFFF : 0x8E96A0, active ? 1.0f : 0.95f, a));
                if (active) {
                    Round(rt, tx, y + tab_h - 4.0f * s, widths[i], 2.5f * s, 1.25f * s,
                          Col(0xFFFFFF, 0.95f, a));
                }
                tx += widths[i] + gap_eff;
            }
            y += tab_h + 2.0f * s;
        }
        // Header rule.
        Fill(rt, pad, y, inner_w, 1.0f, Col(0xFFFFFF, 0.10f, a));
        const float list_top = y + 10.0f * s;

        // Bottom hint bar.
        const float hints_h = 42.0f * s;
        const float hints_top = H - hints_h;
        Fill(rt, pad, hints_top, inner_w, 1.0f, Col(0xFFFFFF, 0.10f, a));
        const std::wstring hints = HintsFor(m);
        Text(rt, hints, pad, hints_top, inner_w, hints_h, 11.5f * s, 600, DWRITE_TEXT_ALIGNMENT_LEADING,
             Col(0x858D97, 0.98f, a));

        // Detail box (selected row description).
        float detail_top = hints_top;
        if (!m.detail.empty()) {
            const float detail_h = 78.0f * s;
            detail_top = hints_top - detail_h;
            Fill(rt, pad, detail_top, inner_w, 1.0f, Col(0xFFFFFF, 0.10f, a));
            Text(rt, m.detail, pad, detail_top + 11.0f * s, inner_w, detail_h - 14.0f * s, 13.5f * s, 400,
                 DWRITE_TEXT_ALIGNMENT_LEADING, Col(0xA9B0B9, 0.98f, a), true, DWRITE_TEXT_ALIGNMENT_LEADING);
        }
        const float list_bottom = detail_top - 8.0f * s;

        // Rows.
        DrawRows(rt, m, pad, inner_w, list_top, list_bottom, s, a);
    }

    static std::wstring HintsFor(const UiModel& m)
    {
        if (m.pad) {
            if (m.kind == L"page")
                return L"D-PAD  MOVE    A  SELECT    B  BACK    LB/RB  TAB";
            if (m.kind == L"menu")
                return L"D-PAD  MOVE    A  SELECT    B  BACK";
            return L"D-PAD  MOVE    A  TYPE    X  DELETE    Y  DONE    B  CANCEL";
        }
        if (m.kind == L"page")
            return L"\u2191\u2193  MOVE    \u2190\u2192  CHANGE    ENTER  SELECT    ESC  BACK    Q/E  TAB";
        if (m.kind == L"menu")
            return L"\u2191\u2193  MOVE    \u2190\u2192  CHANGE    ENTER  SELECT    ESC  BACK";
        return L"TYPE DIGITS    BKSP  DELETE    ENTER  DONE    ESC  CANCEL";
    }

    float RowHeight(const UiRow& r, float s) const noexcept
    {
        return (r.kind == L"header" ? 30.0f : 42.0f) * s;
    }

    void DrawRows(ID2D1RenderTarget* rt, const UiModel& m, float pad, float inner_w, float top, float bottom,
                  float s, float a)
    {
        const float list_h = bottom - top;
        if (list_h <= 4.0f * s || m.rows.empty())
            return;

        // Recompute scroll only when the screen layout key changes.
        std::wstring key = m.title + L"|" + std::to_wstring(m.tab) + L"|";
        for (const auto& t : m.tabs)
            key += t + L"|";
        key += std::to_wstring(m.rows.size());
        if (key != layout_key_) {
            layout_key_ = key;
            scroll_first_ = 0;
        }
        int sel = -1;
        for (size_t i = 0; i < m.rows.size(); ++i) {
            if (m.rows[i].selected) {
                sel = static_cast<int>(i);
                break;
            }
        }
        const int n = static_cast<int>(m.rows.size());
        auto height_range = [&](int from, int to) {
            float h = 0.0f;
            for (int i = from; i <= to && i < n; ++i)
                h += RowHeight(m.rows[static_cast<size_t>(i)], s);
            return h;
        };
        if (scroll_first_ < 0)
            scroll_first_ = 0;
        if (scroll_first_ >= n)
            scroll_first_ = std::max(0, n - 1);
        if (sel >= 0) {
            if (sel < scroll_first_)
                scroll_first_ = sel;
            // Keep the selection (and as much above it as fits) in view.
            while (scroll_first_ < sel && height_range(scroll_first_, sel) > list_h)
                ++scroll_first_;
            // Also keep the selected row itself visible if it alone is taller.
            while (scroll_first_ < sel && height_range(scroll_first_, sel) > list_h)
                ++scroll_first_;
        }
        // Draw visible rows inside a clip rect.
        rt->PushAxisAlignedClip(D2D1::RectF(0, top, rt->GetSize().width, bottom), D2D1_ANTIALIAS_MODE_PER_PRIMITIVE);
        float y = top;
        int last_drawn = scroll_first_ - 1;
        for (int i = scroll_first_; i < n; ++i) {
            const UiRow& r = m.rows[static_cast<size_t>(i)];
            const float rh = RowHeight(r, s);
            if (y + rh > bottom + 0.5f)
                break;
            DrawRow(rt, r, pad, inner_w, y, rh, s, a);
            y += rh;
            last_drawn = i;
        }
        rt->PopAxisAlignedClip();
        (void)last_drawn;

        // Scrollbar when the list overflows.
        const float total = height_range(0, n - 1);
        if (total > list_h + 0.5f) {
            const float sb_w = 3.0f * s;
            const float sb_x = pad + inner_w + 10.0f * s;
            const float track_y = top + 4.0f * s;
            const float track_h = list_h - 8.0f * s;
            Round(rt, sb_x, track_y, sb_w, track_h, sb_w * 0.5f, Col(0xFFFFFF, 0.10f, a));
            const float before = scroll_first_ > 0 ? height_range(0, scroll_first_ - 1) : 0.0f;
            const float vis_h = last_drawn >= scroll_first_ ? height_range(scroll_first_, last_drawn) : 0.0f;
            const float thumb_h = std::max(24.0f * s, track_h * (vis_h / total));
            const float thumb_y = track_y + std::clamp(before / total, 0.0f, 1.0f) * (track_h - thumb_h);
            Round(rt, sb_x, thumb_y, sb_w, thumb_h, sb_w * 0.5f, Col(0xFFFFFF, 0.55f, a));
        }
    }

    void DrawRow(ID2D1RenderTarget* rt, const UiRow& r, float pad, float inner_w, float y, float rh, float s,
                 float a)
    {
        const float text_x = pad + 8.0f * s;
        const float text_w = inner_w - 16.0f * s;
        const float row_px = 17.0f * s;
        const float val_px = 14.5f * s;
        const float fade = r.disabled ? 0.45f * a : a;

        if (r.kind == L"header") {
            Text(rt, r.label, text_x, y, text_w, rh, 12.0f * s, 700, DWRITE_TEXT_ALIGNMENT_LEADING,
                 Col(0x7E8690, 0.98f, a));
            return;
        }

        const bool sel = r.selected;
        if (sel) {
            Round(rt, pad, y + 3.0f * s, inner_w, rh - 6.0f * s, 5.0f * s, Col(0xF4F5F7, 0.96f, a));
        }
        const D2D1_COLOR_F label_col =
            sel ? Col(0x0B0D10, 1.0f, fade) : Col(r.kind == L"info" ? 0x9AA1AB : 0xE9EBEE, 0.98f, fade);
        const D2D1_COLOR_F value_col =
            sel ? Col(0x1E2226, 0.95f, fade) : Col(0xA9B0B9, 0.98f, fade);

        const bool is_info = r.kind == L"info";
        Text(rt, r.label, text_x, y, text_w, rh, is_info ? 15.5f * s : row_px, is_info ? 400 : 600,
             DWRITE_TEXT_ALIGNMENT_LEADING, label_col);

        // Right-hand value / badge.
        if (!r.value.empty()) {
            D2D1_COLOR_F vc = value_col;
            int weight = 600;
            if (r.kind == L"toggle" && !sel) {
                vc = r.on ? Col(0xFFFFFF, 1.0f, fade) : Col(0x7C848E, 0.98f, fade);
                weight = r.on ? 700 : 600;
            } else if (r.kind == L"submenu") {
                vc = sel ? Col(0x1E2226, 0.95f, fade) : Col(0xC9CED4, 0.98f, fade);
                weight = 700;
            } else if (r.kind == L"info") {
                weight = 500;
            }
            Text(rt, r.value, text_x, y, text_w, rh, val_px, weight, DWRITE_TEXT_ALIGNMENT_TRAILING, vc);
        }

        // Slider fill bar along the bottom of the row.
        if (r.kind == L"slider") {
            const float track_x = text_x;
            const float track_w = text_w;
            const float track_h = 2.5f * s;
            const float track_y = y + rh - 8.0f * s;
            Round(rt, track_x, track_y, track_w, track_h, track_h * 0.5f,
                  Col(sel ? 0x0B0D10 : 0xFFFFFF, sel ? 0.18f : 0.16f, fade));
            const float fill_w = std::max(track_h, track_w * std::clamp(r.frac, 0.0f, 1.0f));
            Round(rt, track_x, track_y, fill_w, track_h, track_h * 0.5f,
                  Col(sel ? 0x0B0D10 : 0xFFFFFF, sel ? 0.85f : 0.85f, fade));
        }
    }

    // ------------------------------------------------------------- keyboard modal

    void DrawKeyboard(ID2D1RenderTarget* rt, const UiModel& m, float W, float H, float s, float a)
    {
        (void)H;
        const float panel_r = 9.0f * s;
        Round(rt, 0, 0, W, H, panel_r, Col(0x0A0C10, 0.90f, a));
        RoundStroke(rt, 0.5f, 0.5f, W - 1.0f, H - 1.0f, panel_r, 1.0f * s, Col(0xFFFFFF, 0.13f, a));

        const float pad = 26.0f * s;
        const float inner_w = W - pad * 2.0f;
        float y = 22.0f * s;
        Text(rt, m.overline.empty() ? L"DRIFTIFY" : m.overline, pad, y, inner_w, 15.0f * s, 12.0f * s, 700,
             DWRITE_TEXT_ALIGNMENT_LEADING, Col(0x8E96A0, 0.95f, a));
        y += 15.0f * s;
        Text(rt, m.kb_title.empty() ? m.title : m.kb_title, pad, y, inner_w, 40.0f * s, 28.0f * s, 700,
             DWRITE_TEXT_ALIGNMENT_LEADING, Col(0xF5F6F8, 1.0f, a));
        y += 42.0f * s;

        Fill(rt, pad, y, inner_w, 1.0f, Col(0xFFFFFF, 0.10f, a));
        y += 14.0f * s;

        // Value field.
        const float field_h = 58.0f * s;
        Round(rt, pad, y, inner_w, field_h, 5.0f * s, Col(0xFFFFFF, 0.07f, a));
        RoundStroke(rt, pad, y, inner_w, field_h, 5.0f * s, 1.0f * s, Col(0xFFFFFF, 0.22f, a));
        const std::wstring counter = std::to_wstring(m.kb_value.size()) + L" / " + std::to_wstring(m.kb_max);
        Text(rt, counter, pad, y, inner_w - 14.0f * s, field_h, 12.0f * s, 600, DWRITE_TEXT_ALIGNMENT_TRAILING,
             Col(0x8E96A0, 0.95f, a));
        const float val_px = 26.0f * s;
        Text(rt, m.kb_value, pad + 14.0f * s, y, inner_w - 80.0f * s, field_h, val_px, 700,
             DWRITE_TEXT_ALIGNMENT_LEADING, Col(0xFFFFFF, 1.0f, a));
        const float tw = std::min(TextWidth(m.kb_value, val_px, 700), inner_w - 90.0f * s);
        const float caret_x = pad + 16.0f * s + tw;
        Round(rt, caret_x, y + 14.0f * s, 2.5f * s, field_h - 28.0f * s, 1.0f * s, Col(0xFFFFFF, 0.9f, a));
        y += field_h + 16.0f * s;

        // Hints at the bottom.
        const float hints_h = 42.0f * s;
        const float hints_top = H - hints_h;
        Fill(rt, pad, hints_top, inner_w, 1.0f, Col(0xFFFFFF, 0.10f, a));
        Text(rt, HintsFor(m), pad, hints_top, inner_w, hints_h, 11.5f * s, 600, DWRITE_TEXT_ALIGNMENT_LEADING,
             Col(0x858D97, 0.98f, a));

        // Key grid: 4 column slots, keys span width units.
        const size_t nrows = m.kb_rows.size();
        if (nrows == 0)
            return;
        float max_units = 1.0f;
        for (const auto& row : m.kb_rows) {
            float u = 0.0f;
            for (const auto& k : row)
                u += static_cast<float>(k.width);
            max_units = std::max(max_units, u);
        }
        const int cols = std::max<int>(4, static_cast<int>(std::ceil(max_units)));
        const float gap = 7.0f * s;
        const float key_w = (inner_w - gap * static_cast<float>(cols - 1)) / static_cast<float>(cols);
        const float avail_h = hints_top - 10.0f * s - y;
        const float key_h = std::clamp((avail_h - gap * static_cast<float>(nrows > 0 ? nrows - 1 : 0)) /
                                           static_cast<float>(nrows),
                                      26.0f * s, 52.0f * s);
        for (size_t r = 0; r < nrows; ++r) {
            float kx = pad;
            const float ky = y + static_cast<float>(r) * (key_h + gap);
            for (const auto& k : m.kb_rows[r]) {
                const float kw = key_w * static_cast<float>(k.width) +
                                 gap * static_cast<float>(k.width - 1);
                if (k.selected)
                    Round(rt, kx, ky, kw, key_h, 5.0f * s, Col(0xF4F5F7, 0.96f, a));
                else
                    RoundStroke(rt, kx + 0.5f, ky + 0.5f, kw - 1.0f, key_h - 1.0f, 5.0f * s, 1.0f * s,
                                Col(0xFFFFFF, 0.16f, a));
                Text(rt, k.text, kx, ky, kw, key_h, (k.width > 1 ? 14.0f * s : 19.0f * s), 600,
                     DWRITE_TEXT_ALIGNMENT_CENTER,
                     k.selected ? Col(0x0B0D10, 1.0f, a) : Col(0xE9EBEE, 0.98f, a));
                kx += kw + gap;
            }
        }
    }

    Microsoft::WRL::ComPtr<ID2D1Factory> d2d_;
    Microsoft::WRL::ComPtr<IDWriteFactory> dwrite_;
    Microsoft::WRL::ComPtr<IWICImagingFactory> wic_;
    Microsoft::WRL::ComPtr<ID2D1SolidColorBrush> brush_;
    ID2D1RenderTarget* brush_rt_ = nullptr;
    std::map<int, Microsoft::WRL::ComPtr<IDWriteTextFormat>> formats_;
    std::wstring layout_key_;
    int scroll_first_ = 0;
};

// ---------------------------------------------------------------------------
// Layered overlay window + worker thread
// ---------------------------------------------------------------------------

struct GameWindow {
    HWND hwnd = nullptr;
    POINT origin{};
    SIZE size{};
};

// The game's top-level window when the game is in the foreground, else an
// empty result. The foreground window can be a sibling window of the game's
// process (the game uses a visible `larp-backdrop` window in front of
// `sgaWindowClass`), so any foreground window of this process means "game is
// active"; the actual `sgaWindowClass` window is then resolved (cached, with
// EnumWindows only when it is not known yet / gone).
inline GameWindow ForegroundGameWindow() noexcept
{
    GameWindow gw{};
    const HWND fg0 = GetForegroundWindow();
    if (!fg0)
        return gw;
    DWORD fg_pid = 0;
    if (!GetWindowThreadProcessId(fg0, &fg_pid) || fg_pid != GetCurrentProcessId())
        return gw;
    const HWND fg = GetAncestor(fg0, GA_ROOT);

    auto is_game_class = [](HWND h) -> bool {
        if (!h || !IsWindow(h))
            return false;
        wchar_t cls[64]{};
        return GetClassNameW(h, cls, 64) != 0 && std::wcscmp(cls, L"sgaWindowClass") == 0;
    };

    thread_local HWND cached_game = nullptr;
    HWND game = nullptr;
    if (is_game_class(fg))
        game = fg;
    else if (is_game_class(cached_game))
        game = cached_game;
    if (!game) {
        struct Search {
            DWORD pid;
            HWND found;
        } search{GetCurrentProcessId(), nullptr};
        EnumWindows(
            [](HWND h, LPARAM lp) -> BOOL {
                auto* s = reinterpret_cast<Search*>(lp);
                DWORD pid = 0;
                if (!GetWindowThreadProcessId(h, &pid) || pid != s->pid)
                    return TRUE;
                wchar_t cls[64]{};
                if (!GetClassNameW(h, cls, 64) || std::wcscmp(cls, L"sgaWindowClass") != 0)
                    return TRUE;
                if (!IsWindowVisible(h))
                    return TRUE;
                s->found = h;
                return FALSE;
            },
            reinterpret_cast<LPARAM>(&search));
        game = search.found;
    }
    if (!game)
        game = fg; // fallback: any foreground window of this process
    if (!game)
        return gw;
    if (is_game_class(game))
        cached_game = game;
    if (!IsWindowVisible(game) || IsIconic(game))
        return gw;
    RECT rc{};
    if (!GetClientRect(game, &rc) || rc.right <= 0 || rc.bottom <= 0 || rc.right > 8192 || rc.bottom > 8192)
        return gw;
    POINT org{};
    if (!ClientToScreen(game, &org))
        return gw;
    gw.hwnd = game;
    gw.origin = org;
    gw.size = {rc.right, rc.bottom};
    return gw;
}

// The overlay threads own real windows (owned by the game window), so their
// message queues must be pumped. Without this, Windows' synchronous messages
// to those owned windows (activation / minimize / restore on Alt-Tab) are sent
// from the game's UI thread and block it forever -> "Vodka Continued is not
// responding". Never block on a plain WaitForSingleObject here.
inline void PumpThreadMessages() noexcept
{
    MSG msg{};
    while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }
}

// Waits for the wake event / timeout while keeping the thread's windows
// responsive, then dispatches any queued messages.
inline void WaitWithMessages(HANDLE wake, DWORD timeout_ms) noexcept
{
    const HANDLE handles[1] = {wake};
    const DWORD count = wake ? 1u : 0u;
    (void)MsgWaitForMultipleObjectsEx(count, count ? handles : nullptr, timeout_ms, QS_ALLINPUT,
                                      MWMO_INPUTAVAILABLE);
    PumpThreadMessages();
}

// Z-order handling for the overlay windows.
//
// WS_EX_TOPMOST is only honoured when the window is created. After an Alt-Tab
// back into the game, the game re-orders its own top-level windows and raises
// its `larp-backdrop` sibling above `sgaWindowClass` (and above its owned
// overlays), burying Driftify's overlay even though it is still shown and
// rendering. ShowWindow / UpdateLayeredWindow do not touch z-order, so the
// overlay is pushed back to the top of the topmost band when it is shown again
// after being hidden, and briefly on a fast cadence right after the game
// regains the foreground (that is when the game re-orders its windows).
// Later it is only re-asserted once a second: SetWindowPos(HWND_TOPMOST) on
// every HUD repaint disturbed the compositor / frame-generation presentation.
constexpr uint64_t kForegroundSettleMs = 180;   // let the game finish its Alt-Tab re-ordering first
constexpr uint64_t kTopmostBurstWindowMs = 1500; // fast cadence right after the game regains the foreground
constexpr uint64_t kTopmostBurstMs = 100;
constexpr uint64_t kTopmostReassertMs = 1000;   // steady-state safety re-assert while visible

inline void ForceOverlayTopmost(HWND hwnd) noexcept
{
    if (!hwnd || !IsWindow(hwnd) || !IsWindowVisible(hwnd))
        return;
    SetWindowPos(hwnd, HWND_TOPMOST, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOOWNERZORDER);
}

// Monotonic millisecond clock (QueryPerformanceCounter) for the overlay draw
// timing diagnostic.
inline double QpcMs() noexcept
{
    static const double ms_per_tick = []() {
        LARGE_INTEGER f{};
        QueryPerformanceFrequency(&f);
        return f.QuadPart > 0 ? 1000.0 / static_cast<double>(f.QuadPart) : 0.0;
    }();
    LARGE_INTEGER c{};
    QueryPerformanceCounter(&c);
    return static_cast<double>(c.QuadPart) * ms_per_tick;
}

// Optional logger set by the plugin entry (routes to VISE's log).
inline void (*g_log_cb)(const char*) = nullptr;
inline void LogOverlay(const char* text) noexcept
{
    if (g_log_cb)
        g_log_cb(text);
}

class Overlay {
public:
    static Overlay& Instance()
    {
        static Overlay o;
        return o;
    }

    void SetModelJson(const char* json, std::size_t len) noexcept
    {
        try {
            UiModel m;
            if (json && len > 0 && parse_ui_model_json(std::string(json, len), m)) {
                std::lock_guard<std::mutex> lock(mu_);
                incoming_ = std::move(m);
                has_incoming_ = true;
                if (wake_)
                    SetEvent(wake_);
            }
        } catch (...) {
        }
    }

    void Start() noexcept
    {
        if (thread_.joinable())
            return;
        enabled_.store(true, std::memory_order_release);
        if (!wake_)
            wake_ = CreateEventW(nullptr, FALSE, FALSE, nullptr);
        try {
            thread_ = std::thread([this]() { ThreadMain(); });
        } catch (...) {
        }
    }

    void Stop() noexcept
    {
        enabled_.store(false, std::memory_order_release);
        if (wake_)
            SetEvent(wake_);
        if (thread_.joinable()) {
            if (thread_.get_id() == std::this_thread::get_id())
                thread_.detach();
            else
                thread_.join();
        }
        if (wake_) {
            CloseHandle(wake_);
            wake_ = nullptr;
        }
    }

private:
    Overlay() = default;
    ~Overlay() { Stop(); }

    static uint64_t NowMs() noexcept
    {
        return static_cast<uint64_t>(GetTickCount64());
    }

    void ThreadMain()
    {
        (void)CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
        Renderer renderer;
        if (!renderer.Init())
            return;

        UiModel shown; // last open model (kept for the fade-out)
        bool open_target = false;
        bool dirty = false;

        HWND hwnd = nullptr;
        HDC dc = nullptr;
        HBITMAP dib = nullptr;
        void* bits = nullptr;
        Microsoft::WRL::ComPtr<IWICBitmap> wic_bmp;
        UINT bw = 0, bh = 0;
        HWND owner = nullptr;
        GameWindow last_gw{};
        POINT last_pos{-99999, -99999};

        auto destroy_window = [&]() {
            if (hwnd) {
                DestroyWindow(hwnd);
                hwnd = nullptr;
            }
            if (dc) {
                DeleteDC(dc);
                dc = nullptr;
            }
            if (dib) {
                DeleteObject(dib);
                dib = nullptr;
            }
            bits = nullptr;
            wic_bmp.Reset();
            bw = bh = 0;
            owner = nullptr;
            last_gw = {};
            last_pos = {-99999, -99999};
        };

        auto ensure_window = [&](const GameWindow& gw, UINT w, UINT h) -> bool {
            if (hwnd && owner == gw.hwnd && wic_bmp && bw == w && bh == h)
                return true;
            destroy_window();
            static ATOM atom = 0;
            if (!atom) {
                WNDCLASSW wc{};
                wc.hInstance = GetModuleHandleW(nullptr);
                wc.lpfnWndProc = DefWindowProcW;
                wc.lpszClassName = L"DriftifyD2DOverlay";
                atom = RegisterClassW(&wc);
                if (!atom)
                    return false;
            }
            // WS_EX_TOPMOST keeps the click-through overlay above the game's
            // sibling windows (the game raises `larp-backdrop` over
            // `sgaWindowClass` on Alt-Tab; an owned window would be covered by
            // it). The overlay is hidden whenever the game is not foreground.
            hwnd = CreateWindowExW(WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_NOACTIVATE |
                                       WS_EX_TOOLWINDOW | WS_EX_TOPMOST,
                                   L"DriftifyD2DOverlay", L"", WS_POPUP, 0, 0, static_cast<int>(w),
                                   static_cast<int>(h), gw.hwnd, nullptr, GetModuleHandleW(nullptr), nullptr);
            if (!hwnd)
                return false;
            BITMAPINFO info{};
            info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
            info.bmiHeader.biWidth = static_cast<LONG>(w);
            info.bmiHeader.biHeight = -static_cast<LONG>(h);
            info.bmiHeader.biPlanes = 1;
            info.bmiHeader.biBitCount = 32;
            info.bmiHeader.biCompression = BI_RGB;
            dc = CreateCompatibleDC(nullptr);
            dib = CreateDIBSection(dc, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
            if (!dc || !dib || !bits) {
                destroy_window();
                return false;
            }
            SelectObject(dc, dib);
            IWICBitmap* raw = nullptr;
            if (!renderer.CreateBitmap(w, h, &raw) || !raw) {
                destroy_window();
                return false;
            }
            wic_bmp.Attach(raw);
            bw = w;
            bh = h;
            owner = gw.hwnd;
            dirty = true;
            return true;
        };

        auto present = [&](const POINT& dst) -> bool {
            if (!hwnd || !dc || bw == 0 || bh == 0)
                return false;
            POINT src{0, 0};
            SIZE sz{static_cast<LONG>(bw), static_cast<LONG>(bh)};
            BLENDFUNCTION blend{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
            if (!UpdateLayeredWindow(hwnd, nullptr, const_cast<POINT*>(&dst), &sz, dc, &src, 0, &blend,
                                     ULW_ALPHA))
                return false;
            if (!IsWindowVisible(hwnd)) {
                ShowWindow(hwnd, SW_SHOWNOACTIVATE);
                ForceOverlayTopmost(hwnd);
            }
            last_pos = dst;
            return true;
        };

        float fade = 0.0f;
        uint64_t last_tick = NowMs();
        bool have_last_active = false;
        bool last_active = false;
        uint64_t active_since = 0; // when the game last (re)gained the foreground
        uint64_t last_topmost = 0; // last periodic topmost re-assert while visible

        while (enabled_.load(std::memory_order_acquire)) {
            PumpThreadMessages();
            bool model_changed = false;
            {
                std::lock_guard<std::mutex> lock(mu_);
                if (has_incoming_) {
                    const bool was_open = open_target;
                    if (incoming_.open) {
                        shown = std::move(incoming_);
                        open_target = true;
                        dirty = true;
                    } else {
                        open_target = false;
                        dirty = true;
                    }
                    has_incoming_ = false;
                    if (open_target != was_open)
                        model_changed = true;
                }
            }
            if (model_changed) {
                char lb[96]{};
                std::snprintf(lb, sizeof(lb), "[driftify] overlay menu model %s",
                              open_target ? "open" : "closed");
                LogOverlay(lb);
            }
            const uint64_t now = NowMs();
            uint64_t elapsed = now >= last_tick ? now - last_tick : 0;
            last_tick = now;
            if (elapsed > 100)
                elapsed = 100;
            const float dt = static_cast<float>(elapsed) * 0.001f;

            const GameWindow gw = ForegroundGameWindow();
            const bool active_now = gw.hwnd != nullptr;
            if (!have_last_active || active_now != last_active) {
                have_last_active = true;
                last_active = active_now;
                char lb[160]{};
                std::snprintf(lb, sizeof(lb), "[driftify] overlay menu game %s (hwnd=0x%llX, open=%d)",
                              active_now ? "foreground" : "not foreground",
                              static_cast<unsigned long long>(reinterpret_cast<uintptr_t>(gw.hwnd)),
                              open_target ? 1 : 0);
                LogOverlay(lb);
            }
            if (!active_now)
                active_since = 0;
            else if (active_since == 0)
                active_since = now;
            // Give the game a beat to finish re-ordering its windows after
            // Alt-Tab before showing; showing during the re-order is what
            // produced the "flashes briefly, then hidden" behaviour.
            const bool settled = active_now && active_since != 0 &&
                                 now - active_since >= kForegroundSettleMs;
            const bool want = settled && gw.size.cx > 0 && gw.size.cy > 0 &&
                              (open_target || fade > 0.001f);

            if (!want) {
                if (hwnd && IsWindowVisible(hwnd))
                    ShowWindow(hwnd, SW_HIDE);
                if (open_target)
                    dirty = true;
                if (!open_target && fade > 0.0f) {
                    fade = 0.0f;
                }
                // Hidden: wake on a new model, window messages, or every 120 ms
                // to notice the game window coming to the foreground.
                WaitWithMessages(wake_, 120);
                continue;
            }

            // Geometry: side panel anchored to the left edge, vertically centred.
            const float sw = static_cast<float>(gw.size.cx);
            const float sh = static_cast<float>(gw.size.cy);
            const float s = std::clamp(std::min(sh / 1080.0f, sw / 1600.0f), 0.55f, 2.6f);
            const float margin = 26.0f * s;
            const float panel_w = std::min(440.0f * s, sw - margin * 2.0f);
            const float panel_h = std::min(820.0f * s, sh - margin * 2.0f);
            const UINT win_w = static_cast<UINT>(std::lround(panel_w));
            const UINT win_h = static_cast<UINT>(std::lround(panel_h));

            if (!ensure_window(gw, win_w, win_h)) {
                WaitWithMessages(wake_, 60);
                continue;
            }
            if (fade != 1.0f)
                dirty = true;
            if (open_target) {
                if (fade < 1.0f)
                    fade = std::min(1.0f, fade + dt / 0.14f);
            } else {
                if (fade > 0.0f)
                    fade = std::max(0.0f, fade - dt / 0.14f);
            }

            const POINT panel_pos{static_cast<LONG>(gw.origin.x + std::lround(margin)),
                                  static_cast<LONG>(gw.origin.y + std::lround((sh - panel_h) * 0.5f))};
            const bool moved = panel_pos.x != last_pos.x || panel_pos.y != last_pos.y;
            const bool resized = gw.size.cx != last_gw.size.cx || gw.size.cy != last_gw.size.cy;

            if (dirty || fade > 0.0f) {
                const float eased = 1.0f - (1.0f - fade) * (1.0f - fade) * (1.0f - fade);
                const float slide_x = -(1.0f - eased) * 16.0f * s;
                if (renderer.RenderToWic(shown, wic_bmp.Get(), win_w, win_h, s, eased, false)) {
                    const UINT stride = win_w * 4u;
                    wic_bmp->CopyPixels(nullptr, stride, stride * win_h, static_cast<BYTE*>(bits));
                    if (fade > 0.001f) {
                        if (!present(panel_pos)) {
                            static bool present_fail_logged = false;
                            if (!present_fail_logged) {
                                present_fail_logged = true;
                                LogOverlay("[driftify] overlay menu present failed");
                            }
                        }
                    }
                } else {
                    static bool render_fail_logged = false;
                    if (!render_fail_logged) {
                        render_fail_logged = true;
                        LogOverlay("[driftify] overlay menu render failed");
                    }
                }
                if (fade <= 0.0f) {
                    open_target = false;
                    shown = UiModel{};
                    renderer.ResetScroll();
                    if (hwnd && IsWindowVisible(hwnd))
                        ShowWindow(hwnd, SW_HIDE);
                }
                if (fade >= 1.0f && !moved)
                    dirty = false;
            } else if (moved || resized) {
                present(panel_pos);
            }
            last_gw = gw;

            // Right after the game regains the foreground it re-orders its own
            // windows; re-assert topmost quickly for a short burst, then only
            // once a second while the panel stays visible.
            const uint64_t topmost_every =
                now - active_since < kTopmostBurstWindowMs ? kTopmostBurstMs : kTopmostReassertMs;
            if (hwnd && now - last_topmost >= topmost_every) {
                ForceOverlayTopmost(hwnd);
                last_topmost = now;
            }

            // Fade animation ticks at 60 Hz for smoothness; steady visible state
            // only needs a ~20 Hz geometry/foreground check. The wake event cuts
            // the wait short immediately on a new model.
            const bool animating = open_target ? (fade < 1.0f) : (fade > 0.0f);
            WaitWithMessages(wake_, animating ? 16 : (open_target ? 50 : 120));
        }

        destroy_window();
        CoUninitialize();
    }

    std::mutex mu_;
    UiModel incoming_;
    bool has_incoming_ = false;
    std::atomic<bool> enabled_{false};
    HANDLE wake_ = nullptr;
    std::thread thread_;
};

// ---------------------------------------------------------------------------
// HUD overlay: click-through cards, drawn only when their content or visibility
// changes: drift meter top-right, speedometer bottom-right, and a startup /
// update notice top-centre. Independent of the menu overlay; shares no D2D
// state with it.
// ---------------------------------------------------------------------------

class HudOverlay {
public:
    static HudOverlay& Instance()
    {
        static HudOverlay o;
        return o;
    }

    void SetHudJson(const char* json, std::size_t len) noexcept
    {
        try {
            UiHudModel m;
            if (json && len > 0 && parse_hud_json(std::string(json, len), m)) {
                std::lock_guard<std::mutex> lock(mu_);
                incoming_ = std::move(m);
                has_incoming_ = true;
                if (wake_) SetEvent(wake_);
            }
        } catch (...) {
        }
    }

    void Start() noexcept
    {
        if (thread_.joinable())
            return;
        enabled_.store(true, std::memory_order_release);
        if (!wake_)
            wake_ = CreateEventW(nullptr, FALSE, FALSE, nullptr);
        try {
            thread_ = std::thread([this]() { ThreadMain(); });
        } catch (...) {
        }
    }

    void Stop() noexcept
    {
        enabled_.store(false, std::memory_order_release);
        if (wake_)
            SetEvent(wake_);
        if (thread_.joinable()) {
            if (thread_.get_id() == std::this_thread::get_id())
                thread_.detach();
            else
                thread_.join();
        }
        if (wake_) {
            CloseHandle(wake_);
            wake_ = nullptr;
        }
    }

private:
    HudOverlay() = default;
    ~HudOverlay() { Stop(); }

    static std::string CardSig(const UiHudCard& c)
    {
        std::string s = c.visible ? "1|" : "0|";
        s += utf8_from_wide(c.title);
        s.push_back('|');
        s += utf8_from_wide(c.value);
        for (const auto& ln : c.lines) {
            s.push_back('|');
            s += utf8_from_wide(ln);
        }
        char tail[160]{};
        std::snprintf(tail, sizeof(tail), "|%.3f|%d|%.1f|%.1f|%.1f|%.1f|%d|%d|",
                      static_cast<double>(c.progress), c.full ? 1 : 0, static_cast<double>(c.slip),
                      static_cast<double>(c.target), static_cast<double>(c.ssl), static_cast<double>(c.yaw),
                      c.state, c.rising);
        s += tail;
        s += utf8_from_wide(c.tone);
        s.push_back('|');
        s += utf8_from_wide(c.assist);
        char wh[96]{};
        std::snprintf(wh, sizeof(wh), "|%.0f|%.0f|%.0f|%.0f", static_cast<double>(c.wheels[0]),
                      static_cast<double>(c.wheels[1]), static_cast<double>(c.wheels[2]),
                      static_cast<double>(c.wheels[3]));
        s += wh;
        s.push_back('|');
        s += utf8_from_wide(c.lb_board);
        s.push_back('|');
        s += utf8_from_wide(c.lb_you);
        s.push_back('|');
        s += utf8_from_wide(c.lb_status);
        s.push_back('|');
        s += utf8_from_wide(c.lb_message);
        for (const auto& row : c.lb_rows) {
            s.push_back('|');
            s += utf8_from_wide(row.rank);
            s.push_back('\x1f');
            s += utf8_from_wide(row.name);
            s.push_back('\x1f');
            s += utf8_from_wide(row.score);
            s.push_back('\x1f');
            s.push_back(row.me ? '1' : '0');
        }
        return s;
    }

    static std::string utf8_from_wide(const std::wstring& w)
    {
        if (w.empty())
            return {};
        const int n = WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()), nullptr, 0, nullptr, nullptr);
        std::string out(static_cast<std::size_t>(n), '\0');
        WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()), out.data(), n, nullptr, nullptr);
        return out;
    }

    struct Pane {
        int id = 0;
        CardStyle style = CardStyle::Drift;
        HWND hwnd = nullptr;
        HDC dc = nullptr;
        HBITMAP dib = nullptr;
        void* bits = nullptr;
        Microsoft::WRL::ComPtr<IWICBitmap> bmp;
        UINT w = 0, h = 0;
        HWND owner = nullptr;
        POINT pos{-99999, -99999};
        bool shown = false;
        bool dirty = false;
        UiHudCard model;
        std::string sig;
    };

    void ClosePane(Pane& p)
    {
        if (p.hwnd) {
            DestroyWindow(p.hwnd);
            p.hwnd = nullptr;
        }
        if (p.dc) {
            DeleteDC(p.dc);
            p.dc = nullptr;
        }
        if (p.dib) {
            DeleteObject(p.dib);
            p.dib = nullptr;
        }
        p.bits = nullptr;
        p.bmp.Reset();
        p.w = p.h = 0;
        p.owner = nullptr;
        p.pos = {-99999, -99999};
        p.shown = false;
    }

    bool EnsurePane(Pane& p, const GameWindow& gw, UINT w, UINT h)
    {
        if (p.hwnd && p.owner == gw.hwnd && p.w == w && p.h == h && p.bmp && p.dc)
            return true;
        ClosePane(p);
        static ATOM atom = 0;
        if (!atom) {
            WNDCLASSW wc{};
            wc.hInstance = GetModuleHandleW(nullptr);
            wc.lpfnWndProc = DefWindowProcW;
            wc.lpszClassName = L"DriftifyHudOverlay";
            atom = RegisterClassW(&wc);
            if (!atom)
                return false;
        }
        p.hwnd = CreateWindowExW(WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_NOACTIVATE |
                                     WS_EX_TOOLWINDOW | WS_EX_TOPMOST,
                                 L"DriftifyHudOverlay", L"", WS_POPUP, 0, 0, static_cast<int>(w),
                                 static_cast<int>(h), gw.hwnd, nullptr, GetModuleHandleW(nullptr), nullptr);
        if (!p.hwnd)
            return false;
        BITMAPINFO info{};
        info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
        info.bmiHeader.biWidth = static_cast<LONG>(w);
        info.bmiHeader.biHeight = -static_cast<LONG>(h);
        info.bmiHeader.biPlanes = 1;
        info.bmiHeader.biBitCount = 32;
        info.bmiHeader.biCompression = BI_RGB;
        p.dc = CreateCompatibleDC(nullptr);
        p.dib = CreateDIBSection(p.dc, &info, DIB_RGB_COLORS, &p.bits, nullptr, 0);
        if (!p.dc || !p.dib || !p.bits) {
            ClosePane(p);
            return false;
        }
        SelectObject(p.dc, p.dib);
        IWICBitmap* raw = nullptr;
        if (!renderer_.CreateBitmap(w, h, &raw) || !raw) {
            ClosePane(p);
            return false;
        }
        p.bmp.Attach(raw);
        p.w = w;
        p.h = h;
        p.owner = gw.hwnd;
        p.dirty = true; // freshly (re)created: always redraw
        return true;
    }

    bool Present(Pane& p, const POINT& dst)
    {
        if (!p.hwnd || !p.dc || p.w == 0 || p.h == 0)
            return false;
        POINT src{0, 0};
        SIZE sz{static_cast<LONG>(p.w), static_cast<LONG>(p.h)};
        BLENDFUNCTION blend{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
        if (!UpdateLayeredWindow(p.hwnd, nullptr, const_cast<POINT*>(&dst), &sz, p.dc, &src, 0, &blend,
                                 ULW_ALPHA))
            return false;
        if (!IsWindowVisible(p.hwnd)) {
            ShowWindow(p.hwnd, SW_SHOWNOACTIVATE);
            ForceOverlayTopmost(p.hwnd);
        }
        p.pos = dst;
        p.shown = true;
        return true;
    }

    static const char* StyleName(CardStyle style) noexcept
    {
        switch (style) {
        case CardStyle::Speed:
            return "speed";
        case CardStyle::Notice:
            return "notice";
        case CardStyle::Trick:
            return "trick";
        case CardStyle::Tyres:
            return "tyres";
        case CardStyle::Leaderboard:
            return "leaderboard";
        case CardStyle::Drift:
        default:
            return "drift";
        }
    }

    void ThreadMain()
    {
        (void)CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
        if (!renderer_.Init())
            return;
        UiHudModel incoming;
        Pane drift, speed, notice, trick, tyres, leaderboard;
        drift.id = 0;
        drift.style = CardStyle::Drift;
        speed.id = 1;
        speed.style = CardStyle::Speed;
        notice.id = 2;
        notice.style = CardStyle::Notice;
        trick.id = 3;
        trick.style = CardStyle::Trick;
        tyres.id = 4;
        tyres.style = CardStyle::Tyres;
        leaderboard.id = 5;
        leaderboard.style = CardStyle::Leaderboard;
        Pane* const all_panes[6] = {&drift, &speed, &notice, &trick, &tyres, &leaderboard};
        bool have_last_active = false;
        bool last_active = false;
        uint64_t active_since = 0; // when the game last (re)gained the foreground
        uint64_t last_topmost = 0; // last periodic topmost re-assert while visible
        uint64_t last_draw_log = 0; // rate limit for the slow HUD draw diagnostic

        while (enabled_.load(std::memory_order_acquire)) {
            const uint64_t now = GetTickCount64();
            PumpThreadMessages();
            {
                std::lock_guard<std::mutex> lock(mu_);
                if (has_incoming_) {
                    incoming = std::move(incoming_);
                    has_incoming_ = false;
                    const UiHudCard* cards[6] = {&incoming.drift, &incoming.speed, &incoming.notice, &incoming.trick, &incoming.tyres, &incoming.leaderboard};
                    for (int i = 0; i < 6; ++i) {
                        const std::string sig = CardSig(*cards[i]);
                        if (sig != all_panes[i]->sig) {
                            all_panes[i]->sig = sig;
                            all_panes[i]->model = *cards[i];
                            all_panes[i]->dirty = true;
                        }
                    }
                }
            }

            const GameWindow gw = ForegroundGameWindow();
            const bool active = gw.hwnd != nullptr;
            if (!have_last_active || active != last_active) {
                have_last_active = true;
                last_active = active;
                char lb[160]{};
                std::snprintf(lb, sizeof(lb), "[driftify] overlay hud game %s (hwnd=0x%llX)",
                              active ? "foreground" : "not foreground",
                              static_cast<unsigned long long>(reinterpret_cast<uintptr_t>(gw.hwnd)));
                LogOverlay(lb);
            }
            if (!active)
                active_since = 0;
            else if (active_since == 0)
                active_since = now;
            // Same settle delay as the menu overlay: let the game finish its
            // Alt-Tab window re-ordering before showing the cards.
            const bool settled = active && active_since != 0 &&
                                 now - active_since >= kForegroundSettleMs;
            const bool drift_vis = settled && drift.model.visible;
            const bool speed_vis = settled && speed.model.visible;
            const bool notice_vis = settled && notice.model.visible;
            const bool trick_vis = settled && trick.model.visible;
            const bool tyres_vis = settled && tyres.model.visible;
            const bool leaderboard_vis = settled && leaderboard.model.visible;

            if (!drift_vis && !speed_vis && !notice_vis && !trick_vis && !tyres_vis && !leaderboard_vis) {
                for (Pane* p : all_panes)
                    if (p->shown)
                        ShowWindow(p->hwnd, SW_HIDE), p->shown = false;
                // No card visible: wake on a new model, window messages, or every
                // 120 ms to notice the game window coming back to the foreground.
                WaitWithMessages(wake_, 120);
                continue;
            }

            const float sw = static_cast<float>(gw.size.cx);
            const float sh = static_cast<float>(gw.size.cy);
            const float s = std::clamp(std::min(sh / 1080.0f, sw / 1600.0f), 0.55f, 2.6f);
            const float margin = 24.0f * s;

            auto render_pane = [&](Pane& p, const UiHudCard& card, UINT w, UINT h, POINT dst) {
                if (!card.visible) {
                    if (p.shown)
                        ShowWindow(p.hwnd, SW_HIDE), p.shown = false;
                    return;
                }
                if (!EnsurePane(p, gw, w, h))
                    return;
                if (p.dirty) {
                    const double t0 = QpcMs();
                    if (renderer_.RenderCardToWic(card, p.style, p.bmp.Get(), w, h, s)) {
                        const UINT stride = w * 4u;
                        p.bmp->CopyPixels(nullptr, stride, stride * h, static_cast<BYTE*>(p.bits));
                        Present(p, dst);
                    }
                    p.dirty = false;
                    // Diagnostic: card redraws run on this thread while the game
                    // runs; log any redraw that takes >= 8 ms (at most every 2 s).
                    const double draw_ms = QpcMs() - t0;
                    if (draw_ms >= 8.0 && now - last_draw_log >= 2000) {
                        last_draw_log = now;
                        char lb[128]{};
                        std::snprintf(lb, sizeof(lb), "[driftify] HUD card draw %.1fms (%s)",
                                      draw_ms, StyleName(p.style));
                        LogOverlay(lb);
                    }
                } else if (p.pos.x != dst.x || p.pos.y != dst.y || !p.shown) {
                    Present(p, dst);
                }
            };

            const bool drift_full = drift.model.full;
            const UINT drift_w = static_cast<UINT>(std::lround((drift_full ? 400.0f : 380.0f) * s));
            const UINT drift_h = static_cast<UINT>(std::lround((drift_full ? 210.0f : 150.0f) * s));
            const POINT drift_pos{static_cast<LONG>(gw.origin.x + gw.size.cx - std::lround(margin) - static_cast<LONG>(drift_w)),
                                  static_cast<LONG>(gw.origin.y + std::lround(margin))};
            render_pane(drift, drift.model, drift_w, drift_h, drift_pos);

            const UINT speed_w = static_cast<UINT>(std::lround(300.0f * s));
            const UINT speed_h = static_cast<UINT>(std::lround(104.0f * s));
            const POINT speed_pos{static_cast<LONG>(gw.origin.x + gw.size.cx - std::lround(margin) - static_cast<LONG>(speed_w)),
                                  static_cast<LONG>(gw.origin.y + gw.size.cy - std::lround(margin) - static_cast<LONG>(speed_h))};
            render_pane(speed, speed.model, speed_w, speed_h, speed_pos);

            // Tyre temperatures: stacked just above the speedometer (bottom-right).
            const UINT tyres_w = static_cast<UINT>(std::lround(300.0f * s));
            const UINT tyres_h = static_cast<UINT>(std::lround(92.0f * s));
            // Above the speedometer when it is shown, otherwise bottom-right.
            const LONG tyres_up = static_cast<LONG>(tyres_h) +
                                  (speed_vis ? (static_cast<LONG>(speed_h) + std::lround(8.0f * s)) : 0);
            const POINT tyres_pos{
                static_cast<LONG>(gw.origin.x + gw.size.cx - std::lround(margin) - static_cast<LONG>(tyres_w)),
                static_cast<LONG>(gw.origin.y + gw.size.cy - std::lround(margin) - tyres_up)};
            render_pane(tyres, tyres.model, tyres_w, tyres_h, tyres_pos);

            // Leaderboard panel: right edge, same size/vertical position as the
            // left menu panel (shown only while the Club tab is open).
            const float lb_margin = 26.0f * s;
            const float lb_panel_w = std::min(440.0f * s, sw - lb_margin * 2.0f);
            const float lb_panel_h = std::min(820.0f * s, sh - lb_margin * 2.0f);
            const UINT lb_w = static_cast<UINT>(std::lround(lb_panel_w));
            const UINT lb_h = static_cast<UINT>(std::lround(lb_panel_h));
            const POINT lb_pos{
                static_cast<LONG>(gw.origin.x + gw.size.cx - std::lround(lb_margin) - static_cast<LONG>(lb_w)),
                static_cast<LONG>(gw.origin.y + std::lround((sh - lb_panel_h) * 0.5f))};
            render_pane(leaderboard, leaderboard.model, lb_w, lb_h, lb_pos);

            // Startup / update notice: top-centre, same top margin as the drift card.
            const UINT notice_w = static_cast<UINT>(std::lround(540.0f * s));
            const UINT notice_h = static_cast<UINT>(std::lround(138.0f * s));
            LONG notice_x = static_cast<LONG>(gw.origin.x) +
                            (static_cast<LONG>(gw.size.cx) - static_cast<LONG>(notice_w)) / 2;
            const LONG min_notice_x = static_cast<LONG>(gw.origin.x + std::lround(margin));
            if (notice_x < min_notice_x)
                notice_x = min_notice_x;
            const POINT notice_pos{notice_x, static_cast<LONG>(gw.origin.y + std::lround(margin))};
            render_pane(notice, notice.model, notice_w, notice_h, notice_pos);

            // Trick popup: top-centre, below the top-screen compass. Text only
            // (transparent background) so it does not cover the road.
            const UINT trick_w = static_cast<UINT>(std::lround(560.0f * s));
            const UINT trick_h = static_cast<UINT>(std::lround(70.0f * s));
            LONG trick_x = static_cast<LONG>(gw.origin.x) +
                           (static_cast<LONG>(gw.size.cx) - static_cast<LONG>(trick_w)) / 2;
            if (trick_x < min_notice_x)
                trick_x = min_notice_x;
            const POINT trick_pos{trick_x, static_cast<LONG>(gw.origin.y + std::lround(96.0f * s))};
            render_pane(trick, trick.model, trick_w, trick_h, trick_pos);

            // Fast topmost re-assert for a short burst after the game regains
            // the foreground, then once a second while the cards stay visible.
            const uint64_t topmost_every =
                now - active_since < kTopmostBurstWindowMs ? kTopmostBurstMs : kTopmostReassertMs;
            if (now - last_topmost >= topmost_every) {
                for (Pane* p : all_panes)
                    if (p->shown)
                        ForceOverlayTopmost(p->hwnd);
                last_topmost = now;
            }

            // Cards only redraw on model changes (the wake event) or a card
            // position change; while visible a 20 Hz geometry/foreground check
            // is plenty (no rendering happens on idle ticks).
            WaitWithMessages(wake_, 50);
        }

        ClosePane(drift);
        ClosePane(speed);
        ClosePane(notice);
        ClosePane(trick);
        CoUninitialize();
    }

    Renderer renderer_;
    std::mutex mu_;
    UiHudModel incoming_;
    bool has_incoming_ = false;
    std::atomic<bool> enabled_{false};
    HANDLE wake_ = nullptr;
    std::thread thread_;
};

} // namespace driftify::overlay
