// Offline test harness for driftify-core.asi: fake VISE host + fake 1.0.2.1
// image memory (allocated in-process) to exercise the plugin's RPC bridge,
// handle parsing, field resolution, clone, brake/steer block, gearbox and
// refusal paths without the game running.

#include <windows.h>

#include <vise.h>

#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>

namespace {

constexpr uint64_t kImageSize = 0x0B06D000ull;
constexpr uint64_t kResolveRva = 0x00D35050u;
constexpr uint64_t kBrakeGetterRva = 0x008DFED0u;
constexpr uint64_t kBrakeGlobalRva = 0x06DC9BC0u;
constexpr uint64_t kBrakeVtableRva = 0x065594C0u;
constexpr uint64_t kHandlingMapRva = 0x04FE37F0u;
constexpr uint64_t kGearboxRva = 0x05056860u;

int g_failures = 0;

void check(bool cond, const char* msg)
{
    if (cond) {
        std::printf("  ok   %s\n", msg);
    } else {
        ++g_failures;
        std::printf("  FAIL %s\n", msg);
    }
}

uint8_t* g_image = nullptr;
uintptr_t g_veh = 0;
uintptr_t g_map = 0;
uintptr_t g_gearbox = 0;
vise_event_fn g_rpc_cb = nullptr;
std::string g_response;

uint32_t joaat(const char* text)
{
    uint32_t h = 0;
    for (const unsigned char* p = reinterpret_cast<const unsigned char*>(text); *p; ++p) {
        unsigned char c = *p;
        if (c >= 'A' && c <= 'Z')
            c = static_cast<unsigned char>(c + 32);
        h += c;
        h += h << 10;
        h ^= h >> 6;
    }
    h += h << 3;
    h ^= h >> 11;
    h += h << 15;
    return h;
}

uint32_t murmur(uint32_t key)
{
    key ^= key >> 16;
    key *= 0x85EBCA6Bu;
    key ^= key >> 13;
    key *= 0xC2B2AE35u;
    key ^= key >> 16;
    return key;
}

void VISE_CALL fake_log(void*, vise_log_level_t level, vise_str_view_t msg)
{
    std::printf("  [plugin:%d] %.*s\n", static_cast<int>(level), static_cast<int>(msg.len), msg.data);
}

vise_status_t VISE_CALL fake_subscribe(void*, vise_str_view_t name, vise_event_fn fn, void*,
                                       vise_handle_t* out)
{
    if (name.len == 12 && std::memcmp(name.data, "driftify:rpc", 12) == 0) {
        g_rpc_cb = fn;
        *out = vise_handle_t{7u, 1u};
        return VISE_OK;
    }
    return VISE_ERR_NOT_FOUND;
}

vise_status_t VISE_CALL fake_unsubscribe(void*, vise_handle_t h)
{
    if (h.id == 7u)
        g_rpc_cb = nullptr;
    return VISE_OK;
}

vise_status_t VISE_CALL fake_emit(void*, vise_str_view_t name, vise_str_view_t payload, uint32_t)
{
    if (name.len == 16 && std::memcmp(name.data, "driftify:rpc_res", 16) == 0) {
        g_response.assign(payload.data ? payload.data : "", payload.len);
    }
    return VISE_OK;
}

vise_status_t VISE_CALL fake_target(void*, vise_target_image_info_v1* info)
{
    info->coff_timestamp = 0x6AF783D4u;
    info->base_address = reinterpret_cast<uint64_t>(g_image);
    info->image_size = kImageSize;
    static const char kBuild[] = "1.0.2.1";
    info->build = vise_str_view_t{kBuild, 7u};
    return VISE_OK;
}

void write_bytes(uintptr_t addr, const void* src, std::size_t n)
{
    std::memcpy(reinterpret_cast<void*>(addr), src, n);
}

template <typename T>
void put(uintptr_t addr, T v)
{
    std::memcpy(reinterpret_cast<void*>(addr), &v, sizeof(T));
}

void write_stub(uint64_t rva, uintptr_t value)
{
    uint8_t code[10];
    code[0] = 0x48;
    code[1] = 0xB8;
    std::memcpy(code + 2, &value, 8);
    // callers expect 'ret' as well
    uintptr_t at = reinterpret_cast<uintptr_t>(g_image) + rva;
    write_bytes(at, code, 10);
    uint8_t ret = 0xC3;
    write_bytes(at + 10, &ret, 1);
}

void write_resolve_stub(uint64_t rva)
{
    // mov rax, [rcx]; ret  -> returns the handle's lo word (the vehicle pointer)
    const uint8_t code[4] = {0x48, 0x8B, 0x01, 0xC3};
    write_bytes(reinterpret_cast<uintptr_t>(g_image) + rva, code, sizeof(code));
}

struct Rpc {
    static bool call(const std::string& payload, std::string& out)
    {
        g_response.clear();
        if (!g_rpc_cb)
            return false;
        g_rpc_cb(nullptr, vise_str_view_t{"driftify:rpc", 12},
                 vise_str_view_t{payload.data(), payload.size()});
        out = g_response;
        return !out.empty();
    }
};

bool has(const std::string& s, const char* part)
{
    return s.find(part) != std::string::npos;
}

std::string handle_hex(uint64_t lo, uint64_t hi)
{
    uint8_t bytes[16]{};
    std::memcpy(bytes, &lo, 8);
    std::memcpy(bytes + 8, &hi, 8);
    char out[33]{};
    for (int i = 0; i < 16; ++i)
        std::snprintf(out + i * 2, 3, "%02x", bytes[i]);
    return out;
}

} // namespace

int main(int argc, char** argv)
{
    const char* asi_path = argc > 1 ? argv[1] : "driftify-core.asi";
    g_image = static_cast<uint8_t*>(
        VirtualAlloc(nullptr, kImageSize, MEM_COMMIT | MEM_RESERVE, PAGE_EXECUTE_READWRITE));
    if (!g_image) {
        std::printf("VirtualAlloc image failed\n");
        return 2;
    }
    const uintptr_t base = reinterpret_cast<uintptr_t>(g_image);

    // --- fake game image: prologues ---
    const uint8_t resolve_prologue[12] = {0x56, 0x48, 0x83, 0xEC, 0x20, 0xE8,
                                          0x76, 0x22, 0x70, 0xFF, 0x48, 0x85};
    const uint8_t comp_prologue[13] = {0x89, 0xC8, 0x25, 0x00, 0x00, 0x3E, 0x00,
                                       0x3D, 0x00, 0x00, 0x04, 0x00, 0x75};
    write_bytes(base + kResolveRva, resolve_prologue, sizeof(resolve_prologue));
    write_bytes(base + kHandlingMapRva, comp_prologue, sizeof(comp_prologue));
    write_bytes(base + kGearboxRva, comp_prologue, sizeof(comp_prologue));
    {
        uint8_t getter[8] = {0x48, 0x8B, 0x05, 0, 0, 0, 0, 0xC3};
        int64_t disp = static_cast<int64_t>(base + kBrakeGlobalRva) -
                       static_cast<int64_t>(base + kBrakeGetterRva + 7);
        int32_t disp32 = static_cast<int32_t>(disp);
        std::memcpy(getter + 3, &disp32, 4);
        write_bytes(base + kBrakeGetterRva, getter, sizeof(getter));
        uint64_t slots[2]{0u, base + kBrakeGetterRva};
        write_bytes(base + kBrakeVtableRva, slots, sizeof(slots));
    }

    // --- fake ECS pools ---
    auto alloc = [](std::size_t n) {
        return reinterpret_cast<uintptr_t>(VirtualAlloc(nullptr, n, MEM_COMMIT | MEM_RESERVE,
                                                        PAGE_READWRITE));
    };
    const uintptr_t comps_per_entity_addr = base + 0x0ABBDFE4u;
    const uintptr_t index_table_addr = base + 0x0ABBDFF0u;
    const uintptr_t pools_addr = base + 0x0ABBE000u;
    const uintptr_t index_table = alloc(0x1000);
    const uintptr_t pools = alloc(0x1000);
    std::memset(reinterpret_cast<void*>(index_table), 0xFF, 0x1000);
    put<uint32_t>(comps_per_entity_addr, 0x20u);
    put<uintptr_t>(index_table_addr, index_table);
    put<uintptr_t>(pools_addr, pools);

    const uint32_t ecs_slot = 5u;
    auto add_component = [&](uint8_t comp_id, uint32_t dense, uintptr_t pool_base, uint64_t stride) {
        uint16_t d = static_cast<uint16_t>(dense);
        std::memcpy(reinterpret_cast<void*>(index_table +
                                            (ecs_slot * 0x20u + comp_id) * sizeof(uint16_t)),
                    &d, sizeof(d));
        put<uintptr_t>(pools + comp_id * 0x10u, pool_base);
        put<uint64_t>(pools + comp_id * 0x10u + 8u, stride);
    };
    const uintptr_t pool_c10 = alloc(0x2000);
    const uintptr_t pool_c0c = alloc(0x2000);
    const uintptr_t pool_c01 = alloc(0x4000);
    const uintptr_t pool_c11 = alloc(0x8000);
    add_component(0x10, 1, pool_c10, 0x200);
    add_component(0x0C, 2, pool_c0c, 0x200);
    add_component(0x01, 3, pool_c01, 0x600);
    add_component(0x11, 4, pool_c11, 0x3200);

    const uintptr_t c10 = pool_c10 + 1 * 0x200;
    const uintptr_t c0c = pool_c0c + 2 * 0x200;
    const uintptr_t c01 = pool_c01 + 3 * 0x600;
    const uintptr_t c11 = pool_c11 + 4 * 0x3200;

    // --- fake CHandlingData (shared, 0xF8 bytes) + C10 link ---
    const uintptr_t handling = alloc(0x1000);
    put<float>(handling + 0x9C, 90.3f);
    put<float>(handling + 0x84, 0.123f);
    put<uintptr_t>(c10 + 0x18, handling);

    // --- fake C0C (cheat power) and C01 (top speed pct) ---
    put<float>(c0c + 0xB8, 0.0f);
    put<uint8_t>(c0c + 0xD9, 0);
    put<float>(c01 + 0x460, 0.0f);
    put<float>(c01 + 0x448, 9.8f);

    // --- fake vehicle ---
    const uintptr_t veh = alloc(0x1000);
    g_veh = veh;
    put<uint8_t>(veh + 0x30, 2);
    const uint32_t ecs_handle = 0x00040000u | ecs_slot;
    put<uint32_t>(veh + 0x9C, ecs_handle);
    g_veh = veh;

    // --- fake handling map + brake/steer block ---
    {
        const uintptr_t map = alloc(0x1000);
        const uintptr_t control = alloc(0x1000);
        const uintptr_t blocks = alloc(0x1000);
        const uintptr_t klass = alloc(0x100);
        const uintptr_t block = alloc(0x1000);
        g_map = map;
        put<uint32_t>(map + 0x30, 1u); // groups (power of two)
        put<uintptr_t>(map + 0x38, control);
        put<uintptr_t>(map + 0x28, blocks);
        put<uint32_t>(klass + 0x68, 0xEDF48412u);
        put<uintptr_t>(base + kBrakeGlobalRva, klass);
        const uint32_t hash = murmur(0xEDF48412u);
        const uint8_t tag = static_cast<uint8_t>(hash & 0x7Fu);
        put<uint8_t>(control + 0, tag);
        put<uint32_t>(control + 0x10, 0xEDF48412u);
        put<uint32_t>(control + 0x14, 0u);
        put<uintptr_t>(blocks, block);
        put<uintptr_t>(block, base + kBrakeVtableRva);
        put<float>(block + 0x64, 0.4f);
        put<float>(block + 0x68, 1.6f);
        put<float>(block + 0x100, 0.477f);
        put<float>(block + 0x108, 0.81f);
        put<float>(block + 0x13C, 0.50f);
        put<float>(block + 0x150, 0.55f);
        put<float>(block + 0x140, 0.38f);
        put<float>(block + 0x144, 0.30f);
        put<float>(block + 0x148, 0.30f);
        put<float>(block + 0x154, 0.38f);
        put<float>(block + 0x158, 0.30f);
        put<float>(block + 0x15C, 0.30f);
    }

    // --- fake gearbox ---
    {
        const uintptr_t gearbox = alloc(0x1000);
        const uintptr_t tx = gearbox + 0x10;
        const uintptr_t ratios = alloc(0x100);
        g_gearbox = gearbox;
        put<uintptr_t>(tx + 0x00, veh);
        put<float>(tx + 0x78, 3.5f);
        int32_t gear = 2;
        put<int32_t>(tx + 0xC4, gear);
        int32_t count = 6;
        put<int32_t>(tx + 0xD4, count);
        put<uintptr_t>(tx + 0x28, ratios);
        const float r[6] = {3.5f, 3.5f, 2.1f, 1.45f, 1.05f, 0.8f};
        write_bytes(ratios, r, sizeof(r));
    }

    // --- fake host ---
    vise_host_api_v1 host{};
    host.size = sizeof(host);
    host.abi_major = VISE_ABI_MAJOR;
    host.abi_minor = VISE_ABI_MINOR;
    host.ctx = nullptr;
    host.log = &fake_log;
    host.target_image = &fake_target;
    host.subscribe_event = &fake_subscribe;
    host.unsubscribe_event = &fake_unsubscribe;
    host.emit_event = &fake_emit;

    HMODULE mod = LoadLibraryA(asi_path);
    if (!mod) {
        std::printf("LoadLibrary failed: %lu\n", GetLastError());
        return 2;
    }
    using InitFn = vise_status_t(VISE_CALL*)(const vise_host_api_v1*, vise_plugin_info_v1*);
    auto init = reinterpret_cast<InitFn>(GetProcAddress(mod, "vise_plugin_init"));
    if (!init) {
        std::printf("vise_plugin_init export missing\n");
        return 2;
    }
    vise_plugin_info_v1 info{};
    const vise_status_t st = init(&host, &info);
    check(st == VISE_OK, "vise_plugin_init returns VISE_OK");
    check(g_rpc_cb != nullptr, "plugin subscribed to driftify:rpc");

    // Replace the checked prologues with callable stubs after binding succeeded.
    write_resolve_stub(kResolveRva);
    write_stub(kHandlingMapRva, g_map);
    write_stub(kGearboxRva, g_gearbox);

    const std::string h = handle_hex(veh, 0);
    std::string res;

    check(Rpc::call("{\"id\":1,\"op\":\"ping\"}", res) && has(res, "\"ok\":1"), "ping responds ok");

    // 1. get fInitialDriveMaxFlatVel (handling data)
    check(Rpc::call("{\"id\":2,\"op\":\"get\",\"h\":\"" + h + "\",\"f\":" +
                        std::to_string(joaat("fInitialDriveMaxFlatVel")) + "}",
                    res) &&
              has(res, "\"ok\":1") && has(res, "\"v\":90.3"),
          "get fInitialDriveMaxFlatVel = 90.3");

    // 2. get cheat power inactive -> 1.0, then set 1.4 -> delta 0.2 active 1
    check(Rpc::call("{\"id\":3,\"op\":\"get\",\"h\":\"" + h + "\",\"f\":" +
                        std::to_string(joaat("fCheatPowerIncrease")) + "}",
                    res) &&
              has(res, "\"v\":1") && has(res, "\"r\":0"),
          "inactive cheat power reads 1.0");
    check(Rpc::call("{\"id\":4,\"op\":\"set\",\"h\":\"" + h + "\",\"f\":" +
                        std::to_string(joaat("fCheatPowerIncrease")) + ",\"v\":1.4}",
                    res) &&
              has(res, "\"ok\":1"),
          "set fCheatPowerIncrease 1.4 ok");
    {
        float raw = 0.0f;
        uint8_t active = 0;
        std::memcpy(&raw, reinterpret_cast<void*>(c0c + 0xB8), 4);
        std::memcpy(&active, reinterpret_cast<void*>(c0c + 0xD9), 1);
        check(std::fabs(raw - 0.4f) < 1e-5f && active == 1, "C0C+0xB8 = 0.4 and C0C+0xD9 = 1");
    }
    check(Rpc::call("{\"id\":5,\"op\":\"get\",\"h\":\"" + h + "\",\"f\":" +
                        std::to_string(joaat("fCheatPowerIncrease")) + "}",
                    res) &&
              has(res, "\"v\":1.4"),
          "active cheat power reads 1.4");

    // The game copies the block into C0C+0x78 on the next frame and clears the
    // active byte; the effective power must then be read from C0C+0x78.
    {
        put<float>(c0c + 0x78, 0.4f);
        put<uint8_t>(c0c + 0xD9, 0);
        check(Rpc::call("{\"id\":105,\"op\":\"get\",\"h\":\"" + h + "\",\"f\":" +
                            std::to_string(joaat("fCheatPowerIncrease")) + "}",
                        res) &&
                  has(res, "\"v\":1.4"),
              "consumed cheat power (C0C+0x78, active cleared) reads 1.4");
        check(Rpc::call("{\"id\":106,\"op\":\"set\",\"h\":\"" + h + "\",\"f\":" +
                            std::to_string(joaat("fCheatPowerIncrease")) + ",\"v\":1.0}",
                        res) &&
                  has(res, "\"ok\":1"),
              "set fCheatPowerIncrease 1.0 ok");
        float back = 1.0f;
        uint8_t act = 0;
        std::memcpy(&back, reinterpret_cast<void*>(c0c + 0xB8), 4);
        std::memcpy(&act, reinterpret_cast<void*>(c0c + 0xD9), 1);
        check(std::fabs(back) < 1e-6f && act == 1, "reset writes block 0.0 and active 1");
        check(Rpc::call("{\"id\":107,\"op\":\"get\",\"h\":\"" + h + "\",\"f\":" +
                            std::to_string(joaat("fCheatPowerIncrease")) + "}",
                        res) &&
                  has(res, "\"v\":1,"),
              "pending reset reads 1.0");
    }

    // 3. brake/steer block: drive bias get/set, traction bias, friction
    check(Rpc::call("{\"id\":6,\"op\":\"get\",\"h\":\"" + h + "\",\"f\":" +
                        std::to_string(joaat("fDriveBiasFront")) + "}",
                    res) &&
              has(res, "\"v\":0.2"),
          "get fDriveBiasFront = 0.2 (0.4 / 0.4+1.6)");
    check(Rpc::call("{\"id\":7,\"op\":\"set\",\"h\":\"" + h + "\",\"f\":" +
                        std::to_string(joaat("fDriveBiasFront")) + ",\"v\":0.0}",
                    res) &&
              has(res, "\"ok\":1"),
          "set fDriveBiasFront 0.0 ok");
    // read back through the plugin (front/rear split is inside the brake block)
    check(Rpc::call("{\"id\":8,\"op\":\"braw\",\"h\":\"" + h + "\",\"o\":100}", res) &&
              has(res, "\"v\":0"),
          "brake block +0x64 (front) = 0.0 after 0 bias");
    check(Rpc::call("{\"id\":9,\"op\":\"braw\",\"h\":\"" + h + "\",\"o\":104}", res) &&
              has(res, "\"v\":1"),
          "brake block +0x68 (rear) = 1.0 after 0 bias");
    check(Rpc::call("{\"id\":10,\"op\":\"set\",\"h\":\"" + h + "\",\"f\":" +
                        std::to_string(joaat("fTractionBias")) + ",\"v\":0.6}",
                    res) &&
              has(res, "\"ok\":1"),
          "set fTractionBias 0.6 ok");
    check(Rpc::call("{\"id\":11,\"op\":\"braw\",\"h\":\"" + h + "\",\"o\":256}", res) &&
              has(res, "\"v\":0.6"),
          "brake block +0x100 = 0.6");
    check(Rpc::call("{\"id\":12,\"op\":\"set\",\"h\":\"" + h + "\",\"f\":" +
                        std::to_string(joaat("fTyreFrictionRear")) + ",\"v\":0.715}",
                    res) &&
              has(res, "\"ok\":1"),
          "set fTyreFrictionRear 0.715 ok");
    check(Rpc::call("{\"id\":13,\"op\":\"braw\",\"h\":\"" + h + "\",\"o\":336}", res) &&
              has(res, "\"v\":0.715"),
          "brake block +0x150 = 0.715");

    // 4. handling_data write clones CHandlingData per vehicle
    {
        uintptr_t before = 0;
        std::memcpy(&before, reinterpret_cast<void*>(c10 + 0x18), sizeof(before));
        check(before == handling, "C10+0x18 initially the shared CHandlingData");
        check(Rpc::call("{\"id\":14,\"op\":\"set\",\"h\":\"" + h + "\",\"f\":" +
                            std::to_string(joaat("fInitialDriveMaxFlatVel")) + ",\"v\":117.39}",
                        res) &&
                  has(res, "\"ok\":1"),
              "set fInitialDriveMaxFlatVel 117.39 ok");
        uintptr_t after = 0;
        std::memcpy(&after, reinterpret_cast<void*>(c10 + 0x18), sizeof(after));
        check(after != handling && after >= 0x10000, "C10+0x18 now points at a private clone");
        float shared = 0.0f, clone = 0.0f;
        std::memcpy(&shared, reinterpret_cast<void*>(handling + 0x9C), 4);
        std::memcpy(&clone, reinterpret_cast<void*>(after + 0x9C), 4);
        check(std::fabs(shared - 90.3f) < 1e-4f, "shared CHandlingData untouched (90.3)");
        check(std::fabs(clone - 117.39f) < 1e-3f, "clone has the written value 117.39");
        check(Rpc::call("{\"id\":15,\"op\":\"get\",\"h\":\"" + h + "\",\"f\":" +
                            std::to_string(joaat("fInitialDriveMaxFlatVel")) + "}",
                        res) &&
                  has(res, "\"v\":117.39"),
              "get reads the clone value 117.39");
        check(Rpc::call("{\"id\":16,\"op\":\"set\",\"h\":\"" + h + "\",\"f\":" +
                            std::to_string(joaat("fInitialDriveMaxFlatVel")) + ",\"v\":90.3}",
                        res) &&
                  has(res, "\"ok\":1"),
              "second write reuses the clone");
        uintptr_t again = 0;
        std::memcpy(&again, reinterpret_cast<void*>(c10 + 0x18), sizeof(again));
        check(again == after, "clone pointer unchanged on second write");
    }

    // 5. final drive through the gearbox transmission
    check(Rpc::call("{\"id\":17,\"op\":\"get\",\"h\":\"" + h + "\",\"f\":" +
                        std::to_string(joaat("fFinalDriveRatio")) + "}",
                    res) &&
              has(res, "\"v\":3.5"),
          "get fFinalDriveRatio = 3.5");
    check(Rpc::call("{\"id\":18,\"op\":\"set\",\"h\":\"" + h + "\",\"f\":" +
                        std::to_string(joaat("fFinalDriveRatio")) + ",\"v\":4.2}",
                    res) &&
              has(res, "\"ok\":1"),
          "set fFinalDriveRatio 4.2 ok");
    {
        float fd = 0.0f;
        std::memcpy(&fd, reinterpret_cast<void*>(g_gearbox + 0x10 + 0x78), 4);
        check(std::fabs(fd - 4.2f) < 1e-5f, "transmission +0x78 = 4.2");
    }

    // 6. top speed pct (C01 component)
    check(Rpc::call("{\"id\":19,\"op\":\"set\",\"h\":\"" + h + "\",\"f\":" +
                        std::to_string(joaat("fTopSpeedModifierPct")) + ",\"v\":16.0}",
                    res) &&
              has(res, "\"ok\":1"),
          "set fTopSpeedModifierPct 16 ok");
    {
        float pct = 0.0f;
        std::memcpy(&pct, reinterpret_cast<void*>(c01 + 0x460), 4);
        check(std::fabs(pct - 16.0f) < 1e-5f, "C01+0x460 = 16");
    }

    // 6b. batched get_many / set_many RPCs
    {
        const std::string fs1 = std::to_string(joaat("fInitialDriveMaxFlatVel")) + "," +
                                std::to_string(joaat("fDriveBiasFront"));
        check(Rpc::call("{\"id\":40,\"op\":\"get_many\",\"h\":\"" + h + "\",\"fs\":\"" + fs1 + "\"}", res) &&
                  has(res, "\"ok\":1") && has(res, "\"vs\":[90.3,0"),
              "get_many returns [max flat vel, drive bias] = [90.3, 0]");
        const std::string fs2 = std::to_string(joaat("fDriveBiasFront")) + "," +
                                std::to_string(joaat("fLowSpeedTractionLossMult"));
        check(Rpc::call("{\"id\":41,\"op\":\"set_many\",\"h\":\"" + h + "\",\"fs\":\"" + fs2 +
                            "\",\"vs\":\"0.5,0.25\"}",
                        res) &&
                  has(res, "\"ok\":1") && has(res, "\"vs\":[0.5,0.25"),
              "set_many writes bias 0.5 and low-speed loss 0.25");
        check(Rpc::call("{\"id\":42,\"op\":\"braw\",\"h\":\"" + h + "\",\"o\":100}", res) &&
                  has(res, "\"v\":1") &&
                  Rpc::call("{\"id\":43,\"op\":\"braw\",\"h\":\"" + h + "\",\"o\":104}", res) &&
                  has(res, "\"v\":1") &&
                  Rpc::call("{\"id\":44,\"op\":\"braw\",\"h\":\"" + h + "\",\"o\":264}", res) &&
                  has(res, "\"v\":0.25"),
              "set_many wrote brake block +0x64/+0x68 = 1/1 and +0x108 = 0.25");
    }

    // 7. gear telemetry
    check(Rpc::call("{\"id\":20,\"op\":\"gear\",\"h\":\"" + h + "\"}", res) &&
              has(res, "\"g\":2") && has(res, "\"c\":6"),
          "gear telemetry g=2 c=6");
    check(Rpc::call("{\"id\":21,\"op\":\"ratio\",\"h\":\"" + h + "\",\"g\":2}", res) &&
              has(res, "\"v\":2.1"),
          "gear ratio [2] = 2.1");

    // 8. raw probe
    check(Rpc::call("{\"id\":22,\"op\":\"raw\",\"h\":\"" + h + "\",\"o\":132}", res) &&
              has(res, "\"v\":0.123"),
          "raw probe CHandlingData+0x84 = 0.123");

    // 9. refusals
    check(Rpc::call("{\"id\":23,\"op\":\"set\",\"h\":\"" + h + "\",\"f\":" +
                        std::to_string(joaat("fGravity")) + ",\"v\":1.0}",
                    res) &&
              has(res, "\"ok\":0"),
          "fGravity write is refused");
    check(Rpc::call("{\"id\":24,\"op\":\"set\",\"h\":\"" + h + "\",\"f\":" +
                        std::to_string(joaat("fTractionBias")) + ",\"v\":1.5}",
                    res) &&
              has(res, "\"ok\":0"),
          "out-of-range value is refused");
    check(Rpc::call("{\"id\":25,\"op\":\"get\",\"h\":\"" + std::string(32, '0') + "\",\"f\":1}",
                    res) &&
              has(res, "\"ok\":0"),
          "null handle is refused");
    check(Rpc::call("{\"id\":26,\"op\":\"get\",\"h\":\"zzzz\",\"f\":1}", res) &&
              has(res, "\"ok\":0"),
          "bad handle hex is refused");
    check(Rpc::call("{\"id\":27,\"op\":\"get\",\"h\":\"" + h + "\",\"f\":12345}", res) &&
              has(res, "\"ok\":0"),
          "unknown field hash is refused");

    // 10. Kerosene drivetrain detection ("kero" RPC reads drivetrain.ini)
    check(Rpc::call("{\"id\":28,\"op\":\"kero\"}", res) && has(res, "\"ok\":1") && has(res, "\"p\":0"),
          "kero: no Kerosene ini -> present=0");
    {
        wchar_t tmp_dir[MAX_PATH]{};
        GetTempPathW(MAX_PATH, tmp_dir);
        std::wstring ini_path = std::wstring(tmp_dir) + L"driftify_kero_test.ini";
        SetEnvironmentVariableW(L"DRIFTIFY_KERO_INI", ini_path.c_str());
        auto write_ini = [&](const char* text) {
            HANDLE f = CreateFileW(ini_path.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS,
                                   FILE_ATTRIBUTE_NORMAL, nullptr);
            if (f == INVALID_HANDLE_VALUE)
                return;
            DWORD written = 0;
            WriteFile(f, text, static_cast<DWORD>(std::strlen(text)), &written, nullptr);
            CloseHandle(f);
        };
        write_ini("# Kerosene\ntrans_mode=0\nenabled=0\nauto_hold_gear=1\n");
        check(Rpc::call("{\"id\":29,\"op\":\"kero\"}", res) && has(res, "\"p\":1") && has(res, "\"e\":0"),
              "kero: enabled=0 -> p=1 e=0");
        write_ini("enabled=1\r\n");
        check(Rpc::call("{\"id\":30,\"op\":\"kero\"}", res) && has(res, "\"p\":1") && has(res, "\"e\":1"),
              "kero: enabled=1 -> p=1 e=1");
        write_ini("enabled = 1\n");
        check(Rpc::call("{\"id\":31,\"op\":\"kero\"}", res) && has(res, "\"e\":1"),
              "kero: enabled = 1 (spaces) -> e=1");
        DeleteFileW(ini_path.c_str());
        check(Rpc::call("{\"id\":32,\"op\":\"kero\"}", res) && has(res, "\"p\":0"),
              "kero: missing file -> p=0");
        SetEnvironmentVariableW(L"DRIFTIFY_KERO_INI", nullptr);
    }

    std::printf("\nRESULT failures=%d\n", g_failures);
    return g_failures == 0 ? 0 : 1;
}
