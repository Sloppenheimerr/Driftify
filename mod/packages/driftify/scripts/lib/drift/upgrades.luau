--!strict
-- drift/upgrades.luau - upgrade catalog and custom-tune slider definitions.
-- Loaded from driftify.luau with require("@/drift/upgrades"). Data only.

local U: any = {}

-- Each upgrade: id, label, short, tab ("drift" | "handling" | "traction"),
-- base price, description, stages 1..3 (field multiplier or special flag).
U.list = {
    -- Drift tab ---------------------------------------------------------------
    {
        id = "drift_kit",
        label = "Drift Setup Kit",
        short = "Drift Kit",
        tab = "drift",
        base = 0,
        desc = "Real Drift Setup item; T2/T3 add lightweight drift geometry (less mass, lower centre of mass, lower yaw inertia, less drag).",
        stages = {
            { drift_item = true },
            { drift_item = true, mass_mult = 0.92, drag_mult = 0.82, com_z_offset = -0.04, inertia_x_mult = 0.96, inertia_z_mult = 0.92 },
            { drift_item = true, mass_mult = 0.82, drag_mult = 0.65, com_z_offset = -0.08, inertia_x_mult = 0.90, inertia_z_mult = 0.82 },
        },
    },
    -- Handling tab ------------------------------------------------------------
    {
        id = "engine_power",
        label = "Engine Power",
        short = "Engine",
        tab = "handling",
        base = 0,
        desc = "Engine power x1.4 / 1.9 / 2.5.",
        stages = {
            { power_mult = 1.4 },
            { power_mult = 1.9 },
            { power_mult = 2.5 },
        },
    },
    -- Traction submenu (tab = "traction") --------------------------------------
    {
        id = "low_traction",
        label = "Launch Grip",
        short = "Launch Grip",
        tab = "traction",
        base = 0,
        desc = "Less wheelspin when launching from a stop (x0.50 / x0.20 / off).",
        stages = {
            { traction_loss_mult = 0.50 },
            { traction_loss_mult = 0.20 },
            { traction_loss_mult = 0.00 },
        },
    },
    {
        id = "high_traction",
        label = "High-Speed Grip",
        short = "High-Speed Grip",
        tab = "traction",
        base = 0,
        desc = "More tire grip at speed: friction + grip caps x1.40/1.56/1.75.",
        stages = {
            { grip_mult = 1.40 },
            { grip_mult = 1.5625 },
            { grip_mult = 1.75 },
        },
    },
    {
        -- id "front_grip" is taken by the Drift Settings unlock price.
        id = "front_tyre_grip",
        label = "Front Grip",
        short = "Front Grip",
        tab = "traction",
        base = 0,
        desc = "Front tyre friction + grip caps x1.20/1.45/1.75 (countersteer).",
        stages = {
            { front_grip_mult = 1.20 },
            { front_grip_mult = 1.45 },
            { front_grip_mult = 1.75 },
        },
    },
    {
        id = "rear_grip",
        label = "Rear Grip",
        short = "Rear Grip",
        tab = "traction",
        base = 0,
        desc = "Rear tyre friction + grip caps x1.20/1.45/1.75.",
        stages = {
            { rear_grip_mult = 1.20 },
            { rear_grip_mult = 1.45 },
            { rear_grip_mult = 1.75 },
        },
    },
    {
        id = "final_drive",
        label = "Take-Off Acceleration",
        short = "Take-Off",
        tab = "handling",
        base = 0,
        desc = "Shorter gears x1.15/1.30/1.50 + matching max flat speed (same top speed, harder pull).",
        stages = {
            { final_drive_mult = 1.15, max_vel_mult = 1.15 },
            { final_drive_mult = 1.30, max_vel_mult = 1.30 },
            { final_drive_mult = 1.50, max_vel_mult = 1.50 },
        },
    },
    {
        id = "top_speed",
        label = "Top Speed",
        short = "Top Speed",
        tab = "handling",
        base = 0,
        desc = "Top speed +8/16/25%; max vel x1.096/1.192/1.30.",
        stages = {
            { top_speed_pct = 8.0, max_vel_mult = 1.096 },
            { top_speed_pct = 16.0, max_vel_mult = 1.192 },
            { top_speed_pct = 25.0, max_vel_mult = 1.30 },
        },
    },
    {
        id = "brake_force",
        label = "Brake Force",
        short = "Brakes",
        tab = "handling",
        base = 0,
        desc = "Brake force x1.15/1.30/1.50 (shorter stops).",
        stages = {
            { brake_mult = 1.15 },
            { brake_mult = 1.30 },
            { brake_mult = 1.50 },
        },
    },
    {
        id = "handbrake_force",
        label = "Handbrake Force",
        short = "Handbrake",
        tab = "drift",
        base = 0,
        desc = "Handbrake force x1.25/1.60/2.00 (stronger rear lock).",
        stages = {
            { handbrake_mult = 1.25 },
            { handbrake_mult = 1.60 },
            { handbrake_mult = 2.00 },
        },
    },
    {
        id = "steering_lock",
        label = "Steering Lock",
        short = "Steer Lock",
        tab = "drift",
        base = 0,
        desc = "How far the front wheels turn (countersteer angle) x1.10/1.20/1.30; stacks on the Drift Setup raise.",
        stages = {
            { steer_mult = 1.10 },
            { steer_mult = 1.20 },
            { steer_mult = 1.30 },
        },
    },
    {
        id = "drift_suspension",
        label = "Drift Suspension",
        short = "Drift Susp",
        tab = "drift",
        base = 0,
        desc = "Lower ride height; damper damping + anti-roll x1.15/1.30/1.50 (calmer weight transfer).",
        stages = {
            { susp_mult = 1.15 },
            { susp_mult = 1.30 },
            { susp_mult = 1.50 },
        },
    },
    {
        id = "brake_bias",
        label = "Brake Bias",
        short = "Brake Bias",
        tab = "drift",
        base = 0,
        desc = "Moves braking toward the rear wheels (x0.92/0.84/0.76) so the back steps out when you brake into a turn.",
        stages = {
            { brake_bias_mult = 0.92 },
            { brake_bias_mult = 0.84 },
            { brake_bias_mult = 0.76 },
        },
    },
    {
        id = "chassis",
        label = "Reinforced Chassis",
        short = "Chassis",
        tab = "drift",
        base = 0,
        desc = "Crash deformation x0.75/0.50/0.25 (stronger body).",
        stages = {
            { deform_mult = 0.75 },
            { deform_mult = 0.50 },
            { deform_mult = 0.25 },
        },
    },
}

-- Rear Grip signed bias levels (-3..3) -> rear tyre multiplier (stock x mult).
-- Positive levels equal the Rear Grip tier stages (I/II/III = +1/+2/+3).
U.rear_grip_mult = { [-3] = 0.50, [-2] = 0.65, [-1] = 0.80, [0] = 1.00, [1] = 1.20, [2] = 1.45, [3] = 1.75 }

-- Custom-tune sliders (F6 -> Sliders). min/max is the static safety ceiling;
-- the live max per car comes from drift/sliders.luau dyn_max. key = stage
-- field the slider scales / overrides.
U.defs = {
    { id = "drift_kit", label = "Drift Kit", min = 0, max = 3, step = 1, default = 0, fmt = "%d/3", desc = "Stage: 0 stock, 1 Drift Setup item, 2 +lightweight geometry (-8% mass, lower CoM, -8% yaw inertia, less drag), 3 +full drift geometry (-18% mass, -8cm CoM, -18% yaw inertia, less drag)." },
    { id = "engine_power", label = "Engine Power", min = 0.10, max = 20.0, step = 0.05, default = 1.0, fmt = "%.2fx", key = "power_mult", desc = "Absolute engine power multiplier (stock 1.00; max 20x)." },
    { id = "low_traction", label = "Launch Wheelspin", min = 0.0, max = 1000.0, step = 0.05, default = 1.0, fmt = "%.2fx", key = "traction_loss_mult", desc = "x stock launch wheelspin: 0 = full grip, 1.00 = stock; slider top = max." },
    { id = "high_traction", label = "High-Speed Grip", min = 0.0, max = 2000.0, step = 0.05, default = 1.0, fmt = "%.2fx", key = "grip_mult", desc = "Tire grip multiplier x stock (slider top = max)." },
    { id = "front_tyre_grip", label = "Front Grip", min = 0.0, max = 2000.0, step = 0.05, default = 1.0, fmt = "%.2fx", key = "front_grip_mult", desc = "Front tyre friction + grip caps multiplier x stock (slider top = max)." },
    { id = "rear_grip", label = "Rear Grip", min = -3, max = 3, step = 1, default = 0, fmt = "%+d", key = "rear_grip_mult", desc = "Rear grip bias: -3 looser rear (x0.50), 0 stock, +3 more grip (x1.75)." },
    { id = "final_drive", label = "Take-Off Acceleration", min = 0.10, max = 50.0, step = 0.05, default = 1.0, fmt = "%.2fx", key = "final_drive_mult", desc = "Shorter gears; max flat speed matches." },
    { id = "top_speed", label = "Top Speed", min = 0, max = 100, step = 1, default = 0, fmt = "+%.0f%%", key = "top_speed_pct", desc = "Top speed gain (max +100%); max flat speed x(1 + 0.012 x %)." },
    { id = "steering_lock", label = "Steering Lock", min = 0.50, max = 10.0, step = 0.05, default = 1.0, fmt = "%.2fx", key = "steer_mult", desc = "Steering lock multiplier x stock (countersteer authority; slider top = max). Stacks on the Drift Setup raise." },
    { id = "brake_force", label = "Brake Force", min = 0.0, max = 1000.0, step = 0.05, default = 1.0, fmt = "%.2fx", key = "brake_mult", desc = "Brake force multiplier x stock (slider top = max)." },
    { id = "handbrake_force", label = "Handbrake Force", min = 0.0, max = 1000.0, step = 0.05, default = 1.0, fmt = "%.2fx", key = "handbrake_mult", desc = "Handbrake force multiplier x stock (slider top = max)." },
    { id = "drift_suspension", label = "Drift Suspension", min = 0.50, max = 10.0, step = 0.05, default = 1.0, fmt = "%.2fx", key = "susp_mult", desc = "Damper damping + anti-roll x stock; lowers ride height as it stiffens (slider top = max)." },
    { id = "brake_bias", label = "Brake Bias", min = 0.50, max = 10.0, step = 0.05, default = 1.0, fmt = "%.2fx", key = "brake_bias_mult", desc = "Front brake bias x stock: below 1.00 = more rear trail-brake rotation (slider top = max)." },
    { id = "chassis", label = "Crash Deformation", min = 0.0, max = 10.0, step = 0.05, default = 1.0, fmt = "%.2fx", key = "deform_mult", desc = "Body deformation x stock: 0 = indestructible, 1.00 = stock, 10 = flimsy." },
    { id = "drift_mass", label = "Drift Mass", min = 0.50, max = 1.50, step = 0.01, default = 1.0, fmt = "%.2fx", key = "mass_mult", desc = "Body mass (fMass) x stock (lower = lighter, nimbler; 1.00 = stock; plugin 0.3.10)." },
    { id = "drift_drag", label = "Drift Drag", min = 0.0, max = 2.0, step = 0.05, default = 1.0, fmt = "%.2fx", key = "drag_mult", desc = "Initial drag coefficient (fInitialDragCoeff) x stock (lower = keeps speed in long drifts; 1.00 = stock)." },
    { id = "drift_com_x", label = "CoM X Trim", min = -0.5, max = 0.5, step = 0.01, default = 0.0, fmt = "%+.2f m", key = "com_x_offset", desc = "Centre-of-mass lateral (X) offset added to stock." },
    { id = "drift_com_y", label = "CoM Y Trim", min = -0.5, max = 0.5, step = 0.01, default = 0.0, fmt = "%+.2f m", key = "com_y_offset", desc = "Centre-of-mass longitudinal (Y) offset added to stock." },
    { id = "drift_com_z", label = "CoM Height Trim", min = -0.25, max = 0.25, step = 0.01, default = 0.0, fmt = "%+.2f m", key = "com_z_offset", desc = "Centre-of-mass height (Z) offset added on top of the Drift Kit (negative lowers the CoM)." },
    { id = "drift_inertia_x", label = "Inertia X", min = 0.30, max = 2.0, step = 0.02, default = 1.0, fmt = "%.2fx", key = "inertia_x_mult", desc = "InertiaMultiplier X x stock (also mirrors to W; 1.00 = stock)." },
    { id = "drift_inertia_y", label = "Inertia Y", min = 0.30, max = 2.0, step = 0.02, default = 1.0, fmt = "%.2fx", key = "inertia_y_mult", desc = "InertiaMultiplier Y (pitch) x stock (1.00 = stock)." },
    { id = "drift_inertia_z", label = "Yaw Inertia", min = 0.30, max = 2.0, step = 0.02, default = 1.0, fmt = "%.2fx", key = "inertia_z_mult", desc = "InertiaMultiplier Z (yaw) x stock (lower = rotates more easily, higher = more stable; 1.00 = stock)." },
    { id = "drift_downforce", label = "Downforce Modifier", min = -5.0, max = 5.0, step = 0.1, default = 0.0, fmt = "%+.1f", key = "downforce_offset", desc = "Aero DownforceModifier (0x42673D59 +0x30) added to stock (0 = stock; plugin 0.3.10)." },
}

return U
