--!strict
-- drift/fields.luau - handling field lists for stock capture, hashes, stats and grips.
local F: any = {}

-- Handling fields driven by upgrades (stock values are captured per specific
-- car on first visit so reset/stock restores that exact car's original values).
-- NOTE: fGravity is never written; it is read-only in Car stats.
F.GRIP_SETS = {
    friction = { "fTyreFrictionFront", "fTyreFrictionRear" },
    caps = {
        "fTyreGripFrontPeak", "fTyreGripFrontSlide", "fTyreGripFrontCurve",
        "fTyreGripRearPeak", "fTyreGripRearSlide", "fTyreGripRearCurve",
    },
    all = {
        "fTyreFrictionFront", "fTyreFrictionRear",
        "fTyreGripFrontPeak", "fTyreGripFrontSlide", "fTyreGripFrontCurve",
        "fTyreGripRearPeak", "fTyreGripRearSlide", "fTyreGripRearCurve",
    },
    defaults = {
        fTyreFrictionFront = 0.50, fTyreFrictionRear = 0.55,
        fTyreGripFrontPeak = 0.38, fTyreGripFrontSlide = 0.30, fTyreGripFrontCurve = 0.30,
        fTyreGripRearPeak = 0.38, fTyreGripRearSlide = 0.30, fTyreGripRearCurve = 0.30,
    },
    front_min = 0.0,
    front_max = 1.0,
}

F.APPLIED_FIELDS = {
    "fInitialDriveMaxFlatVel",
    "fCheatPowerIncrease",
    "fTopSpeedModifierPct",
    "fLowSpeedTractionLossMult",
    "fTractionBias",
    "fDriveBiasFront",
    "fFinalDriveRatio",
    "fSteeringLock",
    "fBrakeForce",
    "fBrakeBias",
    "fHandBrakeForce",
    "fDeformationScale",
    "fSuspensionCompDamp",
    "fSuspensionReboundDamp",
    "fSuspensionRaise",
    "fAntiRollBarForce",
    "fTyreFrictionFront",
    "fTyreFrictionRear",
    "fTyreGripFrontPeak",
    "fTyreGripFrontSlide",
    "fTyreGripFrontCurve",
    "fTyreGripRearPeak",
    "fTyreGripRearSlide",
    "fTyreGripRearCurve",
}

F.FIELD_NAMES = {
    "fGravity",
    "fInitialDriveMaxFlatVel",
    "fCheatPowerIncrease",
    "fTopSpeedModifierPct",
    "fLowSpeedTractionLossMult",
    "fTractionBias",
    "fDriveBiasFront",
    "fFinalDriveRatio",
    "fSteeringLock",
    "fTyreFrictionFront",
    "fTyreFrictionRear",
    "fTyreGripFrontPeak",
    "fTyreGripFrontSlide",
    "fTyreGripFrontCurve",
    "fTyreGripRearPeak",
    "fTyreGripRearSlide",
    "fTyreGripRearCurve",
    "fMaxSpeedScale",
    "fDeformationScale",
    "fBrakeForce",
    "fBrakeBias",
    "fHandBrakeForce",
    "fSuspensionCompDamp",
    "fSuspensionReboundDamp",
    "fSuspensionRaise",
    "fAntiRollBarForce",
    "fCustomSpeedMult0",
    "fNitrousLevel",
}

F.STATS_FIELDS = {
    { "fGravity", "Gravity" },
    { "fInitialDriveMaxFlatVel", "Max flat vel" },
    { "fCheatPowerIncrease", "Power mult" },
    { "fTopSpeedModifierPct", "Top speed %" },
    { "fDriveBiasFront", "Drive bias" },
    { "fSteeringLock", "Steer lock" },
    { "fLowSpeedTractionLossMult", "Low-speed trac" },
    { "fBrakeBias", "Brake bias" },
    { "fSuspensionRaise", "Susp raise" },
    { "fSuspensionCompDamp", "Susp comp" },
    { "fSuspensionReboundDamp", "Susp rebound" },
    { "fAntiRollBarForce", "Anti-roll" },
}

return F
