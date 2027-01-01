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
#include <winhttp.h>

#include <vise.h>

#include "driftify_overlay.hpp"

#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <condition_variable>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <limits>
#include <mutex>
#include <random>
#include <string>
#include <string_view>
#include <thread>
#include <unordered_map>

#pragma comment(lib, "winhttp.lib")

namespace {

constexpr const char* kPluginVersion = "0.3.10";
constexpr wchar_t kUpdateUrlDefault[] =
    L"https://api.github.com/repos/Sloppenheimerr/Driftify/releases/latest";
constexpr wchar_t kUpdateUrlFallback[] =
    L"https://github.com/Sloppenheimerr/Driftify/releases/latest";
constexpr wchar_t kLbUrlDefault[] = L"https://driftify-leaderboard.driftify.workers.dev";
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
constexpr uint8_t kCompC32 = 0x32u;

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
constexpr std::size_t kBrakeSteeringLockOffset = 0x08u;
constexpr uint32_t kHandlingMapBlocksOffset = 0x28u;
constexpr uint32_t kHandlingMapGroupsOffset = 0x30u;
constexpr uint32_t kHandlingMapControlOffset = 0x38u;
constexpr uint32_t kHandlingMapGroupSize = 0x90u;
constexpr uint32_t kHandlingMapMaxGroups = 1u << 20;
constexpr std::size_t kBrakeDataSize = 0x210u;
constexpr std::size_t kBrakeDriveBiasScalarOffset = 0x60u;
constexpr std::size_t kBrakeDriveBiasFrontOffset = 0x64u;
constexpr std::size_t kBrakeDriveBiasRearOffset = 0x68u;
constexpr std::size_t kBrakeForceOffset = 0xB4u;
constexpr std::size_t kBrakeBiasOffset = 0xB8u;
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

// Suspension handling blocks from the same car handling map. Per-axle
// SuspensionInfo (PSIN class 0xBDAF2DC0, 240 bytes) lives inside the runtime
// SuspensionHandlingData container (class 0xC746F5ED, 0x48 bytes) which holds
// an array of SuspensionInfo pointers (one per axle) at +0x08. The car map can
// expose either the container or a single SuspensionInfo under its own key.
// Class descriptor pointer global 0x06C3C4F8 (+0x68 key); getter 0x03E32410
// (`mov rax, [global]; ret`) is only used as a signature check.
constexpr uintptr_t kSuspClassGetterRva = 0x03E32410u;
constexpr uintptr_t kSuspClassGlobalRva = 0x06C3C4F8u;
constexpr uint32_t kSuspContainerKey = 0xC746F5EDu;
constexpr std::size_t kSuspContainerArrayOffset = 0x08u;
constexpr std::size_t kSuspAxlesOffset = 0xD8u;
constexpr uint32_t kSuspMaxBlocks = 4u;
constexpr std::size_t kSuspCompDampOffset = 0x08u;
constexpr std::size_t kSuspReboundDampOffset = 0x0Cu;
constexpr std::size_t kSuspRaiseOffset = 0x9Cu;
constexpr std::size_t kSuspAntiRollForceOffset = 0xACu;

// Body handling block (PSIN class 0xB4E0F8B0, 208 bytes) and aero/downforce
// block (PSIN class 0x42673D59, 56 bytes), both stored in the car's C17
// sub-handling map under their own class keys. Offsets verified against the
// 1.0.2.1 PSIN schemas and live per-car maps.
constexpr uint32_t kBodyBlockKey = 0xB4E0F8B0u;
constexpr std::size_t kBodyMassOffset = 0x08u;
constexpr std::size_t kBodyDragOffset = 0x0Cu;
constexpr std::size_t kBodyCoMXOffset = 0x20u;
constexpr std::size_t kBodyCoMYOffset = 0x24u;
constexpr std::size_t kBodyCoMZOffset = 0x28u;
constexpr std::size_t kBodyInertiaXOffset = 0x30u;
constexpr std::size_t kBodyInertiaYOffset = 0x34u;
constexpr std::size_t kBodyInertiaZOffset = 0x38u;
constexpr std::size_t kBodyInertiaWOffset = 0x3Cu;
constexpr uint32_t kDownforceBlockKey = 0x42673D59u;
constexpr std::size_t kDownforceModifierOffset = 0x30u;

// Drivetrain layout (wheel drive) layout, GTA VI 1.0.2.1.
constexpr std::size_t kC32WheelCountOffset = 0x94u;
constexpr std::size_t kC32WheelsPtrOffset = 0x98u;
constexpr std::size_t kWheelDriveDataOffset = 0x1188u;
constexpr std::size_t kWheelFlagsOffset = 0x1198u;
constexpr uint8_t kWheelDrivenBit = 0x10u;
constexpr std::size_t kDriveDataWeightOffset = 0x04u;
constexpr uint32_t kMaxDriveWheels = 10u;

constexpr std::size_t kGearboxTransmissionOffset = 0x10u;
constexpr std::size_t kTransmissionCarOffset = 0x00u;
constexpr std::size_t kTransmissionFinalDriveOffset = 0x78u;
// C10+0x8C (top-speed / max-speed factor) relative to transmission (C10+0x10).
constexpr std::size_t kTransmissionMaxSpeedScaleOffset = 0x7Cu;
constexpr std::size_t kTransmissionGearRatioTableOffset = 0x28u;
constexpr std::size_t kTransmissionCurrentGearOffset = 0xC4u;
constexpr std::size_t kTransmissionGearCountOffset = 0xD4u;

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
    suspension_block_f32,
    body_block_f32,
    downforce_block_f32,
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
constexpr std::array<FieldDesc, 43> kFields = {{
    {"fInitialDriveMaxFlatVel", 0xF4AD9F47u, 0x97148F7Fu, StorageKind::handling_data_f32, kCompC10, (uint32_t)kHandlingMaxFlatVelOffset, 0.1f, 300.0f},
    // Drive block 0xEDF48412 +0x08 (PSIN fSteeringLock); max 2.0 rad.
    {"fSteeringLock", 0x662DE5FDu, 0xD9CD734Bu, StorageKind::brake_steer_block_f32, kCompC10, (uint32_t)kBrakeSteeringLockOffset, 0.0f, 2.0f},
    {"fDriveBiasFront", 0x59B39F0Eu, 0xE2971AA2u, StorageKind::brake_steer_block_f32, kCompC10, (uint32_t)kBrakeDriveBiasFrontOffset, 0.0f, 1.0f},
    {"fBrakeForce", 0x23AC9FD3u, 0xE490391Bu, StorageKind::brake_steer_block_f32, kCompC10, (uint32_t)kBrakeForceOffset, 0.0f, 100.0f},
    {"fBrakeBias", 0xD676E1C4u, 0x14552442u, StorageKind::brake_steer_block_f32, kCompC10, (uint32_t)kBrakeBiasOffset, 0.0f, 1.0f},
    // Suspension block 0xBDAF2DC0 (class descriptor via global 0x06C3C4F8).
    {"fSuspensionCompDamp", 0xECA7DF6Au, 0xEFB55BA5u, StorageKind::suspension_block_f32, kCompC10, (uint32_t)kSuspCompDampOffset, 0.0f, 20.0f},
    {"fSuspensionReboundDamp", 0xDD327A36u, 0xF92AD261u, StorageKind::suspension_block_f32, kCompC10, (uint32_t)kSuspReboundDampOffset, 0.0f, 40.0f},
    {"fSuspensionRaise", 0x12BE7501u, 0x72D22009u, StorageKind::suspension_block_f32, kCompC10, (uint32_t)kSuspRaiseOffset, -0.25f, 0.10f},
    {"fAntiRollBarForce", 0xB11E8672u, 0x71B90263u, StorageKind::suspension_block_f32, kCompC10, (uint32_t)kSuspAntiRollForceOffset, 0.0f, 10.0f},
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
    // Body block 0xB4E0F8B0: mass, drag, centre of mass and inertia.
    {"fMass", 0xEE879185u, 0x23762435u, StorageKind::body_block_f32, kCompC10, (uint32_t)kBodyMassOffset, 0.1f, 200000.0f},
    {"fInitialDragCoeff", 0x47FB7EF9u, 0x864AAADDu, StorageKind::body_block_f32, kCompC10, (uint32_t)kBodyDragOffset, 0.0f, 100.0f},
    {"fCentreOfMassX", 0xEEBED713u, 0x3B8FD8DCu, StorageKind::body_block_f32, kCompC10, (uint32_t)kBodyCoMXOffset, -20.0f, 20.0f},
    {"fCentreOfMassY", 0xC6708677u, 0x50F00368u, StorageKind::body_block_f32, kCompC10, (uint32_t)kBodyCoMYOffset, -20.0f, 20.0f},
    {"fCentreOfMassZ", 0x341EE1D2u, 0x6336A7F5u, StorageKind::body_block_f32, kCompC10, (uint32_t)kBodyCoMZOffset, -20.0f, 20.0f},
    {"fInertiaMultiplierX", 0x091BC5CFu, 0x683A5ADCu, StorageKind::body_block_f32, kCompC10, (uint32_t)kBodyInertiaXOffset, 0.1f, 10.0f},
    {"fInertiaMultiplierY", 0xFAD6A945u, 0xFE04866Eu, StorageKind::body_block_f32, kCompC10, (uint32_t)kBodyInertiaYOffset, 0.1f, 10.0f},
    {"fInertiaMultiplierZ", 0xE79882C9u, 0x2D9C659Du, StorageKind::body_block_f32, kCompC10, (uint32_t)kBodyInertiaZOffset, 0.1f, 10.0f},
    // Aero/downforce block 0x42673D59 +0x30 (schema DownforceModifier).
    {"fDownforceModifier", 0xC9A6DCF2u, 0x749BB3C2u, StorageKind::downforce_block_f32, kCompC10, (uint32_t)kDownforceModifierOffset, -100.0f, 100.0f},
}};

struct ResolvedTarget {
    uintptr_t component_addr = 0;
    uintptr_t target_addr = 0;
    uintptr_t aux_addr = 0;
    uintptr_t more_addr[4] = {};
    uint8_t more_count = 0;
};

// Drivetrain layout override mode (plugin RPC "drive_layout" / Lua CFG.drive_layout_mode).
constexpr uint8_t kDriveModeStock = 0u;
constexpr uint8_t kDriveModeAll = 1u;   // AWD: front and rear wheels driven
constexpr uint8_t kDriveModeRear = 2u;  // RWD: rear wheels driven
constexpr uint8_t kDriveModeFront = 3u; // FWD: front wheels driven

struct DriveWheelSlot {
    uintptr_t wheel = 0u;
    uintptr_t drive = 0u;
    float orig_weight = 0.0f;
    float written_weight = 0.0f;
    uint8_t orig_driven = 0u;
    uint8_t written_driven = 0u;
};

struct DriveOverrideState {
    bool active = false;
    uintptr_t veh_ptr = 0u;
    uint8_t mode = kDriveModeStock;
    uint8_t own = kDriveModeStock;
    uint32_t count = 0u;
    float total_weight = 0.0f;
    DriveWheelSlot slots[kMaxDriveWheels];
};

struct DriveOpResult {
    bool ok = false;
    bool applied = false;
    uint8_t mode = kDriveModeStock;
    uint8_t own = kDriveModeStock;
    uint32_t count = 0u;
    uint32_t driven = 0u;
};

struct LbRow {
    int rank = 0;
    std::string name;
    double score = 0.0;
    bool me = false;
};

struct LbSnapshot {
    bool good = false;
    bool banned = false;
    std::string board;
    int season = 0;
    std::string message;
    int you_rank = 0;
    double you_score = 0.0;
    std::string you_name;
    std::vector<LbRow> rows;
    std::string error;
    uint64_t seq = 0u;
};

struct LbPost {
    std::string path;
    std::string body;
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
    uintptr_t susp_class_global_addr = 0;

    std::mutex mu;
    std::unordered_map<uintptr_t, uintptr_t> clones;
    std::unordered_map<uintptr_t, std::pair<uint32_t, uintptr_t>> brake_blocks; // veh_ptr -> (ecs id, brake/steer block)
    std::unordered_map<uintptr_t, float> fd_watch; // per-vehicle desired physical final drive
    uint32_t clones_made = 0;

    // Drivetrain layout override (per-wheel drive weights + CWheel+0x1198 bit 0x10).
    std::mutex drive_mu;
    DriveOverrideState drive;

    bool logged_no_bind = false;

    // Async GitHub update check (started once per session by the "update_check" RPC).
    std::mutex update_mu;
    std::thread update_thread;
    std::atomic<bool> update_stop{false};
    bool update_started = false;
    std::string update_state = "idle"; // idle | checking | done | error
    std::string update_current;
    std::string update_latest;
    std::string update_tag;
    std::string update_url;
    std::string update_error;
    bool update_newer = false;

    // Async leaderboard HTTP worker (WinHTTP on its own thread; script polls).
    std::mutex lb_mu;
    std::condition_variable lb_cv;
    std::thread lb_thread;
    bool lb_started = false;
    bool lb_stop = false;
    bool lb_pending_get = false;
    std::string lb_get_board;
    std::string lb_get_pid;
    uint64_t lb_get_seq = 0u;
    std::deque<LbPost> lb_posts;
    bool lb_have_snapshot = false;
    LbSnapshot lb_snapshot;
    bool lb_banned = false;
    std::atomic<uint64_t> lb_seq{0u};
    uint64_t lb_last_seq = 0u;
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
// Guarded memory access (SEH-guarded memcpy, no VirtualQuery on the hot path).
// The old per-read VirtualQuery walk cost ~1-2 ms per access in the game
// process, which added up to 0.6-0.8 s hitches per apply/stats refresh. A
// SEH-guarded memcpy is nearly free for valid addresses and still fails safely
// for unmapped / no-access / read-only (when writing) pages.
// ---------------------------------------------------------------------------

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
    if (addr < kMinValidPtr || addr >= static_cast<uintptr_t>(0x0000800000000000ull) ||
        dst == nullptr || size == 0u ||
        addr > (std::numeric_limits<uintptr_t>::max)() - size)
        return false;
    MemcpyArgs args{dst, reinterpret_cast<const void*>(addr), size};
    return guarded_memcpy(&args);
}

bool write_bytes(uintptr_t addr, const void* src, std::size_t size) noexcept
{
    if (addr < kMinValidPtr || addr >= static_cast<uintptr_t>(0x0000800000000000ull) ||
        src == nullptr || size == 0u ||
        addr > (std::numeric_limits<uintptr_t>::max)() - size)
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

// Per-RPC resolution cache. Rebuilt for every request: the handling map and
// brake/steer block are looked up fresh once per RPC (never reused across
// frames, because the game moves the block when handling is rebuilt) and then
// reused for the remaining fields of that same get_many / set_many.
struct RpcLookup {
    bool brake_ready = false;
    uintptr_t brake_block = 0;
    bool susp_ready = false;
    uintptr_t susp_blocks[kSuspMaxBlocks] = {};
    uint32_t susp_count = 0;
    bool body_ready = false;
    uintptr_t body_block = 0;
    bool down_ready = false;
    uintptr_t down_block = 0;
    bool tx_ready = false;
    uintptr_t tx = 0;
};

// Brake/steer handling block (PSIN class 0xEDF48412) from the car's handling map.
uintptr_t resolve_brake_steer_block_live(uintptr_t veh_ptr) noexcept
{
    if (!g_state.handling_map || veh_ptr < kMinValidPtr ||
        g_state.brake_class_global_addr < kMinValidPtr ||
        g_state.brake_vtable_addr < kMinValidPtr || g_state.faulted.load()) {
        return 0u;
    }
    uint32_t entity_id = 0u;
    if (!read_val(veh_ptr + kEcsHandleOffset, entity_id))
        return 0u;
    // Resolve from the live handling map on every lookup instead of trusting a
    // cached pointer: the PSIN brake/steer block can be reallocated when the
    // game rebuilds a car's handling (mod items / handling refresh), and a
    // stale pointer would write into freed memory. Keep the last block only to
    // log when it moved.
    uintptr_t prev = 0u;
    {
        std::lock_guard<std::mutex> guard(g_state.mu);
        const auto it = g_state.brake_blocks.find(veh_ptr);
        if (it != g_state.brake_blocks.end() && it->second.first == entity_id)
            prev = it->second.second;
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
            if (prev != 0u && prev != block) {
                static std::atomic<int> moved_logs{0};
                if (moved_logs.fetch_add(1, std::memory_order_relaxed) < 8) {
                    char lb[160]{};
                    std::snprintf(lb, sizeof(lb),
                                  "driftify-core: brake block moved for 0x%llX (old 0x%llX, new 0x%llX)",
                                  static_cast<unsigned long long>(veh_ptr),
                                  static_cast<unsigned long long>(prev),
                                  static_cast<unsigned long long>(block));
                    log_line(VISE_LOG_INFO, lb);
                }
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

uintptr_t find_brake_steer_block(uintptr_t veh_ptr, RpcLookup* lk = nullptr) noexcept
{
    if (lk != nullptr && lk->brake_ready)
        return lk->brake_block;
    const uintptr_t block = resolve_brake_steer_block_live(veh_ptr);
    if (lk != nullptr) {
        lk->brake_ready = true;
        lk->brake_block = block;
    }
    return block;
}

// Looks up a handling block by class key in the car's handling map. The map is
// open-addressed (groups of 16 ctrl bytes, keys at +0x10, indices at +0x14).
// expect_vtable 0 skips the class-vtable check (block must still be readable).
uintptr_t lookup_handling_block(uintptr_t map, uint32_t key, uintptr_t expect_vtable) noexcept
{
    uint32_t groups = 0u;
    uintptr_t control = 0u;
    uintptr_t blocks = 0u;
    if (map < kMinValidPtr || !read_val(map + kHandlingMapGroupsOffset, groups) ||
        groups == 0u || groups > kHandlingMapMaxGroups || (groups & (groups - 1u)) != 0u ||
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
                block < kMinValidPtr || !read_val(block, vtable)) {
                return 0u;
            }
            if (expect_vtable != 0u && vtable != expect_vtable)
                return 0u;
            return block;
        }
        if (empty)
            return 0u;
    }
    return 0u;
}

// The vehicle's C17 sub-handling map (Swiss table).
uintptr_t resolve_handling_map_live(uintptr_t veh_ptr) noexcept
{
    if (!g_state.handling_map || veh_ptr < kMinValidPtr || g_state.faulted.load())
        return 0u;
    uint32_t entity_id = 0u;
    if (!read_val(veh_ptr + kEcsHandleOffset, entity_id))
        return 0u;
    EntityCompCall call{g_state.handling_map, entity_id, 0u};
    if (!guarded_entity_comp(&call)) {
        note_fault("handling_map");
        return 0u;
    }
    return call.result >= kMinValidPtr ? call.result : 0u;
}

// A readable SuspensionInfo block (0xBDAF2DC0, 0xF0 bytes) has plausible
// damping / raise / anti-roll floats at the known offsets.
bool susp_block_plausible(uintptr_t block) noexcept
{
    if (block < kMinValidPtr)
        return false;
    float comp = 0.0f, reb = 0.0f, raise = 0.0f, arb = 0.0f;
    if (!read_val(block + kSuspCompDampOffset, comp) ||
        !read_val(block + kSuspReboundDampOffset, reb) ||
        !read_val(block + kSuspRaiseOffset, raise) ||
        !read_val(block + kSuspAntiRollForceOffset, arb)) {
        return false;
    }
    if (!std::isfinite(comp) || !std::isfinite(reb) || !std::isfinite(raise) ||
        !std::isfinite(arb)) {
        return false;
    }
    return comp >= 0.0f && comp <= 20.0f && reb >= 0.0f && reb <= 40.0f &&
           raise >= -0.5f && raise <= 0.5f && arb >= 0.0f && arb <= 10.0f;
}

void add_susp_block(uintptr_t block, uintptr_t out[], uint32_t& count) noexcept
{
    if (block < kMinValidPtr || count >= kSuspMaxBlocks)
        return;
    for (uint32_t i = 0u; i < count; ++i) {
        if (out[i] == block)
            return;
    }
    out[count++] = block;
}

bool collect_susp_array(uintptr_t data, uint32_t n, uintptr_t out[], uint32_t& count) noexcept
{
    if (data < kMinValidPtr || n == 0u || n > kSuspMaxBlocks)
        return false;
    uintptr_t tmp[kSuspMaxBlocks] = {};
    uint32_t ntmp = 0u;
    bool ptrs_ok = true;
    for (uint32_t i = 0u; i < n; ++i) {
        uintptr_t elem = 0u;
        if (!read_val(data + static_cast<uintptr_t>(i) * sizeof(uintptr_t), elem) ||
            !susp_block_plausible(elem)) {
            ptrs_ok = false;
            break;
        }
        add_susp_block(elem, tmp, ntmp);
    }
    if (ptrs_ok && ntmp > 0u) {
        for (uint32_t i = 0u; i < ntmp && count < kSuspMaxBlocks; ++i)
            add_susp_block(tmp[i], out, count);
        return count > 0u;
    }
    // Fallback: the array holds the 0xF0-byte SuspensionInfo records inline.
    ntmp = 0u;
    for (uint32_t i = 0u; i < n; ++i) {
        const uintptr_t elem = data + static_cast<uintptr_t>(i) * 0xF0u;
        if (!susp_block_plausible(elem))
            return false;
        add_susp_block(elem, tmp, ntmp);
    }
    for (uint32_t i = 0u; i < ntmp && count < kSuspMaxBlocks; ++i)
        add_susp_block(tmp[i], out, count);
    return count > 0u;
}

void log_susp_resolution(uint32_t count, const char* via, uintptr_t block0, uint32_t w0lo,
                         uint32_t w1lo) noexcept
{
    static std::atomic<int> logs{0};
    if (logs.fetch_add(1, std::memory_order_relaxed) >= 6)
        return;
    uint32_t axles = 0u;
    if (block0 >= kMinValidPtr)
        (void)read_val(block0 + kSuspAxlesOffset, axles);
    char line[224]{};
    std::snprintf(line, sizeof(line),
                  "driftify-core: suspension %s: blocks=%u first=0x%llX axles=0x%X words=%08X/%08X",
                  via, count, static_cast<unsigned long long>(block0), axles, w0lo, w1lo);
    log_line(VISE_LOG_INFO, line);
}

// Resolves every SuspensionInfo block for the car. The live C17 map exposes
// SuspensionHandlingData (0xC746F5ED) whose +0x08 array holds one
// SuspensionInfo pointer per axle; some cars/maps may expose 0xBDAF2DC0
// directly. Both are supported and all found blocks are returned.
uint32_t resolve_suspension_blocks_live(uintptr_t veh_ptr, uintptr_t out[kSuspMaxBlocks]) noexcept
{
    for (uint32_t i = 0u; i < kSuspMaxBlocks; ++i)
        out[i] = 0u;
    uint32_t count = 0u;
    const uintptr_t map = resolve_handling_map_live(veh_ptr);
    if (map < kMinValidPtr)
        return 0u;

    const uintptr_t container = lookup_handling_block(map, kSuspContainerKey, 0u);
    if (container >= kMinValidPtr) {
        uint64_t w0 = 0u, w1 = 0u;
        if (read_val(container + kSuspContainerArrayOffset, w0) &&
            read_val(container + kSuspContainerArrayOffset + 8u, w1)) {
            const uint32_t w0lo = static_cast<uint32_t>(w0 & 0xFFFFFFFFull);
            const uint32_t w1lo = static_cast<uint32_t>(w1 & 0xFFFFFFFFull);
            // Common runtime layouts: {ptr, u32 count, u32 cap} (data first) or
            // {u32 count, u32 cap, ptr} (count first). RAGE atArray<T> stores a
            // 16-bit size + 16-bit capacity, so for the data-first layout the
            // axle count is the low u16 of w1 and capacity is the high u16.
            // Reading the full low u32 yields (capacity<<16)|size, which looks
            // like a huge count and rejects every multi-axle car.
            const uint32_t size16 = w1lo & 0xFFFFu;
            count = 0u;
            if (size16 > 0u && size16 <= kSuspMaxBlocks &&
                collect_susp_array(static_cast<uintptr_t>(w0), size16, out, count)) {
                log_susp_resolution(count, "container(ptr-first,u16)", out[0], w0lo, w1lo);
                return count;
            }
            count = 0u;
            if (collect_susp_array(static_cast<uintptr_t>(w0), w1lo, out, count)) {
                log_susp_resolution(count, "container(ptr-first)", out[0], w0lo, w1lo);
                return count;
            }
            count = 0u;
            if (collect_susp_array(static_cast<uintptr_t>(w1), w0lo, out, count)) {
                log_susp_resolution(count, "container(count-first)", out[0], w0lo, w1lo);
                return count;
            }
        }
    }

    uintptr_t klass = 0u;
    uint32_t key = 0u;
    if (g_state.susp_class_global_addr >= kMinValidPtr &&
        read_val(g_state.susp_class_global_addr, klass) && klass >= kMinValidPtr &&
        read_val(klass + kBrakeClassKeyOffset, key)) {
        const uintptr_t block = lookup_handling_block(map, key, 0u);
        if (susp_block_plausible(block)) {
            out[0] = block;
            log_susp_resolution(1u, "direct", block, 0u, 0u);
            return 1u;
        }
    }

    static std::atomic<int> fails{0};
    if (fails.fetch_add(1, std::memory_order_relaxed) < 4) {
        uint64_t w0 = 0u, w1 = 0u;
        if (container >= kMinValidPtr) {
            (void)read_val(container + kSuspContainerArrayOffset, w0);
            (void)read_val(container + kSuspContainerArrayOffset + 8u, w1);
        }
        char line[224]{};
        std::snprintf(line, sizeof(line),
                      "driftify-core: suspension map lookup failed: map=0x%llX container=0x%llX words=%016llX/%016llX",
                      static_cast<unsigned long long>(map),
                      static_cast<unsigned long long>(container),
                      static_cast<unsigned long long>(w0),
                      static_cast<unsigned long long>(w1));
        log_line(VISE_LOG_WARN, line);
    }
    return 0u;
}

uint32_t find_suspension_blocks(uintptr_t veh_ptr, RpcLookup* lk, uintptr_t out[kSuspMaxBlocks]) noexcept
{
    if (lk != nullptr && lk->susp_ready) {
        for (uint32_t i = 0u; i < lk->susp_count && i < kSuspMaxBlocks; ++i)
            out[i] = lk->susp_blocks[i];
        return lk->susp_count;
    }
    uintptr_t blocks[kSuspMaxBlocks] = {};
    const uint32_t count = resolve_suspension_blocks_live(veh_ptr, blocks);
    if (lk != nullptr) {
        lk->susp_ready = true;
        lk->susp_count = count;
        for (uint32_t i = 0u; i < kSuspMaxBlocks; ++i)
            lk->susp_blocks[i] = blocks[i];
    }
    for (uint32_t i = 0u; i < count && i < kSuspMaxBlocks; ++i)
        out[i] = blocks[i];
    return count;
}

// Body block (0xB4E0F8B0) from the car's C17 handling map. Plausibility check:
// mass and drag are finite and mass is in a car-like positive range.
bool body_block_plausible(uintptr_t block) noexcept
{
    if (block < kMinValidPtr)
        return false;
    float mass = 0.0f, drag = 0.0f, com_z = 0.0f, inr_z = 0.0f;
    if (!read_val(block + kBodyMassOffset, mass) ||
        !read_val(block + kBodyDragOffset, drag) ||
        !read_val(block + kBodyCoMZOffset, com_z) ||
        !read_val(block + kBodyInertiaZOffset, inr_z)) {
        return false;
    }
    if (!std::isfinite(mass) || !std::isfinite(drag) ||
        !std::isfinite(com_z) || !std::isfinite(inr_z)) {
        return false;
    }
    return mass >= 0.05f && mass <= 1000000.0f && drag >= 0.0f && drag <= 10000.0f &&
           std::fabs(com_z) <= 100.0f && inr_z > 0.0f && inr_z <= 100.0f;
}

uintptr_t resolve_body_block_live(uintptr_t veh_ptr) noexcept
{
    const uintptr_t map = resolve_handling_map_live(veh_ptr);
    if (map < kMinValidPtr)
        return 0u;
    const uintptr_t block = lookup_handling_block(map, kBodyBlockKey, 0u);
    return body_block_plausible(block) ? block : 0u;
}

uintptr_t find_body_block(uintptr_t veh_ptr, RpcLookup* lk = nullptr) noexcept
{
    if (lk != nullptr && lk->body_ready)
        return lk->body_block;
    const uintptr_t block = resolve_body_block_live(veh_ptr);
    if (lk != nullptr) {
        lk->body_ready = true;
        lk->body_block = block;
    }
    return block;
}

// Aero/downforce block (0x42673D59) from the C17 handling map.
bool downforce_block_plausible(uintptr_t block) noexcept
{
    if (block < kMinValidPtr)
        return false;
    float mod = 0.0f;
    if (!read_val(block + kDownforceModifierOffset, mod) || !std::isfinite(mod))
        return false;
    return mod >= -1000.0f && mod <= 1000.0f;
}

uintptr_t resolve_downforce_block_live(uintptr_t veh_ptr) noexcept
{
    const uintptr_t map = resolve_handling_map_live(veh_ptr);
    if (map < kMinValidPtr)
        return 0u;
    const uintptr_t block = lookup_handling_block(map, kDownforceBlockKey, 0u);
    return downforce_block_plausible(block) ? block : 0u;
}

uintptr_t find_downforce_block(uintptr_t veh_ptr, RpcLookup* lk = nullptr) noexcept
{
    if (lk != nullptr && lk->down_ready)
        return lk->down_block;
    const uintptr_t block = resolve_downforce_block_live(veh_ptr);
    if (lk != nullptr) {
        lk->down_ready = true;
        lk->down_block = block;
    }
    return block;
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

uintptr_t resolve_transmission_live(uintptr_t veh_ptr) noexcept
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

uintptr_t resolve_transmission(uintptr_t veh_ptr, RpcLookup* lk = nullptr) noexcept
{
    if (lk != nullptr && lk->tx_ready)
        return lk->tx;
    const uintptr_t tx = resolve_transmission_live(veh_ptr);
    if (lk != nullptr) {
        lk->tx_ready = true;
        lk->tx = tx;
    }
    return tx;
}

// ---------------------------------------------------------------------------
// Drivetrain layout override (GTA VI 1.0.2.1).
//
// The game does NOT pick the driven wheels from fDriveBiasFront alone (that
// scalar only feeds the traction/stability wheel groups). Its drivetrain
// update (RVA 0x5198890) and per-frame drive-share pass (RVA 0x5191a10) test
// each wheel:
//   - wheels/count: CVehicleECS_C32 + 0x94 (int32 count), + 0x98 (CWheel**)
//   - drive data  : *(uintptr_t *)(CWheel + 0x1188)
//   - drive weight: float at drive_data + 0x04 (share at +0x08 = weight / sum)
//   - driven flag : bit 0x10 of the byte at CWheel + 0x1198
// A wheel drives when its 0x10 flag is set and its drive weight is > 0.
// The override captures the stock weights/flags once per vehicle, then writes
// the average stock weight on the wheels that should drive, 0 on the others,
// and flips the 0x10 flag. Drive data can be shared by cars of the same model,
// so the previous vehicle is restored when the active vehicle changes and when
// mode 0 (stock) is requested. Mirrors ManualVI's drive-layout switch (verified
// in-game on 1.0.2.1).
// ---------------------------------------------------------------------------

bool valid_obj_ptr(uintptr_t p) noexcept
{
    return p >= kMinValidPtr && p <= 0x00007FFFFFFFFFFFull && (p & 7u) == 0u;
}

bool drive_at_front(uint32_t i, uint32_t count) noexcept
{
    // ManualVI: bikes/trikes steer wheel 0; cars/trucks have the first two.
    return count < 4u ? (i == 0u) : (i < 2u);
}

bool drive_takes(uint8_t mode, uint32_t i, uint32_t count) noexcept
{
    const bool front = drive_at_front(i, count);
    switch (mode) {
    case kDriveModeAll: return true;
    case kDriveModeRear: return !front;
    case kDriveModeFront: return front;
    default: return false;
    }
}

bool drive_collect_wheels(uintptr_t veh_ptr, uintptr_t (&wheels)[kMaxDriveWheels],
                          uint32_t& count) noexcept
{
    count = 0u;
    const uintptr_t c32 = ecs_entity_component(veh_ptr, kCompC32);
    if (c32 < kMinValidPtr)
        return false;
    int32_t n = 0;
    uintptr_t arr = 0u;
    if (!read_val(c32 + kC32WheelCountOffset, n) || n < 2 ||
        static_cast<uint32_t>(n) > kMaxDriveWheels) {
        return false;
    }
    if (!read_val(c32 + kC32WheelsPtrOffset, arr) || !valid_obj_ptr(arr))
        return false;
    for (uint32_t i = 0u; i < static_cast<uint32_t>(n); ++i) {
        uintptr_t w = 0u;
        if (!read_val(arr + static_cast<uintptr_t>(i) * sizeof(uintptr_t), w) ||
            !valid_obj_ptr(w)) {
            return false;
        }
        wheels[i] = w;
    }
    count = static_cast<uint32_t>(n);
    return true;
}

// Restores the captured baseline for the active override, then clears it.
// Caller holds g_state.drive_mu.
void drive_restore_locked() noexcept
{
    DriveOverrideState& st = g_state.drive;
    if (st.active) {
        for (uint32_t i = 0u; i < st.count; ++i) {
            const DriveWheelSlot& s = st.slots[i];
            if (s.wheel == 0u || s.drive == 0u)
                continue;
            // Only restore the flag when the wheel still points at the drive
            // data we changed (the wheel instance may have been recycled).
            uintptr_t cur_drive = 0u;
            if (read_val(s.wheel + kWheelDriveDataOffset, cur_drive) && cur_drive == s.drive) {
                uint8_t flags = 0u;
                if (read_val(s.wheel + kWheelFlagsOffset, flags)) {
                    const uint8_t next = static_cast<uint8_t>(
                        (flags & static_cast<uint8_t>(~kWheelDrivenBit)) |
                        (s.orig_driven ? kWheelDrivenBit : 0u));
                    if (next != flags)
                        (void)write_val(s.wheel + kWheelFlagsOffset, next);
                }
            }
            // Only restore the weight when it still holds the value we wrote
            // (another car of the same model may have changed it since).
            float cur_weight = 0.0f;
            if (read_val(s.drive + kDriveDataWeightOffset, cur_weight) &&
                cur_weight == s.written_weight && cur_weight != s.orig_weight) {
                (void)write_val(s.drive + kDriveDataWeightOffset, s.orig_weight);
            }
        }
    }
    st = {};
}

// Applies (or re-asserts) the requested wheel-drive layout. Caller holds
// g_state.drive_mu. wanted: 0 stock, 1 AWD, 2 RWD, 3 FWD.
DriveOpResult drive_apply_locked(uintptr_t veh_ptr, uint8_t wanted) noexcept
{
    DriveOpResult res{};
    DriveOverrideState& st = g_state.drive;
    if (st.active && st.veh_ptr != veh_ptr)
        drive_restore_locked();
    if (wanted == kDriveModeStock) {
        drive_restore_locked();
        res.ok = true;
        return res;
    }

    uintptr_t wheels[kMaxDriveWheels]{};
    uint32_t count = 0u;
    if (!drive_collect_wheels(veh_ptr, wheels, count)) {
        drive_restore_locked();
        return res;
    }

    // Reuse the stock baseline only while the wheel/drive identities match.
    bool reuse = st.active && st.veh_ptr == veh_ptr && st.count == count;
    if (reuse) {
        for (uint32_t i = 0u; i < count; ++i) {
            uintptr_t cur_drive = 0u;
            if (st.slots[i].wheel != wheels[i] ||
                !read_val(wheels[i] + kWheelDriveDataOffset, cur_drive) ||
                cur_drive != st.slots[i].drive) {
                reuse = false;
                break;
            }
        }
    }

    if (!reuse) {
        drive_restore_locked();
        st.veh_ptr = veh_ptr;
        st.count = count;
        st.mode = wanted;
        uint32_t orig_driven_count = 0u;
        double weight_sum = 0.0;
        bool front_driven = false;
        bool rear_driven = false;
        for (uint32_t i = 0u; i < count; ++i) {
            uintptr_t drive = 0u;
            uint8_t flags = 0u;
            float weight = 0.0f;
            if (!read_val(wheels[i] + kWheelDriveDataOffset, drive) ||
                !valid_obj_ptr(drive) ||
                !read_val(wheels[i] + kWheelFlagsOffset, flags) ||
                !read_val(drive + kDriveDataWeightOffset, weight) ||
                !std::isfinite(weight)) {
                st = {};
                return res;
            }
            DriveWheelSlot& s = st.slots[i];
            s.wheel = wheels[i];
            s.drive = drive;
            s.orig_weight = weight;
            s.written_weight = weight;
            s.orig_driven = (flags & kWheelDrivenBit) ? 1u : 0u;
            s.written_driven = s.orig_driven;
            if (s.orig_driven != 0u && weight > 0.0f) {
                ++orig_driven_count;
                weight_sum += static_cast<double>(weight);
                if (drive_at_front(i, count))
                    front_driven = true;
                else
                    rear_driven = true;
            }
        }
        if (orig_driven_count == 0u || (!front_driven && !rear_driven)) {
            st = {};
            return res;
        }
        st.own = front_driven && rear_driven ? kDriveModeAll
                 : (rear_driven ? kDriveModeRear : kDriveModeFront);
        const double avg = weight_sum / static_cast<double>(orig_driven_count);
        if (!std::isfinite(avg) || avg <= 0.0 ||
            avg > static_cast<double>((std::numeric_limits<float>::max)())) {
            st = {};
            return res;
        }
        st.total_weight = static_cast<float>(avg);
        st.active = true;
    }

    // Wheels sharing one drive-data object share its weight; they must be on
    // the same side of the requested layout.
    for (uint32_t i = 0u; i < count; ++i) {
        for (uint32_t j = i + 1u; j < count; ++j) {
            if (st.slots[i].drive == st.slots[j].drive &&
                drive_takes(wanted, i, count) != drive_takes(wanted, j, count)) {
                drive_restore_locked();
                return res;
            }
        }
    }

    bool write_ok = true;
    for (uint32_t i = 0u; i < count; ++i) {
        DriveWheelSlot& s = st.slots[i];
        const bool on = drive_takes(wanted, i, count);
        const float w = on ? st.total_weight : 0.0f;
        if (!write_val(s.drive + kDriveDataWeightOffset, w)) {
            write_ok = false;
            break;
        }
        s.written_weight = w;
        uint8_t flags = 0u;
        if (!read_val(s.wheel + kWheelFlagsOffset, flags)) {
            write_ok = false;
            break;
        }
        const uint8_t next = static_cast<uint8_t>(
            (flags & static_cast<uint8_t>(~kWheelDrivenBit)) |
            (on ? kWheelDrivenBit : 0u));
        if (next != flags && !write_val(s.wheel + kWheelFlagsOffset, next)) {
            write_ok = false;
            break;
        }
        s.written_driven = on ? 1u : 0u;
    }
    if (!write_ok) {
        drive_restore_locked();
        return res;
    }

    // Read back: every wheel must report the requested state.
    uint32_t driven_after = 0u;
    bool front_after = false;
    bool rear_after = false;
    for (uint32_t i = 0u; i < count; ++i) {
        const DriveWheelSlot& s = st.slots[i];
        float weight = 0.0f;
        uint8_t flags = 0u;
        if (!read_val(s.drive + kDriveDataWeightOffset, weight) ||
            !read_val(s.wheel + kWheelFlagsOffset, flags)) {
            drive_restore_locked();
            return res;
        }
        const bool on = (flags & kWheelDrivenBit) != 0u && weight > 0.0f;
        if (on != drive_takes(wanted, i, count)) {
            drive_restore_locked();
            return res;
        }
        if (on) {
            ++driven_after;
            if (drive_at_front(i, count))
                front_after = true;
            else
                rear_after = true;
        }
    }
    const bool layout_ok = wanted == kDriveModeAll ? (front_after && rear_after)
                          : wanted == kDriveModeRear ? (!front_after && rear_after)
                          : (front_after && !rear_after);
    if (!layout_ok) {
        drive_restore_locked();
        return res;
    }

    st.active = true;
    st.mode = wanted;
    res.ok = true;
    res.applied = true;
    res.mode = wanted;
    res.own = st.own;
    res.count = count;
    res.driven = driven_after;
    return res;
}

DriveOpResult drive_set_layout(uintptr_t veh_ptr, uint8_t mode) noexcept
{
    std::lock_guard<std::mutex> lock(g_state.drive_mu);
    return drive_apply_locked(veh_ptr, mode);
}

// Called from the hot "gear" RPC: keeps an active override applied even if
// the game reinitializes wheel drive data, and restores the previous car as
// soon as the caller's vehicle pointer changes.
void drive_reassert(uintptr_t veh_ptr) noexcept
{
    std::lock_guard<std::mutex> lock(g_state.drive_mu);
    DriveOverrideState& st = g_state.drive;
    if (!st.active)
        return;
    if (st.veh_ptr != veh_ptr) {
        drive_restore_locked();
        return;
    }
    const uint8_t mode = st.mode;
    if (mode != kDriveModeStock)
        (void)drive_apply_locked(veh_ptr, mode);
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
                          bool allow_clone, RpcLookup* lk = nullptr) noexcept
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
        const uintptr_t block = find_brake_steer_block(veh_ptr, lk);
        if (block < kMinValidPtr)
            return false;
        out.component_addr = block;
        out.target_addr = block + field.offset;
        if (field.offset == kBrakeDriveBiasFrontOffset)
            out.aux_addr = block + kBrakeDriveBiasRearOffset;
        return true;
    }
    case StorageKind::suspension_block_f32: {
        uintptr_t blocks[kSuspMaxBlocks] = {};
        const uint32_t count = find_suspension_blocks(veh_ptr, lk, blocks);
        if (count == 0u || blocks[0] < kMinValidPtr)
            return false;
        out.component_addr = blocks[0];
        out.target_addr = blocks[0] + field.offset;
        out.more_count = 0u;
        for (uint32_t i = 1u; i < count && out.more_count < 4u; ++i)
            out.more_addr[out.more_count++] = blocks[i] + field.offset;
        return true;
    }
    case StorageKind::body_block_f32: {
        const uintptr_t block = find_body_block(veh_ptr, lk);
        if (block < kMinValidPtr)
            return false;
        out.component_addr = block;
        out.target_addr = block + field.offset;
        // The inertia tensor is stored as (x, y, z, w) with w mirroring x;
        // keep the mirror in sync when x is written.
        if (field.offset == kBodyInertiaXOffset)
            out.aux_addr = block + kBodyInertiaWOffset;
        return true;
    }
    case StorageKind::downforce_block_f32: {
        const uintptr_t block = find_downforce_block(veh_ptr, lk);
        if (block < kMinValidPtr)
            return false;
        out.component_addr = block;
        out.target_addr = block + field.offset;
        return true;
    }
    case StorageKind::final_drive_f32: {
        const uintptr_t tx = resolve_transmission(veh_ptr, lk);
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
    case StorageKind::suspension_block_f32: {
        if (!std::isfinite(raw))
            return false;
        for (uint8_t i = 0u; i < target.more_count; ++i) {
            float extra = 0.0f;
            if (!read_val(target.more_addr[i], extra) || !std::isfinite(extra))
                return false;
        }
        out_raw = raw;
        out_value = raw;
        return true;
    }
    case StorageKind::body_block_f32:
    case StorageKind::downforce_block_f32:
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
    case StorageKind::suspension_block_f32: {
        if (!write_val(target.target_addr, value))
            return false;
        for (uint8_t i = 0u; i < target.more_count; ++i) {
            if (!write_val(target.more_addr[i], value))
                return false;
        }
        return true;
    }
    case StorageKind::body_block_f32: {
        if (!write_val(target.target_addr, value))
            return false;
        if (field.offset == kBodyInertiaXOffset && target.aux_addr != 0u)
            return write_val(target.aux_addr, value);
        return true;
    }
    case StorageKind::downforce_block_f32:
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
            // The game keeps the normalized fDriveBias scalar at +0x60 and
            // may re-derive the +0x64/+0x68 pair from it (handling functor
            // 0xEF9B30). Write all three so the layout survives that refresh.
            const float scalar = std::clamp(value, 0.0f, 1.0f);
            return write_val(target.target_addr, front) &&
                   write_val(target.aux_addr, rear) &&
                   write_val(target.component_addr + kBrakeDriveBiasScalarOffset, scalar);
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

    // Suspension handling block class getter (PSIN class 0xBDAF2DC0).
    bool susp_ok = false;
    if (in_image(kSuspClassGetterRva, 8u)) {
        uint8_t getter_sig[8]{};
        susp_ok = read_bytes(base + kSuspClassGetterRva, getter_sig, sizeof(getter_sig)) &&
                  getter_sig[0] == 0x48 && getter_sig[1] == 0x8B && getter_sig[2] == 0x05 &&
                  getter_sig[7] == 0xC3;
        if (susp_ok) {
            int32_t disp = 0;
            std::memcpy(&disp, getter_sig + 3, sizeof(disp));
            const uint64_t target =
                static_cast<uint64_t>(static_cast<int64_t>(base + kSuspClassGetterRva + 7) +
                                      static_cast<int64_t>(disp));
            susp_ok = target == base + kSuspClassGlobalRva;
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
    if (susp_ok)
        g_state.susp_class_global_addr = base + kSuspClassGlobalRva;
    if (gearbox_ok) {
        g_state.gearbox_comp =
            reinterpret_cast<uintptr_t (*)(uint32_t)>(base + kGearboxCompRva);
    }
    g_state.resolved = true;
    char line[224]{};
    std::snprintf(line, sizeof(line),
                  "driftify-core %s ready: image=0x%llX brake_block=%s susp_block=%s gearbox=%s",
                  kPluginVersion, static_cast<unsigned long long>(base),
                  brake_ok ? "ok" : "unavailable", susp_ok ? "ok" : "unavailable",
                  gearbox_ok ? "ok" : "unavailable");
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
// GitHub update check.
//
// The Luau sandbox has no HTTP API, so the plugin runs one background WinHTTP
// GET for the latest stable GitHub release of Sloppenheimerr/Driftify. The
// script starts it with the "update_check" RPC and polls that RPC until the
// state is "done" (newer = 0/1, latest, tag, url) or "error". Nothing is ever
// downloaded or written, the game tick never waits for the network, and an
// offline / rate-limited answer is treated as "no update information".
//
// DRIFTIFY_UPDATE_URL overrides the request URL (http or https) for local
// update-server tests.
// ---------------------------------------------------------------------------

using Version4 = std::array<int, 4>;

bool parse_version(const std::string& raw, Version4& out) noexcept
{
    out = {0, 0, 0, 0};
    std::size_t i = 0u;
    while (i < raw.size() && (raw[i] == ' ' || raw[i] == '\t' || raw[i] == '\r' || raw[i] == '\n'))
        ++i;
    if (i < raw.size() && (raw[i] == 'v' || raw[i] == 'V'))
        ++i;
    bool any = false;
    for (std::size_t part = 0u; part < out.size(); ++part) {
        if (i >= raw.size() || raw[i] < '0' || raw[i] > '9')
            break;
        int value = 0;
        while (i < raw.size() && raw[i] >= '0' && raw[i] <= '9') {
            if (value < 1000000)
                value = value * 10 + (raw[i] - '0');
            ++i;
        }
        out[part] = value;
        any = true;
        if (i < raw.size() && raw[i] == '.') {
            ++i;
            continue;
        }
        break;
    }
    return any;
}

int compare_version(const Version4& a, const Version4& b) noexcept
{
    for (std::size_t i = 0u; i < a.size(); ++i) {
        if (a[i] != b[i])
            return a[i] < b[i] ? -1 : 1;
    }
    return 0;
}

std::string format_version(const Version4& v)
{
    return std::to_string(v[0]) + "." + std::to_string(v[1]) + "." + std::to_string(v[2]);
}

std::string json_escape(const std::string& text)
{
    std::string out;
    out.reserve(text.size() + 8u);
    for (const unsigned char c : text) {
        switch (c) {
        case '"': out += "\\\""; break;
        case '\\': out += "\\\\"; break;
        case '\b': out += "\\b"; break;
        case '\f': out += "\\f"; break;
        case '\n': out += "\\n"; break;
        case '\r': out += "\\r"; break;
        case '\t': out += "\\t"; break;
        default:
            if (c < 0x20u) {
                char esc[8]{};
                std::snprintf(esc, sizeof(esc), "\\u%04x", static_cast<unsigned>(c));
                out += esc;
            } else {
                out.push_back(static_cast<char>(c));
            }
            break;
        }
    }
    return out;
}

std::wstring update_check_url()
{
    wchar_t buf[2048]{};
    const DWORD n = GetEnvironmentVariableW(L"DRIFTIFY_UPDATE_URL", buf, 2048);
    if (n > 0u && n < 2048u)
        return std::wstring(buf, n);
    return std::wstring(kUpdateUrlDefault);
}

bool http_get_text(const std::wstring& url, std::string& body, std::string& error) noexcept
{
    body.clear();
    error.clear();
    URL_COMPONENTS parts{};
    parts.dwStructSize = sizeof(parts);
    wchar_t host[256]{};
    wchar_t path[2048]{};
    wchar_t extra[1024]{};
    parts.lpszHostName = host;
    parts.dwHostNameLength = static_cast<DWORD>(std::size(host));
    parts.lpszUrlPath = path;
    parts.dwUrlPathLength = static_cast<DWORD>(std::size(path));
    parts.lpszExtraInfo = extra;
    parts.dwExtraInfoLength = static_cast<DWORD>(std::size(extra));
    if (!WinHttpCrackUrl(url.c_str(), static_cast<DWORD>(url.size()), 0u, &parts)) {
        error = "invalid update URL";
        return false;
    }
    std::wstring target(path);
    target.append(extra);

    HINTERNET session = WinHttpOpen(L"Driftify-UpdateCheck/1.0",
                                    WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, WINHTTP_NO_PROXY_NAME,
                                    WINHTTP_NO_PROXY_BYPASS, 0u);
    if (!session) {
        session = WinHttpOpen(L"Driftify-UpdateCheck/1.0", WINHTTP_ACCESS_TYPE_DEFAULT_PROXY,
                              WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0u);
    }
    if (!session) {
        error = "WinHttpOpen failed";
        return false;
    }
    // Short timeouts keep shutdown joins bounded if the game is closed while
    // the check is still in flight; an offline/blocked network is skipped.
    WinHttpSetTimeouts(session, 1500, 1500, 2000, 3000);
    HINTERNET connect = nullptr;
    HINTERNET request = nullptr;
    auto cleanup = [&]() {
        if (request)
            WinHttpCloseHandle(request);
        if (connect)
            WinHttpCloseHandle(connect);
        WinHttpCloseHandle(session);
    };

    if (g_state.update_stop.load(std::memory_order_acquire)) {
        cleanup();
        return false;
    }
    connect = WinHttpConnect(session, host, parts.nPort, 0u);
    if (!connect) {
        error = "WinHttpConnect failed";
        cleanup();
        return false;
    }
    const DWORD flags = parts.nScheme == INTERNET_SCHEME_HTTPS ? WINHTTP_FLAG_SECURE : 0u;
    request = WinHttpOpenRequest(connect, L"GET", target.c_str(), nullptr, WINHTTP_NO_REFERER,
                                 WINHTTP_DEFAULT_ACCEPT_TYPES, flags);
    if (!request) {
        error = "WinHttpOpenRequest failed";
        cleanup();
        return false;
    }
    static const wchar_t kHeaders[] =
        L"Accept: application/vnd.github+json\r\nX-GitHub-Api-Version: 2022-11-28\r\n";
    (void)WinHttpAddRequestHeaders(request, kHeaders, static_cast<DWORD>(-1),
                                   WINHTTP_ADDREQ_FLAG_ADD | WINHTTP_ADDREQ_FLAG_REPLACE);
    if (!WinHttpSendRequest(request, WINHTTP_NO_ADDITIONAL_HEADERS, 0u, WINHTTP_NO_REQUEST_DATA, 0u,
                            0u, 0u) ||
        !WinHttpReceiveResponse(request, nullptr)) {
        error = "request failed";
        cleanup();
        return false;
    }
    DWORD status = 0u;
    DWORD status_size = sizeof(status);
    if (!WinHttpQueryHeaders(request, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
                             WINHTTP_HEADER_NAME_BY_INDEX, &status, &status_size,
                             WINHTTP_NO_HEADER_INDEX)) {
        error = "status query failed";
        cleanup();
        return false;
    }
    if (status != 200u) {
        error = "HTTP " + std::to_string(status);
        cleanup();
        return false;
    }
    constexpr std::size_t kMaxBody = 512u * 1024u;
    for (;;) {
        if (g_state.update_stop.load(std::memory_order_acquire)) {
            cleanup();
            return false;
        }
        DWORD available = 0u;
        if (!WinHttpQueryDataAvailable(request, &available)) {
            error = "read failed";
            cleanup();
            return false;
        }
        if (available == 0u)
            break;
        if (body.size() + available > kMaxBody) {
            error = "response too large";
            cleanup();
            return false;
        }
        std::string chunk(available, '\0');
        DWORD got = 0u;
        if (!WinHttpReadData(request, chunk.data(), available, &got)) {
            error = "read failed";
            cleanup();
            return false;
        }
        if (got == 0u)
            break;
        body.append(chunk.data(), got);
    }
    cleanup();
    return true;
}

void run_update_check(std::string current, std::wstring url) noexcept
{
    try {
        std::string error;
        std::string body;
        bool ok = http_get_text(url, body, error);
        std::string tag;
        std::string release_url;
        Version4 remote{};
        Version4 local{};
        bool newer = false;
        std::string latest;
        if (ok && (!json_string(body, "tag_name", tag) || !parse_version(tag, remote))) {
            ok = false;
            error = "release JSON missing tag_name";
        }
        if (ok && !parse_version(current, local)) {
            current = kPluginVersion;
            if (!parse_version(current, local)) {
                ok = false;
                error = "invalid local version";
            }
        }
        if (ok) {
            latest = format_version(remote);
            newer = compare_version(remote, local) > 0;
            if (!json_string(body, "html_url", release_url) || release_url.empty()) {
                release_url.clear();
                for (const wchar_t* p = kUpdateUrlFallback; p && *p; ++p)
                    release_url.push_back(static_cast<char>(*p));
            }
        }
        if (g_state.update_stop.load(std::memory_order_acquire))
            return;
        {
            std::lock_guard<std::mutex> lock(g_state.update_mu);
            g_state.update_current = current;
            if (ok) {
                g_state.update_state = "done";
                g_state.update_latest = latest;
                g_state.update_tag = tag;
                g_state.update_url = release_url;
                g_state.update_newer = newer;
                g_state.update_error.clear();
            } else {
                g_state.update_state = "error";
                g_state.update_error = error.empty() ? "request failed" : error;
            }
        }
        if (ok) {
            std::string line = "[driftify] update check: " + current + " -> latest " + latest +
                               (newer ? " (update available)" : " (up to date)");
            log_line(VISE_LOG_INFO, line);
        } else {
            log_line(VISE_LOG_INFO, "[driftify] update check skipped: " + error);
        }
    } catch (...) {
        if (!g_state.update_stop.load(std::memory_order_acquire)) {
            std::lock_guard<std::mutex> lock(g_state.update_mu);
            g_state.update_state = "error";
            g_state.update_error = "exception";
        }
    }
}

void start_update_check(const std::string& requested) noexcept
{
    Version4 parsed{};
    const std::string current =
        parse_version(requested, parsed) ? requested : std::string(kPluginVersion);
    const std::wstring url = update_check_url();
    std::lock_guard<std::mutex> lock(g_state.update_mu);
    if (g_state.update_started)
        return;
    g_state.update_started = true;
    g_state.update_state = "checking";
    g_state.update_current = current;
    g_state.update_latest.clear();
    g_state.update_tag.clear();
    g_state.update_url.clear();
    g_state.update_error.clear();
    g_state.update_newer = false;
    g_state.update_stop.store(false, std::memory_order_release);
    try {
        g_state.update_thread = std::thread([current, url]() { run_update_check(current, url); });
    } catch (...) {
        g_state.update_state = "error";
        g_state.update_error = "thread";
    }
}

void stop_update_check() noexcept
{
    g_state.update_stop.store(true, std::memory_order_release);
    std::thread worker;
    {
        std::lock_guard<std::mutex> lock(g_state.update_mu);
        if (g_state.update_thread.joinable())
            worker = std::move(g_state.update_thread);
    }
    if (worker.joinable()) {
        if (worker.get_id() == std::this_thread::get_id())
            worker.detach();
        else
            worker.join();
    }
}

void reset_update_check() noexcept
{
    std::lock_guard<std::mutex> lock(g_state.update_mu);
    g_state.update_started = false;
    g_state.update_state = "idle";
    g_state.update_current.clear();
    g_state.update_latest.clear();
    g_state.update_tag.clear();
    g_state.update_url.clear();
    g_state.update_error.clear();
    g_state.update_newer = false;
    g_state.update_stop.store(false, std::memory_order_release);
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

std::wstring find_kerosene_file(const wchar_t* env_name, const wchar_t* rel) noexcept
{
    wchar_t override_buf[MAX_PATH * 2]{};
    if (env_name != nullptr) {
        const DWORD ov = GetEnvironmentVariableW(env_name, override_buf, MAX_PATH * 2);
        if (ov > 0u && ov < MAX_PATH * 2u)
            return std::wstring(override_buf, ov);
    }
    std::wstring dir = module_directory();
    for (int i = 0; i < 8 && !dir.empty(); ++i) {
        std::wstring candidate = dir + rel;
        if (GetFileAttributesW(candidate.c_str()) != INVALID_FILE_ATTRIBUTES)
            return candidate;
        const std::size_t slash = dir.find_last_of(L"\\/");
        if (slash == std::wstring::npos)
            break;
        dir.resize(slash);
    }
    return {};
}

std::wstring find_kerosene_ini() noexcept
{
    return find_kerosene_file(L"DRIFTIFY_KERO_INI", L"\\plugins\\Kerosene\\drivetrain.ini");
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
// Leaderboard HTTP client (async worker thread; script polls for results).
// ---------------------------------------------------------------------------

std::wstring lb_base_url()
{
    wchar_t buf[1024]{};
    const DWORD n = GetEnvironmentVariableW(L"DRIFTIFY_LB_URL", buf, 1024);
    std::wstring url;
    if (n > 0u && n < 1024u)
        url.assign(buf, n);
    else
        url.assign(kLbUrlDefault);
    while (!url.empty() && url.back() == L'/')
        url.pop_back();
    return url;
}

std::wstring lb_wide(const std::string& text)
{
    std::wstring out;
    out.reserve(text.size());
    for (const unsigned char c : text)
        out.push_back(static_cast<wchar_t>(c));
    return out;
}

std::string lb_safe_board(const std::string& board)
{
    if (board == "career" || board == "dist")
        return board;
    return "combo";
}

bool lb_http_request(const std::wstring& url, const wchar_t* method, const std::string& req_body,
                     std::string& body, int& status_out, std::string& error) noexcept
{
    body.clear();
    error.clear();
    status_out = 0;
    URL_COMPONENTS parts{};
    parts.dwStructSize = sizeof(parts);
    wchar_t host[256]{};
    wchar_t path[2048]{};
    wchar_t extra[1024]{};
    parts.lpszHostName = host;
    parts.dwHostNameLength = static_cast<DWORD>(std::size(host));
    parts.lpszUrlPath = path;
    parts.dwUrlPathLength = static_cast<DWORD>(std::size(path));
    parts.lpszExtraInfo = extra;
    parts.dwExtraInfoLength = static_cast<DWORD>(std::size(extra));
    if (!WinHttpCrackUrl(url.c_str(), static_cast<DWORD>(url.size()), 0u, &parts)) {
        error = "invalid url";
        return false;
    }
    std::wstring target(path);
    target.append(extra);
    HINTERNET session = WinHttpOpen(L"Driftify-Leaderboard/1.0",
                                    WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, WINHTTP_NO_PROXY_NAME,
                                    WINHTTP_NO_PROXY_BYPASS, 0u);
    if (!session) {
        session = WinHttpOpen(L"Driftify-Leaderboard/1.0", WINHTTP_ACCESS_TYPE_DEFAULT_PROXY,
                              WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0u);
    }
    if (!session) {
        error = "WinHttpOpen failed";
        return false;
    }
    WinHttpSetTimeouts(session, 1500, 1500, 2000, 3000);
    HINTERNET connect = nullptr;
    HINTERNET request = nullptr;
    auto cleanup = [&]() {
        if (request)
            WinHttpCloseHandle(request);
        if (connect)
            WinHttpCloseHandle(connect);
        WinHttpCloseHandle(session);
    };
    {
        std::lock_guard<std::mutex> lock(g_state.lb_mu);
        if (g_state.lb_stop) {
            cleanup();
            error = "stopped";
            return false;
        }
    }
    connect = WinHttpConnect(session, host, parts.nPort, 0u);
    if (!connect) {
        error = "WinHttpConnect failed";
        cleanup();
        return false;
    }
    const DWORD flags = parts.nScheme == INTERNET_SCHEME_HTTPS ? WINHTTP_FLAG_SECURE : 0u;
    request = WinHttpOpenRequest(connect, method, target.c_str(), nullptr, WINHTTP_NO_REFERER,
                                 WINHTTP_DEFAULT_ACCEPT_TYPES, flags);
    if (!request) {
        error = "WinHttpOpenRequest failed";
        cleanup();
        return false;
    }
    const bool is_post = method != nullptr && method[0] == L'P';
    const std::wstring headers =
        is_post ? L"Accept: application/json\r\nContent-Type: application/json\r\n"
                : L"Accept: application/json\r\n";
    (void)WinHttpAddRequestHeaders(request, headers.c_str(), static_cast<DWORD>(-1),
                                   WINHTTP_ADDREQ_FLAG_ADD | WINHTTP_ADDREQ_FLAG_REPLACE);
    LPVOID data = WINHTTP_NO_REQUEST_DATA;
    DWORD data_len = 0u;
    if (is_post && !req_body.empty()) {
        data = const_cast<char*>(req_body.data());
        data_len = static_cast<DWORD>(req_body.size());
    }
    if (!WinHttpSendRequest(request, WINHTTP_NO_ADDITIONAL_HEADERS, 0u, data, data_len, data_len, 0u) ||
        !WinHttpReceiveResponse(request, nullptr)) {
        error = "request failed";
        cleanup();
        return false;
    }
    DWORD status = 0u;
    DWORD status_size = sizeof(status);
    if (!WinHttpQueryHeaders(request, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
                             WINHTTP_HEADER_NAME_BY_INDEX, &status, &status_size,
                             WINHTTP_NO_HEADER_INDEX)) {
        error = "status query failed";
        cleanup();
        return false;
    }
    status_out = static_cast<int>(status);
    constexpr std::size_t kMaxBody = 256u * 1024u;
    for (;;) {
        {
            std::lock_guard<std::mutex> lock(g_state.lb_mu);
            if (g_state.lb_stop) {
                cleanup();
                error = "stopped";
                return false;
            }
        }
        DWORD available = 0u;
        if (!WinHttpQueryDataAvailable(request, &available)) {
            error = "read failed";
            cleanup();
            return false;
        }
        if (available == 0u)
            break;
        if (body.size() + available > kMaxBody) {
            error = "response too large";
            cleanup();
            return false;
        }
        std::string chunk(available, '\0');
        DWORD got = 0u;
        if (!WinHttpReadData(request, chunk.data(), available, &got)) {
            error = "read failed";
            cleanup();
            return false;
        }
        if (got == 0u)
            break;
        body.append(chunk.data(), got);
    }
    cleanup();
    return true;
}

void lb_parse_lines(const std::string& text, LbSnapshot& snap)
{
    snap.good = false;
    snap.banned = false;
    snap.board.clear();
    snap.season = 0;
    snap.message.clear();
    snap.you_rank = 0;
    snap.you_score = 0.0;
    snap.you_name.clear();
    snap.rows.clear();
    std::size_t pos = 0u;
    while (pos <= text.size()) {
        const std::size_t nl = text.find('\n', pos);
        const std::size_t end = nl == std::string::npos ? text.size() : nl;
        std::string line = text.substr(pos, end - pos);
        while (!line.empty() && (line.back() == '\r' || line.back() == ' '))
            line.pop_back();
        if (line.rfind("ok=", 0) == 0) {
            snap.good = line.substr(3) == "1";
        } else if (line.rfind("board=", 0) == 0) {
            snap.board = line.substr(6);
        } else if (line.rfind("season=", 0) == 0) {
            snap.season = std::atoi(line.substr(7).c_str());
        } else if (line.rfind("banned=", 0) == 0) {
            snap.banned = line.substr(7) == "1";
        } else if (line.rfind("message=", 0) == 0) {
            snap.message = line.substr(8);
        } else if (line.rfind("you_rank=", 0) == 0) {
            snap.you_rank = std::atoi(line.substr(9).c_str());
        } else if (line.rfind("you_score=", 0) == 0) {
            snap.you_score = std::strtod(line.substr(10).c_str(), nullptr);
        } else if (line.rfind("you_name=", 0) == 0) {
            snap.you_name = line.substr(9);
        } else if (line.rfind("row=", 0) == 0) {
            const std::string rest = line.substr(4);
            const std::size_t p1 = rest.find('|');
            const std::size_t p2 = p1 == std::string::npos ? std::string::npos : rest.find('|', p1 + 1u);
            const std::size_t p3 = p2 == std::string::npos ? std::string::npos : rest.find('|', p2 + 1u);
            if (p1 != std::string::npos && p2 != std::string::npos && p3 != std::string::npos) {
                LbRow row;
                row.rank = std::atoi(rest.substr(0u, p1).c_str());
                row.name = rest.substr(p1 + 1u, p2 - p1 - 1u);
                row.score = std::strtod(rest.substr(p2 + 1u, p3 - p2 - 1u).c_str(), nullptr);
                row.me = rest.substr(p3 + 1u) == "1";
                if (row.rank > 0)
                    snap.rows.push_back(std::move(row));
            }
        }
        if (nl == std::string::npos)
            break;
        pos = nl + 1u;
    }
}

void leaderboard_worker_main() noexcept
{
    for (;;) {
        LbPost post;
        bool have_post = false;
        bool have_get = false;
        std::string board;
        std::string pid;
        uint64_t seq = 0u;
        {
            std::unique_lock<std::mutex> lock(g_state.lb_mu);
            g_state.lb_cv.wait(lock, []() {
                return g_state.lb_stop || !g_state.lb_posts.empty() || g_state.lb_pending_get;
            });
            if (g_state.lb_stop)
                return;
            if (!g_state.lb_posts.empty()) {
                post = std::move(g_state.lb_posts.front());
                g_state.lb_posts.pop_front();
                have_post = true;
            } else if (g_state.lb_pending_get) {
                board = g_state.lb_get_board;
                pid = g_state.lb_get_pid;
                seq = g_state.lb_get_seq;
                g_state.lb_pending_get = false;
                have_get = true;
            }
        }
        if (have_post) {
            std::string body, err;
            int status = 0;
            const std::wstring url = lb_base_url() + lb_wide(post.path);
            const bool ok = lb_http_request(url, L"POST", post.body, body, status, err);
            const bool good = ok && status == 200 && body.find("\"ok\":true") != std::string::npos;
            if (status == 403 || (ok && body.find("\"banned\":true") != std::string::npos)) {
                std::lock_guard<std::mutex> lock(g_state.lb_mu);
                g_state.lb_banned = true;
            } else if (good) {
                std::lock_guard<std::mutex> lock(g_state.lb_mu);
                g_state.lb_banned = false;
            } else {
                static std::atomic<int> post_logs{0};
                if (post_logs.fetch_add(1, std::memory_order_relaxed) < 6) {
                    char line[224]{};
                    std::snprintf(line, sizeof(line),
                                  "driftify-core: leaderboard %s failed: status=%d %s",
                                  post.path.c_str(), status, ok ? body.substr(0u, 80).c_str() : err.c_str());
                    log_line(VISE_LOG_WARN, line);
                }
            }
            continue;
        }
        if (!have_get)
            continue;
        const std::wstring url = lb_base_url() + L"/v1/leaderboard?format=lines&board=" +
                                 lb_wide(lb_safe_board(board)) + L"&limit=10&player_id=" + lb_wide(pid);
        std::string body, err;
        int status = 0;
        const bool ok = lb_http_request(url, L"GET", "", body, status, err);
        LbSnapshot snap;
        snap.seq = seq;
        if (ok && status == 200) {
            lb_parse_lines(body, snap);
            snap.seq = seq;
            if (snap.board.empty())
                snap.board = lb_safe_board(board);
            if (!snap.good)
                snap.error = "bad response";
        } else {
            snap.error = ok ? ("HTTP " + std::to_string(status)) : (err.empty() ? "offline" : err);
        }
        if (snap.good) {
            static std::atomic<int> get_logs{0};
            if (get_logs.fetch_add(1, std::memory_order_relaxed) < 4) {
                char line[160]{};
                std::snprintf(line, sizeof(line),
                              "driftify-core: leaderboard poll ok board=%s rows=%u rank=%d banned=%d",
                              snap.board.c_str(), static_cast<unsigned>(snap.rows.size()),
                              snap.you_rank, snap.banned ? 1 : 0);
                log_line(VISE_LOG_INFO, line);
            }
        }
        {
            std::lock_guard<std::mutex> lock(g_state.lb_mu);
            g_state.lb_snapshot = std::move(snap);
            g_state.lb_have_snapshot = true;
            g_state.lb_last_seq = seq;
            g_state.lb_banned = g_state.lb_snapshot.banned;
        }
    }
}

bool ensure_leaderboard_worker() noexcept
{
    std::lock_guard<std::mutex> lock(g_state.lb_mu);
    if (g_state.lb_started)
        return !g_state.lb_stop;
    g_state.lb_stop = false;
    g_state.lb_started = true;
    try {
        g_state.lb_thread = std::thread([]() { leaderboard_worker_main(); });
    } catch (...) {
        g_state.lb_started = false;
        return false;
    }
    return true;
}

void stop_leaderboard() noexcept
{
    std::thread worker;
    {
        std::lock_guard<std::mutex> lock(g_state.lb_mu);
        g_state.lb_stop = true;
        g_state.lb_pending_get = false;
        g_state.lb_posts.clear();
        if (g_state.lb_thread.joinable())
            worker = std::move(g_state.lb_thread);
        g_state.lb_started = false;
    }
    g_state.lb_cv.notify_all();
    if (worker.joinable()) {
        if (worker.get_id() == std::this_thread::get_id())
            worker.detach();
        else
            worker.join();
    }
}

void reset_leaderboard() noexcept
{
    std::lock_guard<std::mutex> lock(g_state.lb_mu);
    g_state.lb_stop = false;
    g_state.lb_started = false;
    g_state.lb_pending_get = false;
    g_state.lb_posts.clear();
    g_state.lb_have_snapshot = false;
    g_state.lb_banned = false;
    g_state.lb_seq.store(0u, std::memory_order_relaxed);
    g_state.lb_last_seq = 0u;
}

// ---------------------------------------------------------------------------
// RPC operations.
// ---------------------------------------------------------------------------

char g_last_rpc_op[32] = {0};
std::atomic<uint32_t> g_rpc_count{0u};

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
        std::snprintf(g_last_rpc_op, sizeof(g_last_rpc_op), "%.24s", op.c_str());
        g_rpc_count.fetch_add(1u, std::memory_order_relaxed);
        char out[2048]{}; // get_many/set_many accept up to 48 hashes (was 32/1024)

        if (op == "now") {
            // Monotonic millisecond clock for the script's hitch profiling.
            static const double qpc_ms = []() noexcept {
                LARGE_INTEGER f{};
                if (!QueryPerformanceFrequency(&f) || f.QuadPart <= 0)
                    return 0.0;
                return 1000.0 / static_cast<double>(f.QuadPart);
            }();
            LARGE_INTEGER c{};
            QueryPerformanceCounter(&c);
            const int n = std::snprintf(out, sizeof(out),
                                        "{\"id\":%llu,\"ok\":1,\"t\":%.3f}",
                                        static_cast<unsigned long long>(id),
                                        static_cast<double>(c.QuadPart) * qpc_ms);
            if (n > 0)
                send_response(out, static_cast<std::size_t>(n));
            return;
        }

        if (op == "ping") {
            const int n = std::snprintf(out, sizeof(out),
                                        "{\"id\":%llu,\"ok\":1,\"v\":\"%s\"}",
                                        static_cast<unsigned long long>(id), kPluginVersion);
            if (n > 0)
                send_response(out, static_cast<std::size_t>(n));
            return;
        }

        if (op == "update_check") {
            std::string requested;
            if (!json_string(body, "v", requested) || requested.empty())
                requested = kPluginVersion;
            start_update_check(requested);
            std::string state, current, latest, tag, url;
            bool newer = false;
            {
                std::lock_guard<std::mutex> lock(g_state.update_mu);
                state = g_state.update_state;
                current = g_state.update_current;
                latest = g_state.update_latest;
                tag = g_state.update_tag;
                url = g_state.update_url;
                newer = g_state.update_newer;
            }
            std::string resp = "{\"id\":" + std::to_string(static_cast<unsigned long long>(id)) +
                               ",\"ok\":1,\"state\":\"" + json_escape(state) + "\"";
            if (state == "done") {
                resp += ",\"newer\":";
                resp += newer ? "1" : "0";
                resp += ",\"current\":\"" + json_escape(current) + "\"";
                resp += ",\"latest\":\"" + json_escape(latest) + "\"";
                resp += ",\"tag\":\"" + json_escape(tag) + "\"";
                resp += ",\"url\":\"" + json_escape(url) + "\"";
            } else if (state == "error") {
                resp += ",\"current\":\"" + json_escape(current) + "\"";
            }
            resp += "}";
            send_response(resp.c_str(), resp.size());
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

        if (op == "lb_id") {
            static std::mutex rid_mu;
            static uint64_t state = 0u;
            uint64_t v = 0u;
            {
                std::lock_guard<std::mutex> lock(rid_mu);
                if (state == 0u) {
                    LARGE_INTEGER c{};
                    QueryPerformanceCounter(&c);
                    state = (static_cast<uint64_t>(GetTickCount64()) * 0x9E3779B97F4A7C15ull) ^
                            static_cast<uint64_t>(c.QuadPart) ^
                            static_cast<uint64_t>(reinterpret_cast<uintptr_t>(&g_state)) ^
                            static_cast<uint64_t>(GetCurrentProcessId());
                    if (state == 0u)
                        state = 0x9E3779B97F4A7C15ull;
                }
                state ^= state << 13;
                state ^= state >> 7;
                state ^= state << 17;
                v = state;
            }
            const int n = std::snprintf(out, sizeof(out),
                                        "{\"id\":%llu,\"ok\":1,\"pid\":\"p_%016llx\"}",
                                        static_cast<unsigned long long>(id),
                                        static_cast<unsigned long long>(v));
            if (n > 0)
                send_response(out, static_cast<std::size_t>(n));
            return;
        }

        if (op == "lb_get") {
            std::string board, pid;
            if (!json_string(body, "board", board) || board.empty())
                board = "combo";
            if (!json_string(body, "pid", pid))
                pid.clear();
            std::string safe;
            for (const char c : pid) {
                if ((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_' || c == '-') {
                    safe.push_back(c);
                    if (safe.size() >= 64u)
                        break;
                }
            }
            if (safe.size() < 8u)
                safe.clear();
            const uint64_t seq = g_state.lb_seq.fetch_add(1u, std::memory_order_relaxed) + 1u;
            if (!ensure_leaderboard_worker()) {
                respond_id_ok(id, false);
                return;
            }
            {
                std::lock_guard<std::mutex> lock(g_state.lb_mu);
                g_state.lb_get_board = lb_safe_board(board);
                g_state.lb_get_pid = safe;
                g_state.lb_get_seq = seq;
                g_state.lb_pending_get = true;
            }
            g_state.lb_cv.notify_one();
            const int n = std::snprintf(out, sizeof(out),
                                        "{\"id\":%llu,\"ok\":1,\"seq\":%llu}",
                                        static_cast<unsigned long long>(id),
                                        static_cast<unsigned long long>(seq));
            if (n > 0)
                send_response(out, static_cast<std::size_t>(n));
            return;
        }

        if (op == "lb_poll") {
            double seq_num = 0.0;
            const uint64_t want = json_number(body, "seq", seq_num) && seq_num >= 0.0
                                      ? static_cast<uint64_t>(seq_num)
                                      : 0u;
            bool done = false;
            bool banned = false;
            LbSnapshot snap;
            {
                std::lock_guard<std::mutex> lock(g_state.lb_mu);
                banned = g_state.lb_banned;
                if (want != 0u && g_state.lb_have_snapshot && g_state.lb_snapshot.seq == want) {
                    done = true;
                    snap = g_state.lb_snapshot;
                }
            }
            if (!done) {
                const int n = std::snprintf(out, sizeof(out),
                                            "{\"id\":%llu,\"ok\":1,\"done\":0,\"banned\":%d}",
                                            static_cast<unsigned long long>(id), banned ? 1 : 0);
                if (n > 0)
                    send_response(out, static_cast<std::size_t>(n));
                return;
            }
            char head[224]{};
            std::snprintf(head, sizeof(head),
                          "{\"id\":%llu,\"ok\":1,\"done\":1,\"good\":%d,\"banned\":%d,"
                          "\"season\":%d,\"you_rank\":%d,\"you_score\":%.7g,",
                          static_cast<unsigned long long>(id), snap.good ? 1 : 0,
                          (snap.banned || banned) ? 1 : 0, snap.season, snap.you_rank, snap.you_score);
            std::string resp(head);
            resp += "\"board\":\"" + json_escape(snap.board) + "\",\"message\":\"" +
                    json_escape(snap.message) + "\",\"you_name\":\"" + json_escape(snap.you_name) +
                    "\",\"err\":\"" + json_escape(snap.error) + "\",\"rows\":[";
            for (std::size_t i = 0u; i < snap.rows.size(); ++i) {
                if (i)
                    resp.push_back(',');
                const LbRow& r = snap.rows[i];
                char rowbuf[256]{};
                std::snprintf(rowbuf, sizeof(rowbuf),
                              "{\"r\":%d,\"n\":\"%s\",\"v\":%.7g,\"me\":%d}",
                              r.rank, json_escape(r.name).c_str(), r.score, r.me ? 1 : 0);
                resp += rowbuf;
            }
            resp += "]}";
            send_response(resp.c_str(), resp.size());
            return;
        }

        if (op == "lb_submit") {
            std::string pid, name, car;
            if (!json_string(body, "pid", pid) || pid.empty()) {
                respond_id_ok(id, false);
                return;
            }
            (void)json_string(body, "name", name);
            (void)json_string(body, "car", car);
            double combo = 0.0, career = 0.0, best_dist = 0.0, avg_angle = 0.0, mult = 0.0;
            double season = 0.0;
            (void)json_number(body, "combo", combo);
            (void)json_number(body, "career", career);
            (void)json_number(body, "best_dist", best_dist);
            (void)json_number(body, "avg_angle", avg_angle);
            (void)json_number(body, "mult", mult);
            (void)json_number(body, "season", season);
            if (!std::isfinite(combo) || !std::isfinite(career) || !std::isfinite(best_dist) ||
                !std::isfinite(avg_angle) || !std::isfinite(mult) || !std::isfinite(season)) {
                respond_id_ok(id, false);
                return;
            }
            char nums[320]{};
            std::snprintf(nums, sizeof(nums),
                          "{\"player_id\":\"%s\",\"name\":\"%s\",\"combo\":%.0f,\"career\":%.0f,"
                          "\"best_dist\":%.3f,\"car\":\"%s\",\"avg_angle\":%.3f,\"mult\":%.3f,"
                          "\"season\":%.0f}",
                          json_escape(pid).c_str(), json_escape(name).c_str(),
                          std::clamp(combo, 0.0, 1e9), std::clamp(career, 0.0, 1e12),
                          std::clamp(best_dist, 0.0, 1e6), json_escape(car).c_str(),
                          std::clamp(avg_angle, 0.0, 180.0), std::clamp(mult, 0.0, 10.0),
                          std::clamp(season, 0.0, 1e9));
            if (!ensure_leaderboard_worker()) {
                respond_id_ok(id, false);
                return;
            }
            {
                std::lock_guard<std::mutex> lock(g_state.lb_mu);
                if (g_state.lb_posts.size() >= 16u)
                    g_state.lb_posts.pop_front();
                g_state.lb_posts.push_back(LbPost{"/v1/submit", nums});
            }
            g_state.lb_cv.notify_one();
            respond_id_ok(id, true);
            return;
        }

        if (op == "lb_withdraw") {
            std::string pid;
            if (!json_string(body, "pid", pid) || pid.empty()) {
                respond_id_ok(id, false);
                return;
            }
            if (!ensure_leaderboard_worker()) {
                respond_id_ok(id, false);
                return;
            }
            const std::string payload = "{\"player_id\":\"" + json_escape(pid) + "\"}";
            {
                std::lock_guard<std::mutex> lock(g_state.lb_mu);
                if (g_state.lb_posts.size() >= 16u)
                    g_state.lb_posts.pop_front();
                g_state.lb_posts.push_back(LbPost{"/v1/withdraw", payload});
            }
            g_state.lb_cv.notify_one();
            respond_id_ok(id, true);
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
        RpcLookup rpc_lookup{};

        if (op == "drive_layout") {
            // Wheel drive override: m = 0 restore stock, 1 AWD, 2 RWD, 3 FWD.
            double m = -1.0;
            if (!json_number(body, "m", m) || !std::isfinite(m)) {
                respond_id_ok(id, false);
                return;
            }
            const int mode = static_cast<int>(std::llround(m));
            if (mode < 0 || mode > 3 || std::fabs(m - static_cast<double>(mode)) > 0.001) {
                respond_id_ok(id, false);
                return;
            }
            const DriveOpResult drive_res = drive_set_layout(veh_ptr, static_cast<uint8_t>(mode));
            if (!drive_res.ok) {
                respond_id_ok(id, false);
                return;
            }
            const int n = std::snprintf(
                out, sizeof(out),
                "{\"id\":%llu,\"ok\":1,\"m\":%u,\"a\":%u,\"own\":%u,\"n\":%u,\"d\":%u}",
                static_cast<unsigned long long>(id), static_cast<unsigned>(drive_res.mode),
                static_cast<unsigned>(drive_res.applied ? 1u : 0u),
                static_cast<unsigned>(drive_res.own), static_cast<unsigned>(drive_res.count),
                static_cast<unsigned>(drive_res.driven));
            if (n > 0)
                send_response(out, static_cast<std::size_t>(n));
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
            if (!resolve_field_target(veh_ptr, *field, target, false, &rpc_lookup)) {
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
            if (!resolve_field_target(veh_ptr, *field, target, true, &rpc_lookup)) {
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
            const uintptr_t block = find_brake_steer_block(veh_ptr, &rpc_lookup);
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

        // One-call raw snapshot (read-only): comma-separated float lists of the
        // vehicle handling data (0..rawmax) and brake/steer block (0..brawmax).
        // Used by RE / drift-kit probes so a dump costs one RPC, not hundreds.
        if (op == "rawdump") {
            double rm = 0.0, bm = -4.0;
            if (!json_number(body, "rawmax", rm))
                rm = -4.0;
            if (!json_number(body, "brawmax", bm))
                bm = -4.0;
            if (rm > (double)kHandlingRawReadMaxOffset || bm > (double)kBrakeRawReadMaxOffset) {
                respond_id_ok(id, false);
                return;
            }
            std::string resp = "{\"id\":" + std::to_string(static_cast<unsigned long long>(id)) + ",\"ok\":1,\"raw\":\"";
            char num[32]{};
            if (rm >= 0.0) {
                const uintptr_t comp = ecs_entity_component(veh_ptr, kCompC10);
                uintptr_t handling_ptr = 0u;
                if (comp < kMinValidPtr || !read_val(comp + kC10HandlingDataOffset, handling_ptr) ||
                    handling_ptr < kMinValidPtr) {
                    respond_id_ok(id, false);
                    return;
                }
                for (uint32_t o = 0; o <= static_cast<uint32_t>(rm); o += 4u) {
                    float v = 0.0f;
                    if (read_val(handling_ptr + o, v) && std::isfinite(v))
                        std::snprintf(num, sizeof(num), "%.6g", static_cast<double>(v));
                    else
                        std::snprintf(num, sizeof(num), "nan");
                    if (o != 0u)
                        resp.push_back(',');
                    resp += num;
                }
            }
            resp += "\",\"braw\":\"";
            if (bm >= 0.0) {
                const uintptr_t block = find_brake_steer_block(veh_ptr, &rpc_lookup);
                if (block >= kMinValidPtr) {
                    for (uint32_t o = 0; o <= static_cast<uint32_t>(bm); o += 4u) {
                        float v = 0.0f;
                        if (read_val(block + o, v) && std::isfinite(v))
                            std::snprintf(num, sizeof(num), "%.6g", static_cast<double>(v));
                        else
                            std::snprintf(num, sizeof(num), "nan");
                        if (o != 0u)
                            resp.push_back(',');
                        resp += num;
                    }
                }
            }
            resp += "\"}";
            send_response(resp.c_str(), resp.size());
            return;
        }

        if (op == "get_many") {
            std::string fs;
            if (!json_string(body, "fs", fs)) {
                respond_id_ok(id, false);
                return;
            }
            std::vector<uint32_t> hashes;
            if (!parse_u32_list(fs, hashes, 48u)) {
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
                if (field && resolve_field_target(veh_ptr, *field, target, false, &rpc_lookup)) {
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
            if (!parse_u32_list(fs, hashes, 48u) || !parse_f32_list(vs_text, values, hashes.size())) {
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
                        if (resolve_field_target(veh_ptr, *field, target, true, &rpc_lookup) &&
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
            // Cheap re-assert of an active drivetrain layout (no-op otherwise).
            drive_reassert(veh_ptr);
            const uintptr_t tx = resolve_transmission(veh_ptr, &rpc_lookup);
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

        if (op == "ratio") {
            int64_t gear = -1;
            if (!json_int64(body, "g", gear) || gear < 0 || gear > 31) {
                respond_id_ok(id, false);
                return;
            }
            const uintptr_t tx = resolve_transmission(veh_ptr, &rpc_lookup);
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

// Plausible user-mode pointer: on Windows x64 user addresses stay below
// 0x0000800000000000; sentinel values such as -1 (0xFFFFFFFFFFFFFFFF) are not.
inline bool plausible_user_ptr(const void* p) noexcept
{
    const uintptr_t a = reinterpret_cast<uintptr_t>(p);
    return a >= kMinValidPtr && a < static_cast<uintptr_t>(0x0000800000000000ull);
}

// Copies an event text view with a guarded memcpy: VISE 1.2.5 can deliver an
// event view with an invalid data pointer (seen as -1); never let that reach
// std::string/memcpy unguarded (and skip the AV so VISE does not log it).
bool copy_text_view(vise_str_view_t v, std::string& out, std::size_t max_len) noexcept
{
    if (v.data == nullptr || v.len == 0u || v.len > max_len ||
        !plausible_user_ptr(v.data)) {
        return false;
    }
    try {
        out.resize(v.len);
    } catch (...) {
        return false;
    }
    MemcpyArgs args{out.data(), v.data, v.len};
    if (!guarded_memcpy(&args)) {
        out.clear();
        return false;
    }
    return true;
}

bool view_matches(vise_str_view_t v, const char* text, std::size_t len) noexcept
{
    if (v.data == nullptr || v.len != len || len > 64u || !plausible_user_ptr(v.data)) {
        return false;
    }
    char buf[64]{};
    MemcpyArgs args{buf, v.data, len};
    if (!guarded_memcpy(&args)) {
        return false;
    }
    return std::memcmp(buf, text, len) == 0;
}

void log_bad_event(const char* which) noexcept
{
    static std::atomic<uint32_t> drops{0u};
    const uint32_t n = drops.fetch_add(1u, std::memory_order_relaxed);
    if (n < 4u || (n % 600u) == 0u) {
        log_line(VISE_LOG_WARN, std::string("driftify-core: dropped event '") + which +
                                    "' with an invalid payload view (VISE event dispatch)");
    }
}

void VISE_CALL on_rpc_event(void* /*user*/, vise_str_view_t name, vise_str_view_t payload) noexcept
{
    if (!view_matches(name, kEventRequest, sizeof(kEventRequest) - 1u)) {
        return;
    }
    std::string body;
    if (!copy_text_view(payload, body, 256u * 1024u)) {
        log_bad_event(kEventRequest);
        return;
    }
    handle_rpc(body);
}

// "driftify:ui": serialized menu view-model from driftify.luau. Fire-and-forget:
// the overlay thread renders it with Direct2D; no response event is emitted.
void VISE_CALL on_ui_event(void* /*user*/, vise_str_view_t name, vise_str_view_t payload) noexcept
{
    if (!view_matches(name, kEventUi, sizeof(kEventUi) - 1u)) {
        return;
    }
    std::string body;
    if (!copy_text_view(payload, body, 512u * 1024u)) {
        log_bad_event(kEventUi);
        return;
    }
    driftify::overlay::Overlay::Instance().SetModelJson(body.c_str(), body.size());
}

// "driftify:hud": serialized driving-HUD view-model (drift meter + speedometer).
void VISE_CALL on_hud_event(void* /*user*/, vise_str_view_t name, vise_str_view_t payload) noexcept
{
    if (!view_matches(name, kEventHud, sizeof(kEventHud) - 1u)) {
        return;
    }
    std::string body;
    if (!copy_text_view(payload, body, 256u * 1024u)) {
        log_bad_event(kEventHud);
        return;
    }
    driftify::overlay::HudOverlay::Instance().SetHudJson(body.c_str(), body.size());
}

void overlay_log_callback(const char* text) noexcept
{
    if (text)
        log_line(VISE_LOG_INFO, text);
}

// ---------------------------------------------------------------------------
// Crash-site diagnostics: a vectored exception handler that logs the faulting
// instruction (module-relative) and any return addresses still on the stack
// that fall inside this module, plus the last RPC op handled. Used to locate
// an access violation that VISE logs as "unhandled exception ... [stage: ...]".
// ---------------------------------------------------------------------------
uintptr_t g_self_base = 0u;
PVOID g_crash_veh = nullptr;
std::atomic<int> g_crash_logs{0};

LONG CALLBACK crash_veh_log(PEXCEPTION_POINTERS info) noexcept
{
    if (!info || !info->ExceptionRecord || !info->ContextRecord)
        return EXCEPTION_CONTINUE_SEARCH;
    const DWORD code = info->ExceptionRecord->ExceptionCode;
    if (code != 0xC0000005u && code != 0xC0000006u && code != 0xC0000409u)
        return EXCEPTION_CONTINUE_SEARCH;
    const uintptr_t rip = reinterpret_cast<uintptr_t>(info->ExceptionRecord->ExceptionAddress);
    if (g_self_base == 0u || rip < g_self_base || rip >= g_self_base + 0x200000u)
        return EXCEPTION_CONTINUE_SEARCH;
    const int n_log = g_crash_logs.fetch_add(1, std::memory_order_relaxed);
    if (n_log >= 32)
        return EXCEPTION_CONTINUE_SEARCH;
    char msg[1024]{};
    int n = std::snprintf(msg, sizeof(msg),
                          "driftify-core CRASH code=0x%lX rip=+0x%llX fault=0x%llX last_rpc=%s#%u stack:",
                          static_cast<unsigned long>(code),
                          static_cast<unsigned long long>(rip - g_self_base),
                          static_cast<unsigned long long>(info->ExceptionRecord->ExceptionInformation[1]),
                          g_last_rpc_op, g_rpc_count.load(std::memory_order_relaxed));
    const uintptr_t sp = static_cast<uintptr_t>(info->ContextRecord->Rsp);
    int shown = 0;
    for (int i = 0; i < 160 && shown < 14 && n > 0 && n < static_cast<int>(sizeof(msg)) - 32; ++i) {
        uintptr_t v = 0u;
        MemcpyArgs a{&v, reinterpret_cast<const void*>(sp + static_cast<uintptr_t>(i) * 8u), sizeof(v)};
        if (!guarded_memcpy(&a))
            break;
        if (v >= g_self_base + 0x1000u && v < g_self_base + 0x200000u) {
            n += std::snprintf(msg + n, sizeof(msg) - static_cast<std::size_t>(n),
                               " +0x%llX", static_cast<unsigned long long>(v - g_self_base));
            ++shown;
        }
    }
    if (g_state.host && g_state.host->log) {
        g_state.host->log(g_state.host->ctx, VISE_LOG_ERROR,
                          vise_str_view_t{msg, std::char_traits<char>::length(msg)});
    }
    return EXCEPTION_CONTINUE_SEARCH;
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

    reset_update_check();
    reset_leaderboard();
    g_state.host = host;
    g_state.faulted.store(false, std::memory_order_release);
    driftify::overlay::g_log_cb = &overlay_log_callback;
    {
        HMODULE self_mod = nullptr;
        if (GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
                                   GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                               reinterpret_cast<LPCWSTR>(&crash_veh_log), &self_mod) &&
            self_mod != nullptr) {
            g_self_base = reinterpret_cast<uintptr_t>(self_mod);
        }
        if (g_self_base != 0u && g_crash_veh == nullptr) {
            g_crash_veh = AddVectoredExceptionHandler(1, &crash_veh_log);
        }
    }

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
    stop_update_check();
    stop_leaderboard();
    if (g_crash_veh != nullptr) {
        RemoveVectoredExceptionHandler(g_crash_veh);
        g_crash_veh = nullptr;
    }
    host->log(host->ctx, VISE_LOG_INFO, view_of("driftify-core shutdown"));
    g_state.host = nullptr;
    reset_update_check();
    reset_leaderboard();
}
