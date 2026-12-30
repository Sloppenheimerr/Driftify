// driftify_core.cpp - Driftify native helper plugin for VISE (C ABI 1.x).
//
// Replaces the private patches Driftify used to carry inside vise_core.dll so
// the shipped VISE core can stay stock (VISE 1.2.x). All game-specific memory
// work lives here instead:
//   - extended handling fields (brake/steer PSIN block, C01/C10/C0C components,
//     gearbox transmission final drive),
//   - absolute fCheatPowerIncrease (C0C+0xB8 delta, +0xD9 active),
//   - per-vehicle CHandlingData clone so tuned handling stays on one car,
//   - read-only raw handling probes,
//   - transmission telemetry (gear, gear count, gear ratio table).
//
// The VISE public ABI cannot register native handlers from an external plugin,
// so driftify.luau talks to this plugin over synchronous host events:
//   request  "driftify:rpc"     { "id": N, "op": "...", ... }
//   response "driftify:rpc_res" { "id": N, "ok": 0|1, ... }
//
// Portions of the field table, resolver, ECS component lookup, brake/steer
// block lookup, gearbox lookup and guarded memory helpers are adapted from
// VISE core's vehicle_handling_natives.cpp (MIT licensed).
//
// Build: build.ps1 (MSVC x64 -> driftify-core.asi)

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

#include <vise.h>

#include "driftify_overlay.hpp"

#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <limits>
#include <mutex>
#include <string>
#include <string_view>
#include <unordered_map>

namespace {

constexpr const char* kPluginVersion = "0.2.0";
constexpr uintptr_t kMinValidPtr = 0x10000u;
constexpr uint32_t kMaxComponentsPerEntity = 256u;
constexpr uint64_t kMaxComponentStride = 0x100000u;
constexpr std::size_t kComponentPoolSpanSize = 0x10u;
constexpr uint64_t kGameImageSize1021 = 0x0B06D000ull;

// Game image RVAs (GTA VI 1.0.2.1, game_scarlett_master.exe).
constexpr uintptr_t kResolveVehicleRva = 0x00D35050u;
constexpr uintptr_t kEcsComponentsPerEntityRva = 0x0ABBDFE4u;
constexpr uintptr_t kEcsIndexTableRva = 0x0ABBDFF0u;
constexpr uintptr_t kEcsPoolsRva = 0x0ABBE000u;
constexpr uintptr_t kHandlingMapRva = 0x04FE37F0u;
constexpr uintptr_t kBrakeClassGetterRva = 0x008DFED0u;
constexpr uintptr_t kBrakeClassGlobalRva = 0x06DC9BC0u;
constexpr uintptr_t kBrakeClassVtableRva = 0x065594C0u;
constexpr uintptr_t kGearboxCompRva = 0x05056860u;

// Vehicle / ECS layout.
constexpr std::size_t kEntityTypeOffset = 0x30u;
constexpr uint8_t kEntityTypeVehicle = 2u;
constexpr std::size_t kEcsHandleOffset = 0x9Cu;
constexpr uint32_t kEcsDomainMask = 0x003E0000u;
constexpr uint32_t kEcsDomainTag = 0x00040000u;
constexpr uint32_t kEcsSlotMask = 0x0001FFFFu;
constexpr uint16_t kEcsAbsentIndex = 0xFFFFu;

constexpr uint8_t kCompC01 = 0x01u;
constexpr uint8_t kCompC0C = 0x0Cu;
constexpr uint8_t kCompC10 = 0x10u;
constexpr uint8_t kCompC11 = 0x11u;
constexpr uint8_t kCompC12 = 0x12u;
constexpr uint8_t kCompC16 = 0x16u;
constexpr uint8_t kCompC2E = 0x2Eu;

constexpr std::size_t kC01DeformScaleOffset = 0x284u;
constexpr std::size_t kC01GravityOffset = 0x448u;
constexpr std::size_t kC01TopSpeedPctOffset = 0x460u;
constexpr std::size_t kC0CCheatPowerOffset = 0xB8u;
constexpr std::size_t kC0CCheatPowerActiveOffset = 0xD9u;
constexpr std::size_t kC10HandlingDataOffset = 0x18u;
constexpr std::size_t kC10MaxSpeedScaleOffset = 0x8Cu;
constexpr std::size_t kHandlingMaxFlatVelOffset = 0x9Cu;
constexpr std::size_t kHandlingDataSize = 0xF8u;
constexpr std::size_t kHandlingRawReadMaxOffset = 0x1000u;

constexpr std::size_t kBrakeClassKeyOffset = 0x68u;
constexpr uint32_t kHandlingMapBlocksOffset = 0x28u;
constexpr uint32_t kHandlingMapGroupsOffset = 0x30u;
constexpr uint32_t kHandlingMapControlOffset = 0x38u;
constexpr uint32_t kHandlingMapGroupSize = 0x90u;
constexpr uint32_t kHandlingMapMaxGroups = 1u << 20;
constexpr std::size_t kBrakeDataSize = 0x210u;
constexpr std::size_t kBrakeDriveBiasFrontOffset = 0x64u;
constexpr std::size_t kBrakeDriveBiasRearOffset = 0x68u;
constexpr std::size_t kBrakeForceOffset = 0xB4u;
constexpr std::size_t kBrakeHandbrakeForceOffset = 0xCCu;
constexpr std::size_t kBrakeTractionBiasOffset = 0x100u;
constexpr std::size_t kBrakeLowSpeedTractionLossOffset = 0x108u;
constexpr std::size_t kBrakeTyreFrictionFrontOffset = 0x13Cu;
constexpr std::size_t kBrakeTyreFrictionRearOffset = 0x150u;
constexpr std::size_t kBrakeTyreFrontPeakOffset = 0x140u;
constexpr std::size_t kBrakeTyreFrontSlideOffset = 0x144u;
constexpr std::size_t kBrakeTyreFrontCurveOffset = 0x148u;
constexpr std::size_t kBrakeTyreRearPeakOffset = 0x154u;
constexpr std::size_t kBrakeTyreRearSlideOffset = 0x158u;
constexpr std::size_t kBrakeTyreRearCurveOffset = 0x15Cu;
constexpr std::size_t kBrakeRawReadMaxOffset = 0x210u;

constexpr std::size_t kGearboxTransmissionOffset = 0x10u;
constexpr std::size_t kTransmissionCarOffset = 0x00u;
constexpr std::size_t kTransmissionFinalDriveOffset = 0x78u;
// C10+0x8C (top-speed / max-speed factor) relative to transmission (C10+0x10).
constexpr std::size_t kTransmissionMaxSpeedScaleOffset = 0x7Cu;
constexpr std::size_t kTransmissionGearRatioTableOffset = 0x28u;
constexpr std::size_t kTransmissionCurrentGearOffset = 0xC4u;
constexpr std::size_t kTransmissionBlendOffset = 0xC8u;
constexpr std::size_t kTransmissionGearCountOffset = 0xD4u;
constexpr std::size_t kTransmissionReverseIndexOffset = 0xE4u;
constexpr std::size_t kTransmissionForwardIndexOffset = 0xE8u;

constexpr std::size_t kC11CustomSpeedMult0Offset = 0xCD0u;
constexpr std::size_t kC11CustomSpeedMult1Offset = 0xCD4u;
constexpr std::size_t kC11CustomSpeedMult2Offset = 0xCD8u;
constexpr std::size_t kC11CustomSpeedFlagsOffset = 0x3078u;
constexpr uint8_t kC11CustomSpeedEnableBit = 0x02u;

constexpr std::size_t kC12NitrousLevelOffset = 0xA4u;
constexpr std::size_t kC12NitrousCapacityOffset = 0xA8u;
constexpr std::size_t kC16ExteriorDirtOffset = 0xA4u;
constexpr std::size_t kC16InteriorDirtOffset = 0xACu;
constexpr std::size_t kC2EPetrolHealthOverrideOffset = 0x244u;

constexpr uint32_t kFieldGravity = 0xA32079A6u;
constexpr uint32_t kFieldCheatPower = 0x8BF3CD78u;

enum class StorageKind : uint8_t {
    handling_data_f32,
    brake_steer_block_f32,
    final_drive_f32,
    component_f32,
    cheat_power_f32,
    custom_speed_mult,
};

struct FieldDesc {
    const char* name;
    uint32_t hash_ci;
    uint32_t hash_cs;
    StorageKind kind;
    uint8_t component_id;
    uint32_t offset;
    float min_value;
    float max_value;
};

// Verified 1.0.2.1 vehicle handling & physics field table (same entries and
// hashes as the VISE handling natives Driftify was built against).
constexpr std::array<FieldDesc, 28> kFields = {{
    {"fInitialDriveMaxFlatVel", 0xF4AD9F47u, 0x97148F7Fu, StorageKind::handling_data_f32, kCompC10, (uint32_t)kHandlingMaxFlatVelOffset, 0.1f, 300.0f},
    {"fDriveBiasFront", 0x59B39F0Eu, 0xE2971AA2u, StorageKind::brake_steer_block_f32, kCompC10, (uint32_t)kBrakeDriveBiasFrontOffset, 0.0f, 1.0f},
    {"fBrakeForce", 0x23AC9FD3u, 0xE490391Bu, StorageKind::brake_steer_block_f32, kCompC10, (uint32_t)kBrakeForceOffset, 0.0f, 100.0f},
    {"fHandBrakeForce", 0xF6FA7A7Bu, 0x4317F291u, StorageKind::brake_steer_block_f32, kCompC10, (uint32_t)kBrakeHandbrakeForceOffset, 0.0f, 100.0f},
    {"fLowSpeedTractionLossMult", 0xB209F2CAu, 0xC2D58F77u, StorageKind::brake_steer_block_f32, kCompC10, (uint32_t)kBrakeLowSpeedTractionLossOffset, 0.0f, 100.0f},
    {"fTractionBias", 0xEEBC66DBu, 0x26689441u, StorageKind::brake_steer_block_f32, kCompC10, (uint32_t)kBrakeTractionBiasOffset, 0.0f, 1.0f},
    {"fTyreFrictionFront", 0xEC679668u, 0x343896E0u, StorageKind::brake_steer_block_f32, kCompC10, (uint32_t)kBrakeTyreFrictionFrontOffset, 0.0f, 100.0f},
    {"fTyreFrictionRear", 0x9E9AF8CFu, 0x2EC6E339u, StorageKind::brake_steer_block_f32, kCompC10, (uint32_t)kBrakeTyreFrictionRearOffset, 0.0f, 100.0f},
    {"fTyreGripFrontPeak", 0x2EC01283u, 0x6B71A384u, StorageKind::brake_steer_block_f32, kCompC10, (uint32_t)kBrakeTyreFrontPeakOffset, 0.0f, 100.0f},
    {"fTyreGripFrontSlide", 0x7265C6A9u, 0x450120D4u, StorageKind::brake_steer_block_f32, kCompC10, (uint32_t)kBrakeTyreFrontSlideOffset, 0.0f, 100.0f},
    {"fTyreGripFrontCurve", 0xA375B472u, 0xE057B889u, StorageKind::brake_steer_block_f32, kCompC10, (uint32_t)kBrakeTyreFrontCurveOffset, 0.0f, 100.0f},
    {"fTyreGripRearPeak", 0x1F4B80B6u, 0xF2F1D5BFu, StorageKind::brake_steer_block_f32, kCompC10, (uint32_t)kBrakeTyreRearPeakOffset, 0.0f, 100.0f},
    {"fTyreGripRearSlide", 0x565C0C4Eu, 0x269363DCu, StorageKind::brake_steer_block_f32, kCompC10, (uint32_t)kBrakeTyreRearSlideOffset, 0.0f, 100.0f},
    {"fTyreGripRearCurve", 0xC83C683Du, 0x4A47215Du, StorageKind::brake_steer_block_f32, kCompC10, (uint32_t)kBrakeTyreRearCurveOffset, 0.0f, 100.0f},
    {"fFinalDriveRatio", 0x66084525u, 0xD752DF18u, StorageKind::final_drive_f32, kCompC10, (uint32_t)kTransmissionFinalDriveOffset, 0.1f, 20.0f},
    {"fMaxSpeedScale", 0x69D41173u, 0x540C40BAu, StorageKind::component_f32, kCompC10, (uint32_t)kC10MaxSpeedScaleOffset, 0.0f, 10.0f},
    {"fTopSpeedModifierPct", 0xC5135D47u, 0x8306BA84u, StorageKind::component_f32, kCompC01, (uint32_t)kC01TopSpeedPctOffset, -99.0f, 100.0f},
    {"fGravity", kFieldGravity, 0x7B49250Eu, StorageKind::component_f32, kCompC01, (uint32_t)kC01GravityOffset, -100.0f, 100.0f},
    {"fDeformationScale", 0xC7B6A129u, 0xDA343A16u, StorageKind::component_f32, kCompC01, (uint32_t)kC01DeformScaleOffset, 0.0f, 10.0f},
    {"fCheatPowerIncrease", kFieldCheatPower, 0xEFAF5237u, StorageKind::cheat_power_f32, kCompC0C, (uint32_t)kC0CCheatPowerOffset, 0.1f, 20.0f},
    {"fCustomSpeedMult0", 0x4F14ACE9u, 0x02EA29A8u, StorageKind::custom_speed_mult, kCompC11, (uint32_t)kC11CustomSpeedMult0Offset, 0.0f, 10.0f},
    {"fCustomSpeedMult1", 0x3C528765u, 0xF053047Au, StorageKind::custom_speed_mult, kCompC11, (uint32_t)kC11CustomSpeedMult1Offset, 0.0f, 10.0f},
    {"fCustomSpeedMult2", 0xF4697790u, 0x1D2A5E28u, StorageKind::custom_speed_mult, kCompC11, (uint32_t)kC11CustomSpeedMult2Offset, 0.0f, 10.0f},
    {"fNitrousLevel", 0xA7726941u, 0x4C73100Cu, StorageKind::component_f32, kCompC12, (uint32_t)kC12NitrousLevelOffset, 0.0f, 10000.0f},
    {"fNitrousCapacity", 0xDCF98A34u, 0x72360CA7u, StorageKind::component_f32, kCompC12, (uint32_t)kC12NitrousCapacityOffset, 0.0f, 10000.0f},
    {"fExteriorDirtLevel", 0xA27B84A8u, 0x75141F45u, StorageKind::component_f32, kCompC16, (uint32_t)kC16ExteriorDirtOffset, 0.0f, 1.0f},
    {"fInteriorDirtLevel", 0x28E04A93u, 0x571C354Cu, StorageKind::component_f32, kCompC16, (uint32_t)kC16InteriorDirtOffset, 0.0f, 1.0f},
    {"fPetrolTankHealthOverride", 0xEB31A771u, 0x47E8469Fu, StorageKind::component_f32, kCompC2E, (uint32_t)kC2EPetrolHealthOverrideOffset, 0.0f, 10000.0f},
}};

struct ResolvedTarget {
    uintptr_t component_addr = 0;
    uintptr_t target_addr = 0;
    uintptr_t aux_addr = 0;
};

struct State {
    const vise_host_api_v1* host = nullptr;
    vise_handle_t rpc_sub{};
    vise_handle_t ui_sub{};
    vise_handle_t hud_sub{};
    std::atomic<bool> faulted{false};

    std::mutex bind_mu;
    bool resolved = false;
    bool failed = false;

    uintptr_t image_base = 0;
    uint64_t image_size = 0;

    uintptr_t (*resolve_vehicle)(const uint64_t*) = nullptr;
    uintptr_t (*handling_map)(uint32_t) = nullptr;
    uintptr_t (*gearbox_comp)(uint32_t) = nullptr;
    uintptr_t ecs_components_per_entity_addr = 0;
    uintptr_t ecs_index_table_addr = 0;
    uintptr_t ecs_pools_addr = 0;
    uintptr_t brake_class_global_addr = 0;
    uintptr_t brake_vtable_addr = 0;

    std::mutex mu;
    std::unordered_map<uintptr_t, uintptr_t> clones;
    std::unordered_map<uintptr_t, std::pair<uint32_t, uintptr_t>> brake_blocks; // veh_ptr -> (ecs id, brake/steer block)
    std::unordered_map<uintptr_t, float> fd_watch; // per-vehicle desired physical final drive
    uint32_t clones_made = 0;

    bool logged_no_bind = false;
};

State g_state;

constexpr char kEventRequest[] = "driftify:rpc";
constexpr char kEventResponse[] = "driftify:rpc_res";
constexpr char kEventUi[] = "driftify:ui";
constexpr char kEventHud[] = "driftify:hud";

vise_str_view_t view_of(const char* text) noexcept
{
    return vise_str_view_t{text, text ? std::strlen(text) : 0u};
}

void log_text(vise_log_level_t level, const char* text) noexcept
{
    if (g_state.host && g_state.host->log)
        g_state.host->log(g_state.host->ctx, level, view_of(text));
}

void log_line(vise_log_level_t level, const std::string& text) noexcept
{
    if (g_state.host && g_state.host->log)
        g_state.host->log(g_state.host->ctx, level, vise_str_view_t{text.c_str(), text.size()});
}

// ---------------------------------------------------------------------------
// Guarded memory access (VirtualQuery range check + SEH-guarded memcpy).
// ---------------------------------------------------------------------------

bool range_has_protection(uintptr_t addr, std::size_t size, DWORD required_mask) noexcept
{
    if (addr < kMinValidPtr || size == 0u || addr > (std::numeric_limits<uintptr_t>::max)() - size)
        return false;
    uintptr_t cursor = addr;
    const uintptr_t end = addr + size;
    while (cursor < end) {
        MEMORY_BASIC_INFORMATION mbi{};
        if (!::VirtualQuery(reinterpret_cast<const void*>(cursor), &mbi, sizeof(mbi)))
            return false;
        if (mbi.State != MEM_COMMIT || (mbi.Protect & (PAGE_GUARD | PAGE_NOACCESS)) != 0u ||
            (mbi.Protect & required_mask) == 0u) {
            return false;
        }
        const uintptr_t region_end = reinterpret_cast<uintptr_t>(mbi.BaseAddress) + mbi.RegionSize;
        if (region_end <= cursor)
            return false;
        cursor = region_end;
    }
    return true;
}

struct MemcpyArgs {
    void* dst;
    const void* src;
    std::size_t size;
};

bool guarded_memcpy(MemcpyArgs* args) noexcept
{
    __try {
        std::memcpy(args->dst, args->src, args->size);
        return true;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return false;
    }
}

bool read_bytes(uintptr_t addr, void* dst, std::size_t size) noexcept
{
    if (addr < kMinValidPtr || dst == nullptr || size == 0u)
        return false;
    constexpr DWORD kReadMask = PAGE_READONLY | PAGE_READWRITE | PAGE_WRITECOPY |
                                PAGE_EXECUTE_READ | PAGE_EXECUTE_READWRITE |
                                PAGE_EXECUTE_WRITECOPY;
    if (!range_has_protection(addr, size, kReadMask))
        return false;
    MemcpyArgs args{dst, reinterpret_cast<const void*>(addr), size};
    return guarded_memcpy(&args);
}

bool write_bytes(uintptr_t addr, const void* src, std::size_t size) noexcept
{
    if (addr < kMinValidPtr || src == nullptr || size == 0u)
        return false;
    constexpr DWORD kWriteMask =
        PAGE_READWRITE | PAGE_WRITECOPY | PAGE_EXECUTE_READWRITE | PAGE_EXECUTE_WRITECOPY;
    if (!range_has_protection(addr, size, kWriteMask))
        return false;
    MemcpyArgs args{reinterpret_cast<void*>(addr), src, size};
    return guarded_memcpy(&args);
}

template <typename T>
bool read_val(uintptr_t addr, T& out) noexcept
{
    return read_bytes(addr, &out, sizeof(T));
}

template <typename T>
bool write_val(uintptr_t addr, const T& value) noexcept
{
    return write_bytes(addr, &value, sizeof(T));
}

// ---------------------------------------------------------------------------
// Guarded game function calls.
// ---------------------------------------------------------------------------

void note_fault(const char* where) noexcept
{
    bool expected = false;
    if (g_state.faulted.compare_exchange_strong(expected, true)) {
        log_line(VISE_LOG_ERROR,
                 std::string("driftify-core: guarded game call faulted (") + where +
                     "); handling helpers disabled until the game restarts");
    }
}

struct ResolveCall {
    uintptr_t (*fn)(const uint64_t*);
    const uint64_t* handle;
    uintptr_t result;
};

bool guarded_resolve(ResolveCall* call) noexcept
{
    __try {
        call->result = call->fn(call->handle);
        return true;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return false;
    }
}

struct EntityCompCall {
    uintptr_t (*fn)(uint32_t);
    uint32_t entity_id;
    uintptr_t result;
};

bool guarded_entity_comp(EntityCompCall* call) noexcept
{
    __try {
        call->result = call->fn(call->entity_id);
        return true;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return false;
    }
}

uintptr_t resolve_vehicle_ptr(uint64_t lo, uint64_t hi) noexcept
{
    if (!g_state.resolve_vehicle || g_state.faulted.load(std::memory_order_acquire))
        return 0u;
    alignas(16) const uint64_t handle[2]{lo, hi};
    ResolveCall call{g_state.resolve_vehicle, handle, 0u};
    if (!guarded_resolve(&call)) {
        note_fault("resolve_vehicle");
        return 0u;
    }
    return call.result >= kMinValidPtr ? call.result : 0u;
}

uintptr_t ecs_entity_component(uintptr_t veh_ptr, uint8_t component_id) noexcept
{
    if (veh_ptr < kMinValidPtr || g_state.ecs_components_per_entity_addr < kMinValidPtr ||
        g_state.ecs_index_table_addr < kMinValidPtr || g_state.ecs_pools_addr < kMinValidPtr) {
        return 0u;
    }
    uint8_t entity_type = 0u;
    uint32_t ecs_handle = 0u;
    if (!read_val(veh_ptr + kEntityTypeOffset, entity_type) ||
        entity_type != kEntityTypeVehicle ||
        !read_val(veh_ptr + kEcsHandleOffset, ecs_handle)) {
        return 0u;
    }
    if ((ecs_handle & kEcsDomainMask) != kEcsDomainTag)
        return 0u;
    const uint32_t slot = ecs_handle & kEcsSlotMask;
    uint32_t comps_per_entity = 0u;
    uintptr_t index_table = 0u;
    uintptr_t pools = 0u;
    if (!read_val(g_state.ecs_components_per_entity_addr, comps_per_entity) ||
        comps_per_entity <= component_id || comps_per_entity > kMaxComponentsPerEntity ||
        !read_val(g_state.ecs_index_table_addr, index_table) || index_table < kMinValidPtr ||
        !read_val(g_state.ecs_pools_addr, pools) || pools < kMinValidPtr) {
        return 0u;
    }
    const uint64_t flat_idx =
        static_cast<uint64_t>(slot) * static_cast<uint64_t>(comps_per_entity) +
        static_cast<uint64_t>(component_id);
    if (flat_idx > ((std::numeric_limits<uintptr_t>::max)() - index_table) / sizeof(uint16_t))
        return 0u;
    uint16_t dense_idx = kEcsAbsentIndex;
    if (!read_val(index_table + static_cast<uintptr_t>(flat_idx) * sizeof(uint16_t), dense_idx) ||
        dense_idx == kEcsAbsentIndex) {
        return 0u;
    }
    const uintptr_t span_addr =
        pools + static_cast<uintptr_t>(component_id) * kComponentPoolSpanSize;
    uintptr_t pool_base = 0u;
    uint64_t elem_stride = 0u;
    if (!read_val(span_addr, pool_base) || pool_base < kMinValidPtr ||
        !read_val(span_addr + sizeof(uintptr_t), elem_stride) || elem_stride == 0u ||
        elem_stride > kMaxComponentStride) {
        return 0u;
    }
    const uint64_t byte_offset = static_cast<uint64_t>(dense_idx) * elem_stride;
    if (byte_offset > (std::numeric_limits<uintptr_t>::max)() - pool_base)
        return 0u;
    return pool_base + static_cast<uintptr_t>(byte_offset);
}

uint32_t handling_map_hash(uint32_t key) noexcept
{
    key ^= key >> 16;
    key *= 0x85EBCA6Bu;
    key ^= key >> 13;
    key *= 0xC2B2AE35u;
    key ^= key >> 16;
    return key;
}

// Brake/steer handling block (PSIN class 0xEDF48412) from the car's handling map.
uintptr_t find_brake_steer_block(uintptr_t veh_ptr) noexcept
{
    if (!g_state.handling_map || veh_ptr < kMinValidPtr ||
        g_state.brake_class_global_addr < kMinValidPtr ||
        g_state.brake_vtable_addr < kMinValidPtr || g_state.faulted.load()) {
        return 0u;
    }
    uint32_t entity_id = 0u;
    if (!read_val(veh_ptr + kEcsHandleOffset, entity_id))
        return 0u;
    // The brake/steer block is stable for a vehicle instance. Cache it so a
    // batched get_many/set_many over many brake-block fields (and repeated
    // stats refreshes) does the hash-table walk once instead of per field.
    // Key by (veh_ptr, ecs entity id) so a reused vehicle address misses.
    {
        std::lock_guard<std::mutex> guard(g_state.mu);
        const auto it = g_state.brake_blocks.find(veh_ptr);
        if (it != g_state.brake_blocks.end() && it->second.first == entity_id)
            return it->second.second;
    }
    EntityCompCall call{g_state.handling_map, entity_id, 0u};
    if (!guarded_entity_comp(&call)) {
        note_fault("handling_map");
        return 0u;
    }
    const uintptr_t map = call.result;
    if (map < kMinValidPtr)
        return 0u;

    uintptr_t klass = 0u;
    uint32_t key = 0u;
    if (!read_val(g_state.brake_class_global_addr, klass) || klass < kMinValidPtr ||
        !read_val(klass + kBrakeClassKeyOffset, key)) {
        return 0u;
    }
    uint32_t groups = 0u;
    uintptr_t control = 0u;
    uintptr_t blocks = 0u;
    if (!read_val(map + kHandlingMapGroupsOffset, groups) || groups == 0u ||
        groups > kHandlingMapMaxGroups || (groups & (groups - 1u)) != 0u ||
        !read_val(map + kHandlingMapControlOffset, control) || control < kMinValidPtr ||
        !read_val(map + kHandlingMapBlocksOffset, blocks) || blocks < kMinValidPtr) {
        return 0u;
    }
    const uint32_t hash = handling_map_hash(key);
    const uint8_t tag = static_cast<uint8_t>(hash & 0x7Fu);
    uint32_t g = hash >> 7;
    for (uint32_t n = 0u; n < groups; ++n, ++g) {
        const uintptr_t group =
            control + static_cast<uintptr_t>(g & (groups - 1u)) * kHandlingMapGroupSize;
        bool empty = false;
        for (uint32_t i = 0u; i < 16u; ++i) {
            uint8_t ctrl = 0u;
            if (!read_val(group + i, ctrl))
                return 0u;
            if (ctrl == 0x80u)
                empty = true;
            if (ctrl != tag)
                continue;
            uint32_t entry_key = 0u;
            uint32_t index = 0u;
            if (!read_val(group + 0x10u + static_cast<uintptr_t>(i) * 8u, entry_key) ||
                entry_key != key ||
                !read_val(group + 0x14u + static_cast<uintptr_t>(i) * 8u, index)) {
                continue;
            }
            uintptr_t block = 0u;
            uintptr_t vtable = 0u;
            if (!read_val(blocks + static_cast<uintptr_t>(index) * sizeof(uintptr_t), block) ||
                block < kMinValidPtr || !read_val(block, vtable) ||
                vtable != g_state.brake_vtable_addr) {
                return 0u;
            }
            {
                std::lock_guard<std::mutex> guard(g_state.mu);
                g_state.brake_blocks[veh_ptr] = std::make_pair(entity_id, block);
            }
            return block;
        }
        if (empty)
            return 0u;
    }
    return 0u;
}

uintptr_t ensure_unique_handling_clone(uintptr_t veh_ptr, uintptr_t c10_comp,
                                       uintptr_t live_ptr) noexcept
{
    if (veh_ptr == 0u || c10_comp == 0u)
        return live_ptr;
    {
        std::lock_guard<std::mutex> guard(g_state.mu);
        const auto it = g_state.clones.find(veh_ptr);
        if (it != g_state.clones.end() && it->second == live_ptr)
            return live_ptr;
        if (g_state.clones_made >= 4096u)
            return live_ptr;
    }
    alignas(16) uint8_t copy[kHandlingDataSize]{};
    if (!read_bytes(live_ptr, copy, sizeof(copy)))
        return live_ptr;
    void* mem = ::VirtualAlloc(nullptr, 0x1000u, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
    if (mem == nullptr)
        return live_ptr;
    const uintptr_t clone = reinterpret_cast<uintptr_t>(mem);
    if (!write_bytes(clone, copy, sizeof(copy)))
        return live_ptr;
    uintptr_t clone_ptr = clone;
    if (!write_bytes(c10_comp + kC10HandlingDataOffset, &clone_ptr, sizeof(clone_ptr)))
        return live_ptr;
    std::lock_guard<std::mutex> guard(g_state.mu);
    g_state.clones[veh_ptr] = clone;
    ++g_state.clones_made;
    return clone;
}

uintptr_t resolve_transmission(uintptr_t veh_ptr) noexcept
{
    if (!g_state.gearbox_comp || veh_ptr < kMinValidPtr || g_state.faulted.load())
        return 0u;
    uint32_t entity_id = 0u;
    if (!read_val(veh_ptr + kEcsHandleOffset, entity_id))
        return 0u;
    EntityCompCall call{g_state.gearbox_comp, entity_id, 0u};
    if (!guarded_entity_comp(&call)) {
        note_fault("gearbox_comp");
        return 0u;
    }
    const uintptr_t gearbox = call.result;
    if (gearbox < kMinValidPtr)
        return 0u;
    const uintptr_t tx = gearbox + kGearboxTransmissionOffset;
    uintptr_t car = 0u;
    if (!read_val(tx + kTransmissionCarOffset, car) || car != veh_ptr)
        return 0u;
    return tx;
}

// Final-drive invariant watcher (Take-Off + Top Speed): the stored physical
// final drive must always equal desired_base / max_speed_factor. Runs inside
// the cheap 'gear' RPC (called from Lua at 5-20 Hz) so it needs no extra RPC.
void enforce_final_drive_watch(uintptr_t veh_ptr, uintptr_t tx) noexcept
{
    if (tx == 0u)
        return;
    const auto it = g_state.fd_watch.find(veh_ptr);
    if (it == g_state.fd_watch.end())
        return;
    const float base = it->second;
    if (!(base > 0.0f))
        return;
    float fd = 0.0f;
    float mfac = 0.0f;
    if (!read_val(tx + kTransmissionFinalDriveOffset, fd) || !std::isfinite(fd))
        return;
    if (!read_val(tx + kTransmissionMaxSpeedScaleOffset, mfac) || !std::isfinite(mfac) ||
        mfac <= 0.05f)
        return;
    const float want = std::clamp(base / mfac, 0.1f, 20.0f);
    if (std::fabs(fd - want) > 0.01f && write_val(tx + kTransmissionFinalDriveOffset, want)) {
        char line[160]{};
        std::snprintf(line, sizeof(line),
                      "[driftify-core] FINAL DRIVE re-applied: %.3f -> %.3f (base %.3f / max-speed x%.2f)",
                      static_cast<double>(fd), static_cast<double>(want), static_cast<double>(base),
                      static_cast<double>(mfac));
        log_line(VISE_LOG_INFO, line);
    }
}

const FieldDesc* find_field(uint32_t hash) noexcept
{
    if (hash == 0u)
        return nullptr;
    for (const auto& field : kFields) {
        if (field.hash_ci == hash || field.hash_cs == hash)
            return &field;
    }
    return nullptr;
}

bool resolve_field_target(uintptr_t veh_ptr, const FieldDesc& field, ResolvedTarget& out,
                          bool allow_clone) noexcept
{
    out = {};
    const uintptr_t comp = ecs_entity_component(veh_ptr, field.component_id);
    if (comp < kMinValidPtr)
        return false;
    switch (field.kind) {
    case StorageKind::component_f32:
        out.component_addr = comp;
        out.target_addr = comp + field.offset;
        return true;
    case StorageKind::handling_data_f32: {
        uintptr_t handling_ptr = 0u;
        if (!read_val(comp + kC10HandlingDataOffset, handling_ptr) ||
            handling_ptr < kMinValidPtr) {
            return false;
        }
        if (allow_clone)
            handling_ptr = ensure_unique_handling_clone(veh_ptr, comp, handling_ptr);
        out.component_addr = comp;
        out.target_addr = handling_ptr + field.offset;
        return true;
    }
    case StorageKind::brake_steer_block_f32: {
        const uintptr_t block = find_brake_steer_block(veh_ptr);
        if (block < kMinValidPtr)
            return false;
        out.component_addr = block;
        out.target_addr = block + field.offset;
        if (field.offset == kBrakeDriveBiasFrontOffset)
            out.aux_addr = block + kBrakeDriveBiasRearOffset;
        return true;
    }
    case StorageKind::final_drive_f32: {
        const uintptr_t tx = resolve_transmission(veh_ptr);
        if (tx == 0u)
            return false;
        out.component_addr = tx;
        out.target_addr = tx + field.offset;
        return true;
    }
    case StorageKind::cheat_power_f32:
        out.component_addr = comp;
        out.target_addr = comp + field.offset;
        out.aux_addr = comp + kC0CCheatPowerActiveOffset;
        return true;
    case StorageKind::custom_speed_mult:
        out.component_addr = comp;
        out.target_addr = comp + field.offset;
        out.aux_addr = comp + kC11CustomSpeedFlagsOffset;
        return true;
    }
    return false;
}

bool read_resolved_field(const FieldDesc& field, const ResolvedTarget& target,
                         float& out_value, float& out_raw, float& out_aux_f32,
                         uint8_t& out_aux, bool& out_has_aux) noexcept
{
    out_value = 0.0f;
    out_raw = 0.0f;
    out_aux_f32 = 0.0f;
    out_aux = 0u;
    out_has_aux = false;
    float raw = 0.0f;
    if (!read_val(target.target_addr, raw))
        return false;

    switch (field.kind) {
    case StorageKind::cheat_power_f32: {
        uint8_t active = 0u;
        if (!read_val(target.aux_addr, active))
            return false;
        out_aux = active;
        out_has_aux = true;
        out_raw = std::isfinite(raw) ? raw : 0.0f;
        // The game copies the cheat block (C0C+0xB8[0] + flag bonuses) into
        // C0C+0x78 on the next frame and clears the active byte; the torque
        // path (FUN_140049ac0) reads C0C+0x78, not the block. Report the
        // effective multiplier: pending block delta while active == 1,
        // otherwise the live C0C+0x78 value the game copied it to.
        float delta = 0.0f;
        if (active != 0u) {
            delta = std::isfinite(raw) ? raw : 0.0f;
        } else {
            float base = 0.0f;
            if (read_val(target.component_addr + 0x78u, base) && std::isfinite(base))
                delta = base;
        }
        out_value = 1.0f + delta;
        return true;
    }
    case StorageKind::custom_speed_mult: {
        uint8_t flags = 0u;
        if (!read_val(target.aux_addr, flags) || !std::isfinite(raw))
            return false;
        out_aux = static_cast<uint8_t>(flags & kC11CustomSpeedEnableBit);
        out_has_aux = true;
        out_raw = raw;
        out_value = raw;
        return true;
    }
    case StorageKind::brake_steer_block_f32:
        if (!std::isfinite(raw))
            return false;
        out_raw = raw;
        if (field.offset == kBrakeDriveBiasFrontOffset) {
            float rear = 0.0f;
            if (!read_val(target.aux_addr, rear) || !std::isfinite(rear))
                return false;
            out_aux_f32 = rear;
            out_has_aux = true;
            float bias = 0.0f;
            if (raw > 0.0f && rear > 0.0f)
                bias = raw / (raw + rear);
            else if (raw > 0.0f)
                bias = 1.0f;
            out_value = std::clamp(bias, 0.0f, 1.0f);
        } else {
            out_value = raw;
        }
        return true;
    case StorageKind::component_f32:
    case StorageKind::handling_data_f32:
    case StorageKind::final_drive_f32:
        if (!std::isfinite(raw))
            return false;
        out_raw = raw;
        out_value = raw;
        return true;
    }
    return false;
}

bool write_resolved_field(const FieldDesc& field, const ResolvedTarget& target,
                          float value) noexcept
{
    switch (field.kind) {
    case StorageKind::component_f32:
    case StorageKind::handling_data_f32:
    case StorageKind::final_drive_f32:
        return write_val(target.target_addr, value);
    case StorageKind::brake_steer_block_f32: {
        if (field.offset == kBrakeDriveBiasFrontOffset) {
            float front = 0.0f;
            float rear = 1.0f;
            if (value < 0.1f) {
                front = 0.0f;
                rear = 1.0f;
            } else if (value > 0.9f) {
                front = 1.0f;
                rear = 0.0f;
            } else {
                front = 2.0f * value;
                rear = 2.0f - front;
            }
            return write_val(target.target_addr, front) && write_val(target.aux_addr, rear);
        }
        return write_val(target.target_addr, value);
    }
    case StorageKind::cheat_power_f32: {
        // Absolute multiplier: C0C+0xB8 stores the additive torque bonus delta
        // (0.0 = stock) and C0C+0xD9 is the active byte.
        const float delta = value - 1.0f;
        const uint8_t active = 1u;
        return write_val(target.target_addr, delta) && write_val(target.aux_addr, active);
    }
    case StorageKind::custom_speed_mult: {
        uint8_t flags = 0u;
        if (!read_val(target.aux_addr, flags))
            return false;
        if (!write_val(target.target_addr, value))
            return false;
        return write_val(target.aux_addr, static_cast<uint8_t>(flags | kC11CustomSpeedEnableBit));
    }
    }
    return false;
}

// ---------------------------------------------------------------------------
// Bindings: verify the 1.0.2.1 image prologues, then cache the function/global
// addresses (same checks as the VISE core used to perform at startup).
// ---------------------------------------------------------------------------

constexpr uint8_t kResolvePrologue[12] = {0x56, 0x48, 0x83, 0xEC, 0x20, 0xE8,
                                          0x76, 0x22, 0x70, 0xFF, 0x48, 0x85};
constexpr uint8_t kEntityCompPrologue[13] = {0x89, 0xC8, 0x25, 0x00, 0x00, 0x3E,
                                             0x00, 0x3D, 0x00, 0x00, 0x04, 0x00, 0x75};

bool bind_image() noexcept
{
    std::lock_guard<std::mutex> lock(g_state.bind_mu);
    if (g_state.resolved)
        return true;
    if (g_state.failed)
        return false;
    const auto* host = g_state.host;
    if (!host || !host->target_image) {
        g_state.failed = true;
        return false;
    }
    vise_target_image_info_v1 info{};
    info.size = sizeof(info);
    if (host->target_image(host->ctx, &info) != VISE_OK || info.base_address == 0u ||
        info.image_size < kGameImageSize1021) {
        g_state.failed = true;
        log_text(VISE_LOG_ERROR,
                 "driftify-core: game image 1.0.2.1 not matched; handling helpers disabled");
        return false;
    }
    const uintptr_t base = static_cast<uintptr_t>(info.base_address);
    const uint64_t size = info.image_size;
    auto in_image = [&](uintptr_t rva, std::size_t len) {
        return rva <= size && static_cast<uint64_t>(len) <= size - rva;
    };
    auto fail = [&](const char* why) {
        g_state.failed = true;
        log_line(VISE_LOG_ERROR, std::string("driftify-core: bind failed (") + why + ")");
        return false;
    };

    if (!in_image(kResolveVehicleRva, sizeof(kResolvePrologue)))
        return fail("resolver outside image");
    uint8_t sig[16]{};
    if (!read_bytes(base + kResolveVehicleRva, sig, sizeof(kResolvePrologue)) ||
        std::memcmp(sig, kResolvePrologue, sizeof(kResolvePrologue)) != 0) {
        return fail("CVehicle* resolver prologue mismatch");
    }
    if (!in_image(kEcsComponentsPerEntityRva, 4u) || !in_image(kEcsIndexTableRva, sizeof(uintptr_t)) ||
        !in_image(kEcsPoolsRva, sizeof(uintptr_t))) {
        return fail("ECS globals outside image");
    }

    // Handling map + brake/steer handling block (PSIN class 0xEDF48412).
    bool brake_ok = false;
    if (in_image(kHandlingMapRva, sizeof(kEntityCompPrologue)) &&
        in_image(kBrakeClassGetterRva, 8u) && in_image(kBrakeClassVtableRva, 16u)) {
        uint8_t map_sig[sizeof(kEntityCompPrologue)]{};
        uint8_t getter_sig[8]{};
        uint64_t vtable_slot[2]{};
        brake_ok =
            read_bytes(base + kHandlingMapRva, map_sig, sizeof(map_sig)) &&
            std::memcmp(map_sig, kEntityCompPrologue, sizeof(kEntityCompPrologue)) == 0 &&
            read_bytes(base + kBrakeClassGetterRva, getter_sig, sizeof(getter_sig)) &&
            getter_sig[0] == 0x48 && getter_sig[1] == 0x8B && getter_sig[2] == 0x05 &&
            getter_sig[7] == 0xC3 &&
            read_bytes(base + kBrakeClassVtableRva, vtable_slot, sizeof(vtable_slot)) &&
            vtable_slot[1] == base + kBrakeClassGetterRva;
        if (brake_ok) {
            int32_t disp = 0;
            std::memcpy(&disp, getter_sig + 3, sizeof(disp));
            const uint64_t target =
                static_cast<uint64_t>(static_cast<int64_t>(base + kBrakeClassGetterRva + 7) +
                                      static_cast<int64_t>(disp));
            brake_ok = target == base + kBrakeClassGlobalRva;
        }
    }

    // Gearbox component resolver (GearboxComp -> transmission +0x10).
    bool gearbox_ok = false;
    if (in_image(kGearboxCompRva, sizeof(kEntityCompPrologue))) {
        uint8_t gb_sig[sizeof(kEntityCompPrologue)]{};
        gearbox_ok =
            read_bytes(base + kGearboxCompRva, gb_sig, sizeof(gb_sig)) &&
            std::memcmp(gb_sig, kEntityCompPrologue, sizeof(kEntityCompPrologue)) == 0;
    }

    g_state.image_base = base;
    g_state.image_size = size;
    g_state.resolve_vehicle =
        reinterpret_cast<uintptr_t (*)(const uint64_t*)>(base + kResolveVehicleRva);
    g_state.ecs_components_per_entity_addr = base + kEcsComponentsPerEntityRva;
    g_state.ecs_index_table_addr = base + kEcsIndexTableRva;
    g_state.ecs_pools_addr = base + kEcsPoolsRva;
    if (brake_ok) {
        g_state.handling_map =
            reinterpret_cast<uintptr_t (*)(uint32_t)>(base + kHandlingMapRva);
        g_state.brake_class_global_addr = base + kBrakeClassGlobalRva;
        g_state.brake_vtable_addr = base + kBrakeClassVtableRva;
    }
    if (gearbox_ok) {
        g_state.gearbox_comp =
            reinterpret_cast<uintptr_t (*)(uint32_t)>(base + kGearboxCompRva);
    }
    g_state.resolved = true;
    char line[224]{};
    std::snprintf(line, sizeof(line),
                  "driftify-core %s ready: image=0x%llX brake_block=%s gearbox=%s",
                  kPluginVersion, static_cast<unsigned long long>(base),
                  brake_ok ? "ok" : "unavailable", gearbox_ok ? "ok" : "unavailable");
    log_text(VISE_LOG_INFO, line);
    return true;
}

// ---------------------------------------------------------------------------
// Minimal flat-JSON helpers (payloads are produced only by driftify.luau).
// ---------------------------------------------------------------------------

bool json_key_pos(const std::string& body, const char* key, std::size_t& out_pos)
{
    std::string pattern;
    pattern.reserve(std::strlen(key) + 2u);
    pattern.push_back('"');
    pattern += key;
    pattern.push_back('"');
    std::size_t pos = body.find(pattern);
    if (pos == std::string::npos)
        return false;
    pos += pattern.size();
    auto skip_ws = [&]() {
        while (pos < body.size() &&
               (body[pos] == ' ' || body[pos] == '\t' || body[pos] == '\n' || body[pos] == '\r')) {
            ++pos;
        }
    };
    skip_ws();
    if (pos >= body.size() || body[pos] != ':')
        return false;
    ++pos;
    skip_ws();
    out_pos = pos;
    return true;
}

bool json_number(const std::string& body, const char* key, double& out)
{
    std::size_t pos = 0;
    if (!json_key_pos(body, key, pos))
        return false;
    const char* start = body.c_str() + pos;
    char* end = nullptr;
    const double value = std::strtod(start, &end);
    if (end == start || !std::isfinite(value))
        return false;
    out = value;
    return true;
}

bool json_int64(const std::string& body, const char* key, int64_t& out)
{
    double value = 0.0;
    if (!json_number(body, key, value))
        return false;
    if (value < -9007199254740992.0 || value > 9007199254740992.0 ||
        std::trunc(value) != value) {
        return false;
    }
    out = static_cast<int64_t>(value);
    return true;
}

bool json_string(const std::string& body, const char* key, std::string& out)
{
    std::size_t pos = 0;
    if (!json_key_pos(body, key, pos) || pos >= body.size() || body[pos] != '"')
        return false;
    const std::size_t end = body.find('"', pos + 1u);
    if (end == std::string::npos)
        return false;
    out.assign(body, pos + 1u, end - pos - 1u);
    return true;
}

// Comma-separated lists used by the batched get_many / set_many RPCs
// (hashes as decimal u32, values as decimal floats).
bool parse_u32_list(const std::string& text, std::vector<uint32_t>& out, std::size_t max_items)
{
    out.clear();
    std::size_t pos = 0;
    while (pos <= text.size()) {
        const std::size_t comma = text.find(',', pos);
        const std::size_t end = comma == std::string::npos ? text.size() : comma;
        if (end > pos) {
            if (out.size() >= max_items)
                return false;
            const std::string item = text.substr(pos, end - pos);
            char* ep = nullptr;
            const unsigned long value = std::strtoul(item.c_str(), &ep, 10);
            if (ep == item.c_str() || *ep != '\0' || value > 0xFFFFFFFFul)
                return false;
            out.push_back(static_cast<uint32_t>(value));
        }
        if (comma == std::string::npos)
            break;
        pos = comma + 1u;
    }
    return !out.empty();
}

bool parse_f32_list(const std::string& text, std::vector<float>& out, std::size_t expected)
{
    out.clear();
    std::size_t pos = 0;
    while (pos <= text.size()) {
        const std::size_t comma = text.find(',', pos);
        const std::size_t end = comma == std::string::npos ? text.size() : comma;
        if (end > pos) {
            if (out.size() >= expected)
                return false;
            const std::string item = text.substr(pos, end - pos);
            char* ep = nullptr;
            const double value = std::strtod(item.c_str(), &ep);
            if (ep == item.c_str() || *ep != '\0' || !std::isfinite(value))
                return false;
            out.push_back(static_cast<float>(value));
        }
        if (comma == std::string::npos)
            break;
        pos = comma + 1u;
    }
    return out.size() == expected;
}

int hex_nibble(char c) noexcept
{
    if (c >= '0' && c <= '9')
        return c - '0';
    if (c >= 'a' && c <= 'f')
        return c - 'a' + 10;
    if (c >= 'A' && c <= 'F')
        return c - 'A' + 10;
    return -1;
}

bool parse_handle_hex(const std::string& hex, uint64_t& lo, uint64_t& hi) noexcept
{
    if (hex.size() != 32u)
        return false;
    uint8_t bytes[16]{};
    for (std::size_t i = 0u; i < 16u; ++i) {
        const int a = hex_nibble(hex[i * 2u]);
        const int b = hex_nibble(hex[i * 2u + 1u]);
        if (a < 0 || b < 0)
            return false;
        bytes[i] = static_cast<uint8_t>((a << 4) | b);
    }
    std::memcpy(&lo, bytes, sizeof(lo));
    std::memcpy(&hi, bytes + sizeof(lo), sizeof(hi));
    return true;
}

void send_response(const char* text, std::size_t len) noexcept
{
    if (!g_state.host || !g_state.host->emit_event)
        return;
    g_state.host->emit_event(g_state.host->ctx,
                             vise_str_view_t{kEventResponse, sizeof(kEventResponse) - 1u},
                             vise_str_view_t{text, len}, 0u);
}

void respond_id_ok(uint64_t id, bool ok) noexcept
{
    char out[96]{};
    const int n = std::snprintf(out, sizeof(out), "{\"id\":%llu,\"ok\":%d}",
                                static_cast<unsigned long long>(id), ok ? 1 : 0);
    if (n > 0)
        send_response(out, static_cast<std::size_t>(n));
}

// ---------------------------------------------------------------------------
// Kerosene (ViceHook plugin) "Drivetrain & Sound" detection.
// Kerosene stores its runtime state in <vise data>\plugins\Kerosene\drivetrain.ini
// as "enabled=0|1". Driftify locates that file relative to its own module path
// (<data>\packages\driftify\plugins\driftify-core.asi) or from the
// DRIFTIFY_KERO_INI override, and reads it synchronously for the "kero" RPC.
// ---------------------------------------------------------------------------

std::wstring module_directory() noexcept
{
    HMODULE mod = nullptr;
    if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                            reinterpret_cast<LPCWSTR>(&module_directory), &mod) ||
        mod == nullptr)
        return {};
    wchar_t path[MAX_PATH]{};
    const DWORD len = GetModuleFileNameW(mod, path, MAX_PATH);
    if (len == 0u || len >= MAX_PATH)
        return {};
    std::wstring dir(path, len);
    const std::size_t slash = dir.find_last_of(L"\\/");
    if (slash == std::wstring::npos)
        return {};
    return dir.substr(0u, slash);
}

std::wstring find_kerosene_ini() noexcept
{
    wchar_t override_buf[MAX_PATH * 2]{};
    const DWORD ov = GetEnvironmentVariableW(L"DRIFTIFY_KERO_INI", override_buf, MAX_PATH * 2);
    if (ov > 0u && ov < MAX_PATH * 2u)
        return std::wstring(override_buf, ov);
    std::wstring dir = module_directory();
    for (int i = 0; i < 8 && !dir.empty(); ++i) {
        std::wstring candidate = dir + L"\\plugins\\Kerosene\\drivetrain.ini";
        if (GetFileAttributesW(candidate.c_str()) != INVALID_FILE_ATTRIBUTES)
            return candidate;
        const std::size_t slash = dir.find_last_of(L"\\/");
        if (slash == std::wstring::npos)
            break;
        dir.resize(slash);
    }
    return {};
}

// Sets present=1 when Kerosene's drivetrain.ini exists and parses enabled=0|1.
bool kerosene_drivetrain_state(int& present, int& enabled) noexcept
{
    present = 0;
    enabled = 0;
    const std::wstring path = find_kerosene_ini();
    if (path.empty())
        return false;
    HANDLE f = CreateFileW(path.c_str(), GENERIC_READ,
                           FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                           nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (f == INVALID_HANDLE_VALUE)
        return false;
    char buf[4096]{};
    DWORD got = 0u;
    const BOOL ok = ReadFile(f, buf, sizeof(buf) - 1u, &got, nullptr);
    CloseHandle(f);
    if (!ok)
        return false;
    present = 1;
    const std::string text(buf, got);
    std::size_t pos = 0u;
    while (pos < text.size()) {
        std::size_t eol = text.find('\n', pos);
        if (eol == std::string::npos)
            eol = text.size();
        const std::size_t eq = text.find('=', pos);
        if (eq != std::string::npos && eq < eol) {
            std::size_t ks = pos;
            std::size_t ke = eq;
            while (ks < ke && (text[ks] == ' ' || text[ks] == '\t'))
                ++ks;
            while (ke > ks && (text[ke - 1u] == ' ' || text[ke - 1u] == '\t'))
                --ke;
            if (ke - ks == 7u && text.compare(ks, 7u, "enabled") == 0) {
                std::size_t vs = eq + 1u;
                while (vs < eol && (text[vs] == ' ' || text[vs] == '\t'))
                    ++vs;
                const char c = vs < eol ? text[vs] : '0';
                enabled = (c == '1' || c == 't' || c == 'T' || c == 'y' || c == 'Y') ? 1 : 0;
                break;
            }
        }
        pos = eol + 1u;
    }
    return true;
}

// ---------------------------------------------------------------------------
// RPC operations.
// ---------------------------------------------------------------------------

void handle_rpc(std::string_view payload_view) noexcept
{
    try {
        const std::string body(payload_view);
        uint64_t id = 0u;
        double id_num = 0.0;
        if (json_number(body, "id", id_num) && id_num >= 0.0 && id_num <= 9007199254740992.0) {
            id = static_cast<uint64_t>(std::trunc(id_num));
        }
        std::string op;
        if (!json_string(body, "op", op)) {
            respond_id_ok(id, false);
            return;
        }
        char out[1024]{};

        if (op == "ping") {
            const int n = std::snprintf(out, sizeof(out),
                                        "{\"id\":%llu,\"ok\":1,\"v\":\"%s\"}",
                                        static_cast<unsigned long long>(id), kPluginVersion);
            if (n > 0)
                send_response(out, static_cast<std::size_t>(n));
            return;
        }

        if (op == "kero") {
            int present = 0, enabled = 0;
            (void)kerosene_drivetrain_state(present, enabled);
            const int n = std::snprintf(out, sizeof(out),
                                        "{\"id\":%llu,\"ok\":1,\"p\":%d,\"e\":%d}",
                                        static_cast<unsigned long long>(id), present, enabled);
            if (n > 0)
                send_response(out, static_cast<std::size_t>(n));
            return;
        }

        if (!bind_image()) {
            respond_id_ok(id, false);
            return;
        }

        std::string hex;
        uint64_t lo = 0u;
        uint64_t hi = 0u;
        if (!json_string(body, "h", hex) || !parse_handle_hex(hex, lo, hi) ||
            (lo == 0u && hi == 0u)) {
            respond_id_ok(id, false);
            return;
        }
        const uintptr_t veh_ptr = resolve_vehicle_ptr(lo, hi);
        if (veh_ptr == 0u) {
            respond_id_ok(id, false);
            return;
        }

        if (op == "fd_set") {
            double v = 0.0;
            if (!json_number(body, "v", v) || !std::isfinite(v) || v < 0.0 || v > 100.0) {
                respond_id_ok(id, false);
                return;
            }
            if (v > 0.0)
                g_state.fd_watch[veh_ptr] = static_cast<float>(v);
            else
                g_state.fd_watch.erase(veh_ptr);
            respond_id_ok(id, true);
            return;
        }

        if (op == "get") {
            double f = 0.0;
            if (!json_number(body, "f", f) || f < 0.0 || f > 4294967295.0) {
                respond_id_ok(id, false);
                return;
            }
            const FieldDesc* const field = find_field(static_cast<uint32_t>(f));
            if (!field) {
                respond_id_ok(id, false);
                return;
            }
            ResolvedTarget target{};
            if (!resolve_field_target(veh_ptr, *field, target, false)) {
                respond_id_ok(id, false);
                return;
            }
            float value = 0.0f, raw = 0.0f, aux_f32 = 0.0f;
            uint8_t aux = 0u;
            bool has_aux = false;
            if (!read_resolved_field(*field, target, value, raw, aux_f32, aux, has_aux)) {
                respond_id_ok(id, false);
                return;
            }
            const int n = std::snprintf(
                out, sizeof(out),
                "{\"id\":%llu,\"ok\":1,\"v\":%.7g,\"r\":%.7g,\"a\":%.7g,\"b\":%u}",
                static_cast<unsigned long long>(id), static_cast<double>(value),
                static_cast<double>(raw), static_cast<double>(aux_f32),
                static_cast<unsigned>(aux));
            if (n > 0)
                send_response(out, static_cast<std::size_t>(n));
            return;
        }

        if (op == "set") {
            double f = 0.0, v = 0.0;
            if (!json_number(body, "f", f) || f < 0.0 || f > 4294967295.0 ||
                !json_number(body, "v", v)) {
                respond_id_ok(id, false);
                return;
            }
            const float value = static_cast<float>(v);
            const FieldDesc* const field = find_field(static_cast<uint32_t>(f));
            if (!field || field->hash_ci == kFieldGravity || !std::isfinite(value) ||
                value < field->min_value || value > field->max_value) {
                respond_id_ok(id, false);
                return;
            }
            ResolvedTarget target{};
            if (!resolve_field_target(veh_ptr, *field, target, true)) {
                respond_id_ok(id, false);
                return;
            }
            const bool ok = write_resolved_field(*field, target, value);
            respond_id_ok(id, ok);
            return;
        }

        if (op == "raw") {
            double o = 0.0;
            if (!json_number(body, "o", o) || o < 0.0 || o > (double)kHandlingRawReadMaxOffset ||
                (static_cast<uint32_t>(o) & 3u) != 0u) {
                respond_id_ok(id, false);
                return;
            }
            const uintptr_t comp = ecs_entity_component(veh_ptr, kCompC10);
            uintptr_t handling_ptr = 0u;
            if (comp < kMinValidPtr || !read_val(comp + kC10HandlingDataOffset, handling_ptr) ||
                handling_ptr < kMinValidPtr) {
                respond_id_ok(id, false);
                return;
            }
            float value = 0.0f;
            if (!read_val(handling_ptr + static_cast<uintptr_t>(o), value) ||
                !std::isfinite(value)) {
                respond_id_ok(id, false);
                return;
            }
            const int n = std::snprintf(out, sizeof(out), "{\"id\":%llu,\"ok\":1,\"v\":%.7g}",
                                        static_cast<unsigned long long>(id),
                                        static_cast<double>(value));
            if (n > 0)
                send_response(out, static_cast<std::size_t>(n));
            return;
        }

        if (op == "braw") {
            double o = 0.0;
            if (!json_number(body, "o", o) || o < 0.0 || o > (double)kBrakeRawReadMaxOffset ||
                (static_cast<uint32_t>(o) & 3u) != 0u) {
                respond_id_ok(id, false);
                return;
            }
            const uintptr_t block = find_brake_steer_block(veh_ptr);
            float value = 0.0f;
            if (block < kMinValidPtr ||
                !read_val(block + static_cast<uintptr_t>(o), value) ||
                !std::isfinite(value)) {
                respond_id_ok(id, false);
                return;
            }
            const int n = std::snprintf(out, sizeof(out), "{\"id\":%llu,\"ok\":1,\"v\":%.7g}",
                                        static_cast<unsigned long long>(id),
                                        static_cast<double>(value));
            if (n > 0)
                send_response(out, static_cast<std::size_t>(n));
            return;
        }

        if (op == "get_many") {
            std::string fs;
            if (!json_string(body, "fs", fs)) {
                respond_id_ok(id, false);
                return;
            }
            std::vector<uint32_t> hashes;
            if (!parse_u32_list(fs, hashes, 32u)) {
                respond_id_ok(id, false);
                return;
            }
            int used = std::snprintf(out, sizeof(out), "{\"id\":%llu,\"ok\":1,\"vs\":[",
                                     static_cast<unsigned long long>(id));
            if (used <= 0) {
                respond_id_ok(id, false);
                return;
            }
            for (std::size_t i = 0; i < hashes.size(); ++i) {
                double value = -1.0e30;
                const FieldDesc* const field = find_field(hashes[i]);
                ResolvedTarget target{};
                if (field && resolve_field_target(veh_ptr, *field, target, false)) {
                    float v = 0.0f, raw = 0.0f, aux_f32 = 0.0f;
                    uint8_t aux = 0u;
                    bool has_aux = false;
                    if (read_resolved_field(*field, target, v, raw, aux_f32, aux, has_aux) &&
                        std::isfinite(v)) {
                        value = static_cast<double>(v);
                    }
                }
                const int n = std::snprintf(out + used, sizeof(out) - static_cast<std::size_t>(used),
                                            "%s%.7g", i ? "," : "", value);
                if (n <= 0 || static_cast<std::size_t>(used + n) >= sizeof(out)) {
                    respond_id_ok(id, false);
                    return;
                }
                used += n;
            }
            const int tail = std::snprintf(out + used, sizeof(out) - static_cast<std::size_t>(used), "]}");
            if (tail <= 0 || static_cast<std::size_t>(used + tail) >= sizeof(out)) {
                respond_id_ok(id, false);
                return;
            }
            send_response(out, static_cast<std::size_t>(used + tail));
            return;
        }

        if (op == "set_many") {
            std::string fs;
            std::string vs_text;
            if (!json_string(body, "fs", fs) || !json_string(body, "vs", vs_text)) {
                respond_id_ok(id, false);
                return;
            }
            std::vector<uint32_t> hashes;
            std::vector<float> values;
            if (!parse_u32_list(fs, hashes, 32u) || !parse_f32_list(vs_text, values, hashes.size())) {
                respond_id_ok(id, false);
                return;
            }
            int used = std::snprintf(out, sizeof(out), "{\"id\":%llu,\"ok\":1,\"vs\":[",
                                     static_cast<unsigned long long>(id));
            if (used <= 0) {
                respond_id_ok(id, false);
                return;
            }
            for (std::size_t i = 0; i < hashes.size(); ++i) {
                double res_val = -1.0e30;
                const FieldDesc* const field = find_field(hashes[i]);
                if (field && field->hash_ci != kFieldGravity) {
                    const float want = values[i];
                    if (std::isfinite(want) && want >= field->min_value && want <= field->max_value) {
                        ResolvedTarget target{};
                        if (resolve_field_target(veh_ptr, *field, target, true) &&
                            write_resolved_field(*field, target, want)) {
                            float v = 0.0f, raw = 0.0f, aux_f32 = 0.0f;
                            uint8_t aux = 0u;
                            bool has_aux = false;
                            if (read_resolved_field(*field, target, v, raw, aux_f32, aux, has_aux) &&
                                std::isfinite(v)) {
                                res_val = static_cast<double>(v);
                            }
                        }
                    }
                }
                const int n = std::snprintf(out + used, sizeof(out) - static_cast<std::size_t>(used),
                                            "%s%.7g", i ? "," : "", res_val);
                if (n <= 0 || static_cast<std::size_t>(used + n) >= sizeof(out)) {
                    respond_id_ok(id, false);
                    return;
                }
                used += n;
            }
            const int tail = std::snprintf(out + used, sizeof(out) - static_cast<std::size_t>(used), "]}");
            if (tail <= 0 || static_cast<std::size_t>(used + tail) >= sizeof(out)) {
                respond_id_ok(id, false);
                return;
            }
            send_response(out, static_cast<std::size_t>(used + tail));
            return;
        }

        if (op == "gear") {
            const uintptr_t tx = resolve_transmission(veh_ptr);
            if (tx == 0u) {
                respond_id_ok(id, false);
                return;
            }
            enforce_final_drive_watch(veh_ptr, tx);
            int32_t gear = -1;
            int32_t count = 0;
            if (!read_val(tx + kTransmissionCurrentGearOffset, gear) ||
                gear < -1 || gear > 64) {
                gear = -1;
            }
            if (!read_val(tx + kTransmissionGearCountOffset, count) || count <= 0 || count > 32)
                count = 0;
            const int n = std::snprintf(out, sizeof(out),
                                        "{\"id\":%llu,\"ok\":1,\"g\":%d,\"c\":%d}",
                                        static_cast<unsigned long long>(id),
                                        static_cast<int>(gear), static_cast<int>(count));
            if (n > 0)
                send_response(out, static_cast<std::size_t>(n));
            return;
        }

        if (op == "rev") {
            // Reverse Only kick: the gear-range native only clamps max/min and
            // the gear indices; the transmission still blends its effective
            // ratio over time and picks forward/reverse from the forward gear
            // index. While engaged, pin forward index 0 (reverse) and blend 0
            // (reverse ratio) every tick; on release restore the saved forward
            // index and reset the blend so forward driving resumes at once.
            const uintptr_t tx = resolve_transmission(veh_ptr);
            if (tx == 0u) {
                respond_id_ok(id, false);
                return;
            }
            int64_t mode = 0;
            if (!json_int64(body, "m", mode) || mode < 0 || mode > 2) {
                respond_id_ok(id, false);
                return;
            }
            int32_t cur_gear = 0;
            int32_t old_e8 = 0;
            int32_t old_c8 = 0;
            if (!read_val(tx + kTransmissionCurrentGearOffset, cur_gear) ||
                !read_val(tx + kTransmissionForwardIndexOffset, old_e8) ||
                !read_val(tx + kTransmissionBlendOffset, old_c8)) {
                respond_id_ok(id, false);
                return;
            }
            bool wrote = true;
            if (mode == 1) {
                int32_t rev_idx = 0;
                if (!read_val(tx + kTransmissionReverseIndexOffset, rev_idx) ||
                    rev_idx < 0 || rev_idx > 64)
                    rev_idx = 0;
                const float blend = 0.0f;
                wrote = write_val(tx + kTransmissionForwardIndexOffset, rev_idx) &&
                        write_val(tx + kTransmissionBlendOffset, blend);
            } else if (mode == 2) {
                int64_t restore = 0;
                if (!json_int64(body, "e", restore)) {
                    respond_id_ok(id, false);
                    return;
                }
                int32_t idx = static_cast<int32_t>(restore);
                if (idx < 0 || idx > 64)
                    idx = 0;
                const float blend = 0.0f;
                wrote = write_val(tx + kTransmissionForwardIndexOffset, idx) &&
                        write_val(tx + kTransmissionBlendOffset, blend);
            }
            int32_t now_e8 = 0, now_c8 = 0;
            if (!read_val(tx + kTransmissionForwardIndexOffset, now_e8) ||
                !read_val(tx + kTransmissionBlendOffset, now_c8)) {
                respond_id_ok(id, false);
                return;
            }
            const int n = std::snprintf(out, sizeof(out),
                                        "{\"id\":%llu,\"ok\":%d,\"g\":%d,\"e8\":%d,\"oe\":%d,\"c8\":%d}",
                                        static_cast<unsigned long long>(id), wrote ? 1 : 0,
                                        static_cast<int>(cur_gear), static_cast<int>(now_e8),
                                        static_cast<int>(old_e8), static_cast<int>(now_c8));
            if (n > 0)
                send_response(out, static_cast<std::size_t>(n));
            return;
        }

        if (op == "ratio") {
            int64_t gear = -1;
            if (!json_int64(body, "g", gear) || gear < 0 || gear > 31) {
                respond_id_ok(id, false);
                return;
            }
            const uintptr_t tx = resolve_transmission(veh_ptr);
            int32_t count = 0;
            uintptr_t table = 0u;
            float ratio = 0.0f;
            if (tx == 0u || !read_val(tx + kTransmissionGearCountOffset, count) || count <= 0 ||
                gear >= count ||
                !read_val(tx + kTransmissionGearRatioTableOffset, table) || table < kMinValidPtr ||
                !read_val(table + static_cast<std::size_t>(gear) * sizeof(float), ratio) ||
                !std::isfinite(ratio)) {
                respond_id_ok(id, false);
                return;
            }
            const int n = std::snprintf(out, sizeof(out), "{\"id\":%llu,\"ok\":1,\"v\":%.7g}",
                                        static_cast<unsigned long long>(id),
                                        static_cast<double>(ratio));
            if (n > 0)
                send_response(out, static_cast<std::size_t>(n));
            return;
        }

        respond_id_ok(id, false);
    } catch (...) {
        // Never let an allocation failure escape into VISE's event dispatcher.
    }
}

void VISE_CALL on_rpc_event(void* /*user*/, vise_str_view_t name, vise_str_view_t payload) noexcept
{
    if (name.data == nullptr || name.len != sizeof(kEventRequest) - 1u ||
        std::memcmp(name.data, kEventRequest, sizeof(kEventRequest) - 1u) != 0) {
        return;
    }
    handle_rpc(std::string_view(payload.data ? payload.data : "", payload.len));
}

// "driftify:ui": serialized menu view-model from driftify.luau. Fire-and-forget:
// the overlay thread renders it with Direct2D; no response event is emitted.
void VISE_CALL on_ui_event(void* /*user*/, vise_str_view_t name, vise_str_view_t payload) noexcept
{
    if (name.data == nullptr || name.len != sizeof(kEventUi) - 1u ||
        std::memcmp(name.data, kEventUi, sizeof(kEventUi) - 1u) != 0) {
        return;
    }
    driftify::overlay::Overlay::Instance().SetModelJson(payload.data ? payload.data : "", payload.len);
}

// "driftify:hud": serialized driving-HUD view-model (drift meter + speedometer).
void VISE_CALL on_hud_event(void* /*user*/, vise_str_view_t name, vise_str_view_t payload) noexcept
{
    if (name.data == nullptr || name.len != sizeof(kEventHud) - 1u ||
        std::memcmp(name.data, kEventHud, sizeof(kEventHud) - 1u) != 0) {
        return;
    }
    driftify::overlay::HudOverlay::Instance().SetHudJson(payload.data ? payload.data : "", payload.len);
}

void overlay_log_callback(const char* text) noexcept
{
    if (text)
        log_line(VISE_LOG_INFO, text);
}

} // namespace

VISE_PLUGIN_ENTRY(const vise_host_api_v1* host, vise_plugin_info_v1* info)
{
    if (!host || !info)
        return VISE_ERR_INVALID_ARG;
    if (host->abi_major != VISE_ABI_MAJOR || host->abi_minor < 3u ||
        host->size < offsetof(vise_host_api_v1, emit_event) + sizeof(host->emit_event) ||
        !host->log || !host->target_image || !host->subscribe_event || !host->emit_event) {
        return VISE_ERR_ABI_MISMATCH;
    }
    if (g_state.host)
        return VISE_ERR_ALREADY_REGISTERED;

    g_state.host = host;
    g_state.faulted.store(false, std::memory_order_release);
    driftify::overlay::g_log_cb = &overlay_log_callback;

    info->size = sizeof(*info);
    info->abi_major = VISE_ABI_MAJOR;
    info->abi_minor = VISE_ABI_MINOR;
    info->name = view_of("Driftify Core");
    info->version = view_of(kPluginVersion);
    info->author = view_of("Driftify");

    const vise_str_view_t event_name{kEventRequest, sizeof(kEventRequest) - 1u};
    if (host->subscribe_event(host->ctx, event_name, &on_rpc_event, nullptr,
                              &g_state.rpc_sub) != VISE_OK) {
        host->log(host->ctx, VISE_LOG_WARN,
                  view_of("driftify-core: could not subscribe to rpc events"));
        g_state.host = nullptr;
        return VISE_ERR_UNAVAILABLE;
    }
    const vise_str_view_t ui_event_name{kEventUi, sizeof(kEventUi) - 1u};
    if (host->subscribe_event(host->ctx, ui_event_name, &on_ui_event, nullptr,
                              &g_state.ui_sub) != VISE_OK) {
        host->log(host->ctx, VISE_LOG_WARN,
                  view_of("driftify-core: could not subscribe to ui events (Direct2D menu disabled)"));
        g_state.ui_sub = {};
    } else {
        driftify::overlay::Overlay::Instance().Start();
        host->log(host->ctx, VISE_LOG_INFO,
                  view_of("driftify-core: Direct2D side-menu overlay started"));
    }
    const vise_str_view_t hud_event_name{kEventHud, sizeof(kEventHud) - 1u};
    if (host->subscribe_event(host->ctx, hud_event_name, &on_hud_event, nullptr,
                              &g_state.hud_sub) != VISE_OK) {
        host->log(host->ctx, VISE_LOG_WARN,
                  view_of("driftify-core: could not subscribe to hud events (Direct2D HUD disabled)"));
        g_state.hud_sub = {};
    } else {
        driftify::overlay::HudOverlay::Instance().Start();
        host->log(host->ctx, VISE_LOG_INFO,
                  view_of("driftify-core: Direct2D driving HUD started"));
    }

    if (!bind_image()) {
        // Stay loaded: binding is retried lazily on the first RPC (the game
        // image can still be settling when plugins initialize).
        std::lock_guard<std::mutex> lock(g_state.bind_mu);
        g_state.failed = false;
    }
    return VISE_OK;
}

VISE_PLUGIN_SHUTDOWN(const vise_host_api_v1* host)
{
    if (!g_state.host || host != g_state.host)
        return;
    if (host->unsubscribe_event && g_state.rpc_sub.id != 0u)
        (void)host->unsubscribe_event(host->ctx, g_state.rpc_sub);
    if (host->unsubscribe_event && g_state.ui_sub.id != 0u)
        (void)host->unsubscribe_event(host->ctx, g_state.ui_sub);
    if (host->unsubscribe_event && g_state.hud_sub.id != 0u)
        (void)host->unsubscribe_event(host->ctx, g_state.hud_sub);
    g_state.rpc_sub = {};
    g_state.ui_sub = {};
    g_state.hud_sub = {};
    driftify::overlay::Overlay::Instance().Stop();
    driftify::overlay::HudOverlay::Instance().Stop();
    host->log(host->ctx, VISE_LOG_INFO, view_of("driftify-core shutdown"));
    g_state.host = nullptr;
}
