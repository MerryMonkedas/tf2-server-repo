// =========================================================================
// Living BigCity VScript Prototype (scripts/vscripts/sandbox_maps/pk_bigcity_tf.nut)
// Features: Rooftop Wind Updrafts + Rooftop Ziplines (100% Stock TF2 Assets)
// Loaded automatically by sandbox_mapscripts.smx (reload live with !msreload)
// =========================================================================

// Clean up any previous controller/entities if reloaded live via !msreload
for (local old = null; old = Entities.FindByName(old, "ms_*"); )
{
    if (old.IsValid())
        old.Destroy();
}

const MODEL_PAD   = "models/props_gameplay/cap_point_base.mdl";
const SPRITE_BEAM = "materials/sprites/laserbeam.vmt";
const SND_UPDRAFT = "weapons/bumper_car_jump.wav";
const SND_ZIP_ON  = "buttons/lever7.wav";
const SND_ZIP_END = "buttons/button14.wav";

PrecacheModel(MODEL_PAD);
PrecacheModel(SPRITE_BEAM);
PrecacheSound(SND_UPDRAFT);
PrecacheSound(SND_ZIP_ON);
PrecacheSound(SND_ZIP_END);

// =========================================================================
// Helper: Snap any X/Y point onto the real map floor using TraceLine
// =========================================================================
function MS_SnapToFloor(origin, maxDrop = 2400.0)
{
    local start = Vector(origin.x, origin.y, origin.z + 128.0);
    local end   = Vector(origin.x, origin.y, origin.z - maxDrop);
    local tr = { start = start, end = end, mask = Constants.FContents.CONTENTS_SOLID };
    TraceLineEx(tr);
    if (tr.hit)
        return tr.pos;
    return origin;
}

// Determine map base anchor from the first teamspawn so this works regardless of BigCity port Z-offset!
local baseOrigin = Vector(0, 0, 0);
local sp = Entities.FindByClassname(null, "info_player_teamspawn");
if (sp != null && sp.IsValid())
{
    baseOrigin = MS_SnapToFloor(sp.GetOrigin(), 512.0);
}

// =========================================================================
// 1. Configurable Wind Updrafts & Ziplines
//    (Stand anywhere in-game and type !mspos to copy exact Vector(x, y, z)!)
// =========================================================================
::MS_UPDRAFTS <- [
    // 4 street-to-rooftop wind updraft vents around the main BigCity spawn plaza
    {
        name   = "North Plaza Updraft",
        pos    = MS_SnapToFloor(baseOrigin + Vector(320, 0, 64)),
        radius = 96.0,
        boostZ = 1150.0,
        height = 520.0
    },
    {
        name   = "South Plaza Updraft",
        pos    = MS_SnapToFloor(baseOrigin + Vector(-320, 0, 64)),
        radius = 96.0,
        boostZ = 1150.0,
        height = 520.0
    },
    {
        name   = "East Plaza Updraft",
        pos    = MS_SnapToFloor(baseOrigin + Vector(0, 380, 64)),
        radius = 96.0,
        boostZ = 1250.0,
        height = 580.0
    },
    {
        name   = "West Plaza Updraft",
        pos    = MS_SnapToFloor(baseOrigin + Vector(0, -380, 64)),
        radius = 96.0,
        boostZ = 1250.0,
        height = 580.0
    }
];

::MS_ZIPLINES <- [
    // Exact BigCity rooftop ziplines (natural steel cables via move_rope/keyframe_rope)
    {
        name  = "Rooftop Zipline 1",
        start = Vector(740.3, 1517.4, -9311.9),
        end   = Vector(2002.1, 1814.4, -8799.9),
        speed = 820.0
    },
    {
        name  = "Rooftop Zipline 2",
        start = Vector(2986.6, 1307.3, -8799.9),
        end   = Vector(3881.2, 867.8, -8703.9),
        speed = 820.0
    },
    {
        name  = "Rooftop Zipline 3",
        start = Vector(3870.4, -3561.6, -9487.9),
        end   = Vector(2727.1, -3847.0, -8799.9),
        speed = 860.0
    }
];

// =========================================================================
// 2. Spawn Visual Pads & Beams (all targetnames prefixed with "ms_" for Dim #1 isolation)
// =========================================================================
function MS_SpawnPad(pos, r, g, b, scale)
{
    local pad = SpawnEntityFromTable("prop_dynamic", {
        targetname = "ms_pad",
        model      = MODEL_PAD,
        origin     = pos,
        solid      = 0,
        modelscale = scale
    });
    if (pad != null && pad.IsValid())
    {
        EntFireByHandle(pad, "Color", format("%d %d %d", r, g, b), 0.0, null, null);
    }
    return pad;
}

function MS_SpawnBeam(startPos, endPos, colorStr, width, noise)
{
    local id = UniqueString("ms_pt_");
    local tA = SpawnEntityFromTable("info_target", { targetname = id + "_a", origin = startPos });
    local tB = SpawnEntityFromTable("info_target", { targetname = id + "_b", origin = endPos });

    local beam = SpawnEntityFromTable("env_beam", {
        targetname     = "ms_beam",
        origin         = startPos,
        LightningStart = id + "_a",
        LightningEnd   = id + "_b",
        texture        = SPRITE_BEAM,
        rendercolor    = colorStr,
        renderamt      = 210,
        BoltWidth      = width,
        NoiseAmplitude = noise,
        life           = 0,
        spawnflags     = 1 // Start On
    });
    return beam;
}

function MS_SpawnCable(startPos, endPos)
{
    local id = UniqueString("ms_rope_");
    local endNode = SpawnEntityFromTable("keyframe_rope", {
        targetname   = id + "_end",
        origin       = endPos,
        RopeMaterial = "cable/cable.vmt",
        Width        = 2.5,
        Slack        = 18,
        Subdiv       = 2
    });
    local startNode = SpawnEntityFromTable("move_rope", {
        targetname   = id + "_start",
        origin       = startPos,
        NextKey      = id + "_end",
        RopeMaterial = "cable/cable.vmt",
        Width        = 2.5,
        Slack        = 18,
        Subdiv       = 2
    });
    return startNode;
}

// Build Updraft Visuals
foreach (u in ::MS_UPDRAFTS)
{
    MS_SpawnPad(u.pos, 80, 225, 255, 0.70);
    MS_SpawnBeam(u.pos + Vector(0, 0, 8), u.pos + Vector(0, 0, u.height), "80 225 255", 10.0, 4.0);
}

// Build Zipline Visuals (industrial steel anchor pads + natural dark steel cable)
foreach (z in ::MS_ZIPLINES)
{
    MS_SpawnPad(z.start, 175, 185, 195, 0.45);
    MS_SpawnPad(z.end,   175, 185, 195, 0.45);
    MS_SpawnCable(z.start + Vector(0, 0, 72), z.end + Vector(0, 0, 72));
}

// =========================================================================
// 3. C++-Speed VScript Controller Think (Updraft Launch + Zipline Riding)
// =========================================================================
::MS_ZipState <- {}; // player entindex -> { zipIdx, progress, dir, cooldown }
::MS_UpdraftCD <- {}; // player entindex -> nextTime

local ctrl = SpawnEntityFromTable("info_target", {
    targetname = "ms_bigcity_ctrl",
    origin     = baseOrigin
});

if (ctrl != null && ctrl.IsValid())
{
    ctrl.ValidateScriptScope();
    local scope = ctrl.GetScriptScope();

    scope.BigCityThink <- function()
    {
        local now = Time();

        for (local p = null; p = Entities.FindByClassname(p, "player"); )
        {
            if (!p.IsValid() || !p.IsAlive())
                continue;

            local pid = p.entindex();
            local pPos = p.GetOrigin();
            local btns = NetProps.GetPropInt(p, "m_nButtons");

            // --- A. Active Zipline Rider ---
            if (pid in ::MS_ZipState)
            {
                local st = ::MS_ZipState[pid];
                local z = ::MS_ZIPLINES[st.zipIdx];

                // Jump (SPACE) dismounts mid-zip with full forward momentum!
                if ((btns & Constants.FButtons.IN_JUMP) && now > st.mountTime + 0.35)
                {
                    local v = (z.end - z.start);
                    v.Norm();
                    v = v * (z.speed * st.dir);
                    v.z += 280.0;
                    p.SetAbsVelocity(v);
                    p.EmitSound(SND_ZIP_END);
                    delete ::MS_ZipState[pid];
                    ::MS_UpdraftCD[pid] <- now + 0.6;
                    continue;
                }

                local totalDist = (z.end - z.start).Length();
                if (totalDist < 1.0) totalDist = 1.0;

                local step = (z.speed * 0.03) / totalDist;
                st.progress += step * st.dir;

                if (st.progress >= 1.0 || st.progress <= 0.0)
                {
                    local endPt = (st.dir > 0) ? z.end : z.start;
                    p.SetAbsOrigin(endPt + Vector(0, 0, 16));
                    p.SetAbsVelocity(Vector(0, 0, 180));
                    p.EmitSound(SND_ZIP_END);
                    delete ::MS_ZipState[pid];
                    ::MS_UpdraftCD[pid] <- now + 0.75;
                    continue;
                }

                local curPt = z.start + ((z.end - z.start) * st.progress);
                p.SetAbsOrigin(curPt);
                p.SetAbsVelocity(Vector(0, 0, 0));
                continue;
            }

            // --- B. Check Zipline Entry (walk into either gold pad or press E near it) ---
            local cdUntil = (pid in ::MS_UpdraftCD) ? ::MS_UpdraftCD[pid] : 0.0;
            if (now >= cdUntil)
            {
                local mounted = false;
                for (local zi = 0; zi < ::MS_ZIPLINES.len(); zi++)
                {
                    local z = ::MS_ZIPLINES[zi];
                    local dStart = (pPos - z.start).Length();
                    local dEnd   = (pPos - z.end).Length();

                    if (dStart <= 72.0)
                    {
                        ::MS_ZipState[pid] <- { zipIdx = zi, progress = 0.02, dir = 1, mountTime = now };
                        p.EmitSound(SND_ZIP_ON);
                        mounted = true;
                        break;
                    }
                    else if (dEnd <= 72.0)
                    {
                        ::MS_ZipState[pid] <- { zipIdx = zi, progress = 0.98, dir = -1, mountTime = now };
                        p.EmitSound(SND_ZIP_ON);
                        mounted = true;
                        break;
                    }
                }
                if (mounted)
                    continue;
            }

            // --- C. Check Rooftop Wind Updrafts ---
            if (now >= cdUntil)
            {
                foreach (u in ::MS_UPDRAFTS)
                {
                    local dx = pPos.x - u.pos.x;
                    local dy = pPos.y - u.pos.y;
                    local dz = pPos.z - u.pos.z;

                    if ((dx * dx + dy * dy) <= (u.radius * u.radius) && dz >= -24.0 && dz <= u.height)
                    {
                        local vel = p.GetAbsVelocity();
                        if (vel.z < u.boostZ)
                        {
                            vel.z = u.boostZ;
                            p.SetAbsVelocity(vel);
                            p.EmitSound(SND_UPDRAFT);
                            ::MS_UpdraftCD[pid] <- now + 0.45;
                        }
                        break;
                    }
                }
            }
        }

        return 0.03; // ~33 Hz smooth VScript think
    };

    AddThinkToEnt(ctrl, "BigCityThink");
}
