--!strict
-- drift/summary.luau - one-line profile summary for the APPLY log.
local S: any = {}

S.of = function(profile: any): string
    return string.format(
        "power=%.2fx speed%%=%.0f maxvel=%.1f trac=%.1f tbias=%.3f bias=%.2f drive=%.2f brake=%.2f hb=%.2f deform=%.2f tire=x%.2f front=x%.2f rear=x%.2f mass=%.1f drag=%.6f comz=%.3f inerz=%.3f grip=%s kit=%s",
        profile.power, profile.top_speed_pct, profile.max_flat_vel,
        profile.low_speed_traction, profile.traction_bias, profile.drive_bias, profile.final_drive,
        profile.brake_force, profile.handbrake_force, profile.deform_scale,
        profile.grip_mult or 1.0, profile.front_grip_mult or 1.0, profile.rear_grip_mult or 1.0,
        profile.mass or 1500.0, profile.drag_coeff or 0.0, profile.com_z or 0.0, profile.inertia_z or 1.0,
        tostring(profile.reduce_grip), tostring(profile.drift_item)
    )
end

return S
