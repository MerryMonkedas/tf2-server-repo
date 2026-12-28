// =========================================================================
// Living BigCity VScript (scripts/vscripts/sandbox_maps/pk_bigcity_tf.nut)
// Grounded to real pk_bigcity_tf.bsp geometry & rooftop coordinates!
// Features:
//   - 8 Connected Rooftop Ziplines (100% Stock TF2 Poles, Hooks & Cables)
//   - 6 Street-to-Rooftop Industrial Wind Updraft Fans
//   - Dynamic Environment & Skyscraper Lightning Events (Plaza Console + !mstest)
//   - 4 Autonomous Raycast Patrol Drones (Zero-Navmesh Steering AI)
//   - 6 Map-Aware Floating Shootable Pinatas
// Loaded automatically by sandbox_mapscripts.smx (reload live with !msreload)
// =========================================================================

// Cleanly release any active flyby cameras before destroying entities on !msreload
if ("MS_FlybyState" in getroottable())
{
    foreach (pid, st in ::MS_FlybyState)
    {
        local p = EntIndexToHScript(pid);
        if (st != null && st.camEnt != null && st.camEnt.IsValid() && p != null && p.IsValid())
            EntFireByHandle(st.camEnt, "Disable", "", 0.0, p, p);
    }
}

// Clean up any previous controller/entities if reloaded live via !msreload
for (local old = null; old = Entities.FindByName(old, "ms_*"); )
{
    if (old.IsValid())
        old.Destroy();
}

const MODEL_FAN     = "models/props_island/island_industrial_fan.mdl";
const MODEL_POLE    = "models/props_gameplay/security_fence_pole01.mdl";
const MODEL_HOOK    = "models/props_mining/cranehook001.mdl";
const MODEL_DRONE   = "models/props_teaser/saucer.mdl";
const MODEL_PINATA  = "models/items/gift_festive.mdl";
const MODEL_CONSOLE = "models/props_spytech/control_room_console01.mdl";
const MODEL_BUTTON  = "models/props_powerhouse/emergency_launch_button.mdl";
const MODEL_SKYDOME = "models/props_skybox/skybox_dome.mdl";
const MODEL_CANNON  = "models/workshop/player/items/demo/taunt_drunk_manns_cannon/taunt_drunk_manns_cannon.mdl";
const MODEL_CAMERA  = "models/props_spytech/security_camera.mdl";
const SPRITE_BEAM   = "materials/sprites/laserbeam.vmt";
const SND_UPDRAFT   = "weapons/bumper_car_jump.wav";
const SND_ZIP_ON    = "buttons/lever7.wav";
const SND_ZIP_END   = "buttons/button14.wav";
const SND_THUNDER   = "ambient/explosions/explode_4.wav";
const SND_ZAP       = "ambient/energy/zap1.wav";
const SND_BLIP      = "buttons/blip1.wav";
const SND_HIT       = "weapons/bumper_car_hit_ball.wav";
const SND_LOOT      = "items/spawn_item.wav";

PrecacheModel(MODEL_FAN);
PrecacheModel(MODEL_POLE);
PrecacheModel(MODEL_HOOK);
PrecacheModel(MODEL_DRONE);
PrecacheModel(MODEL_PINATA);
PrecacheModel(MODEL_CONSOLE);
PrecacheModel(MODEL_BUTTON);
PrecacheModel(MODEL_SKYDOME);
PrecacheModel(MODEL_CANNON);
PrecacheModel(MODEL_CAMERA);
PrecacheModel(SPRITE_BEAM);
PrecacheSound(SND_UPDRAFT);
PrecacheSound(SND_ZIP_ON);
PrecacheSound(SND_ZIP_END);
PrecacheSound(SND_THUNDER);
PrecacheSound(SND_ZAP);
PrecacheSound(SND_BLIP);
PrecacheSound(SND_HIT);
PrecacheSound(SND_LOOT);
PrecacheEntityFromTable({ classname = "info_particle_system", effect_name = "env_rain_001" });
PrecacheEntityFromTable({ classname = "info_particle_system", effect_name = "env_rain_002_256" });

// =========================================================================
// Helper: Snap any X/Y point onto the real map floor/rooftop using TraceLine
// =========================================================================
::MS_SnapToFloor <- function(origin, maxDrop = 6000.0)
{
    local start = Vector(origin.x, origin.y, origin.z + 128.0);
    local end   = Vector(origin.x, origin.y, origin.z - maxDrop);
    local tr = { start = start, end = end, mask = Constants.FContents.CONTENTS_SOLID };
    TraceLineEx(tr);
    if (tr.hit)
        return tr.pos;
    return origin;
}

// Key BigCity landmarks verified from pk_bigcity_tf.bsp
// (North Spawn rooftop platform is Z = -9344; main street level is Z = -11136!)
local weatherConsolePos = Vector(-829.3, -6566.9, 448.0);
local plazaCenter       = MS_SnapToFloor(Vector(1100.0, -1400.0, -9200.0), 4000.0);

::MS_PlazaCenter <- plazaCenter;

// Tallest BigCity skyscrapers (used as dramatic lightning rod targets during storms)
::MS_SKYSCRAPERS <- [
    Vector(-5312.0, -9760.0, -4288.0), // Tallest Red Tower (R20)
    Vector(-3200.0, -12096.0, -5312.0), // South Red Tower (R12)
    Vector(4800.0,  -7520.0, -5632.0), // East Red Skyscraper (R17)
    Vector(-7680.0, -7056.0, -5760.0), // West Downtown Tower (R09)
    Vector(-5312.0, -4864.0, -6336.0), // Mid-West Tower (R22)
    Vector(224.0,   -12008.0, -6640.0), // South-Central Tower (R06)
    Vector(4800.0,  -4672.0, -7552.0), // East Mid-Rise (R10)
    Vector(-12352.0, -5568.0, -7040.0)  // Far-West Tower (R00)
];

// =========================================================================
// 1. BSP-Aligned Street-to-Rooftop Wind Updrafts & Rooftop Ziplines
// =========================================================================
::MS_UPDRAFTS <- [
    {
        name   = "North Spawn Plaza Updraft",
        pos    = MS_SnapToFloor(Vector(-192.0, 2500.0, -9200.0), 4000.0),
        radius = 104.0,
        boostZ = 1550.0,
        height = 1100.0
    },
    {
        name   = "NE Plaza -> R16 Roof Updraft",
        pos    = MS_SnapToFloor(Vector(1650.0, 1550.0, -9200.0), 4000.0),
        radius = 104.0,
        boostZ = 1650.0,
        height = 1400.0
    },
    {
        name   = "East Blvd -> R02 Roof Updraft",
        pos    = MS_SnapToFloor(Vector(3420.0, 0.0, -9200.0), 4000.0),
        radius = 104.0,
        boostZ = 1750.0,
        height = 1500.0
    },
    {
        name   = "South Spawn -> R08 Roof Updraft",
        pos    = MS_SnapToFloor(Vector(-560.0, -3720.0, -9200.0), 4000.0),
        radius = 104.0,
        boostZ = 1750.0,
        height = 1500.0
    },
    {
        name   = "Mid-West -> R22 Skyscraper Updraft",
        pos    = MS_SnapToFloor(Vector(-4280.0, -4860.0, -9200.0), 4000.0),
        radius = 112.0,
        boostZ = 2100.0,
        height = 2200.0
    },
    {
        name   = "East Tower -> R10 Roof Updraft",
        pos    = MS_SnapToFloor(Vector(3420.0, -4670.0, -9200.0), 4000.0),
        radius = 112.0,
        boostZ = 1950.0,
        height = 1900.0
    }
];

::MS_ZIPLINES <- [
    // 1-3: Original user-placed BigCity rooftop ziplines
    {
        name  = "North Spawn -> R16 West",
        start = Vector(740.3, 1517.4, -9311.9),
        end   = Vector(2002.1, 1814.4, -8799.9),
        speed = 820.0
    },
    {
        name  = "R16 East -> R02 NW",
        start = Vector(2986.6, 1307.3, -8799.9),
        end   = Vector(3881.2, 867.8, -8703.9),
        speed = 820.0
    },
    {
        name  = "SE Alley -> R18 NE",
        start = Vector(3870.4, -3561.6, -9487.9),
        end   = Vector(2727.1, -3847.0, -8799.9),
        speed = 860.0
    },
    // 4-8: BSP-aligned skyline extensions forming a connected rooftop network
    {
        name  = "R18 West -> R08 East",
        start = MS_SnapToFloor(Vector(1560.0, -4450.0, -8760.0), 300.0),
        end   = MS_SnapToFloor(Vector(1260.0, -4550.0, -8240.0), 300.0),
        speed = 800.0
    },
    {
        name  = "R18 SE -> R10 West",
        start = MS_SnapToFloor(Vector(2650.0, -4600.0, -8760.0), 300.0),
        end   = MS_SnapToFloor(Vector(3890.0, -4650.0, -7480.0), 300.0),
        speed = 920.0
    },
    {
        name  = "R10 South -> R17 Skyscraper",
        start = MS_SnapToFloor(Vector(4800.0, -5210.0, -7480.0), 300.0),
        end   = MS_SnapToFloor(Vector(4800.0, -6440.0, -5560.0), 300.0),
        speed = 980.0
    },
    {
        name  = "R22 SW -> R09 Downtown Tower",
        start = MS_SnapToFloor(Vector(-5850.0, -5340.0, -6260.0), 300.0),
        end   = MS_SnapToFloor(Vector(-7020.0, -6380.0, -5680.0), 300.0),
        speed = 940.0
    },
    {
        name  = "R09 SE -> R20 Tallest Tower Summit",
        start = MS_SnapToFloor(Vector(-7020.0, -7740.0, -5680.0), 300.0),
        end   = MS_SnapToFloor(Vector(-5920.0, -9240.0, -4200.0), 300.0),
        speed = 1040.0
    }
];

// =========================================================================
// 2. Spawn Visual Fans, Zipline Pylons & Steel Cables (prefixed "ms_" for Dim #1)
// =========================================================================
::MS_SpawnUpdraftFan <- function(pos)
{
    local fan = SpawnEntityFromTable("prop_dynamic", {
        targetname = "ms_fan",
        model      = MODEL_FAN,
        origin     = pos + Vector(0, 0, 10),
        angles     = QAngle(-90, 0, 0),
        solid      = 0,
        modelscale = 0.75
    });
    return fan;
}

::MS_SpawnZiplinePylon <- function(pos)
{
    SpawnEntityFromTable("prop_dynamic", {
        targetname = "ms_zip_pole",
        model      = MODEL_POLE,
        origin     = pos,
        solid      = 0,
        modelscale = 1.0
    });

    SpawnEntityFromTable("prop_dynamic", {
        targetname = "ms_zip_hook",
        model      = MODEL_HOOK,
        origin     = pos + Vector(0, 0, 114),
        solid      = 0,
        modelscale = 0.45
    });
}

::MS_SpawnBeam <- function(startPos, endPos, colorStr, width, noise)
{
    local id = UniqueString("ms_pt_");
    SpawnEntityFromTable("info_target", { targetname = id + "_a", origin = startPos });
    SpawnEntityFromTable("info_target", { targetname = id + "_b", origin = endPos });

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
        spawnflags     = 1
    });
    return beam;
}

::MS_SpawnCable <- function(startPos, endPos)
{
    return MS_SpawnBeam(startPos, endPos, "55 62 70", 2.4, 0.0);
}

foreach (u in ::MS_UPDRAFTS)
{
    MS_SpawnUpdraftFan(u.pos);
    MS_SpawnBeam(u.pos + Vector(0, 0, 16), u.pos + Vector(0, 0, u.height), "150 225 255", 6.0, 2.5);
}

foreach (z in ::MS_ZIPLINES)
{
    MS_SpawnZiplinePylon(z.start);
    MS_SpawnZiplinePylon(z.end);
    MS_SpawnCable(z.start + Vector(0, 0, 108), z.end + Vector(0, 0, 108));
}

// =========================================================================
// 3. Dynamic Environment & Skyscraper World Events
//    - North Spawn Plaza Console (press E) or !mstest env / strike / auto / envreset
// =========================================================================
::MS_ENV_MOODS <- [
    { name = "Clear Day",     fogOn = false, color = "200 220 245", r = 200, g = 220, b = 245, start = 1800, end = 9500, density = 0.25, farz = -1, skyStart = 10000.0, skyEnd = 15000.0, expMin = "0.5",  expMax = "2.0",  lightColor = "255 245 220", lightBright = 0, rain = false },
    { name = "Golden Sunset", fogOn = true,  color = "235 125 60",  r = 235, g = 125, b = 60,  start = 700,  end = 4800, density = 0.85, farz = -1, skyStart = 0.0,     skyEnd = 220.0,   expMin = "0.35", expMax = "0.85", lightColor = "255 140 60",  lightBright = 5, rain = false },
    { name = "Thunder Storm", fogOn = true,  color = "38 46 62",    r = 38,  g = 46,  b = 62,  start = 320,  end = 3200, density = 0.92, farz = -1, skyStart = 0.0,     skyEnd = 160.0,   expMin = "0.14", expMax = "0.34", lightColor = "140 175 255", lightBright = 3, rain = true  },
    { name = "Neon Midnight", fogOn = true,  color = "14 16 44",    r = 14,  g = 16,  b = 44,  start = 280,  end = 2800, density = 0.94, farz = -1, skyStart = 0.0,     skyEnd = 140.0,   expMin = "0.06", expMax = "0.18", lightColor = "0 230 255",   lightBright = 6, rain = false }
];

::MS_EnvState <- {
    moodIdx        = 0,
    autoCycle      = false,
    nextCycleTime  = 0.0,
    nextStrikeTime = 0.0,
    fogEnt         = null,
    toneEnt        = null,
    lightEnt       = null,
    skyDomeEnts    = [],
    rainEnts       = {}, // player entindex -> info_particle_system
    consolePos     = weatherConsolePos,
    lastUseTime    = 0.0
};

SpawnEntityFromTable("prop_dynamic", {
    targetname = "ms_env_console",
    model      = MODEL_CONSOLE,
    origin     = ::MS_EnvState.consolePos,
    angles     = QAngle(0, 90, 0),
    solid      = 6
});
SpawnEntityFromTable("prop_dynamic", {
    targetname = "ms_env_button",
    model      = MODEL_BUTTON,
    origin     = ::MS_EnvState.consolePos + Vector(0, 0, 44),
    angles     = QAngle(0, 90, 0),
    solid      = 0,
    modelscale = 0.85
});

::MS_EnvState.fogEnt = SpawnEntityFromTable("env_fog_controller", {
    targetname    = "ms_env_fog",
    origin        = plazaCenter + Vector(0, 0, 128),
    fogenable     = 0,
    fogcolor      = "200 220 245",
    fogstart      = 1800,
    fogend        = 9500,
    fogmaxdensity = 0.25,
    farz          = -1
});

// Reuse map's env_tonemap_controller if present, or spawn one to darken HDR floors/walls live!
local existingTone = Entities.FindByClassname(null, "env_tonemap_controller");
if (existingTone != null && existingTone.IsValid())
{
    ::MS_EnvState.toneEnt = existingTone;
}
else
{
    ::MS_EnvState.toneEnt = SpawnEntityFromTable("env_tonemap_controller", {
        targetname = "ms_env_tonemap",
        origin     = plazaCenter + Vector(0, 0, 128)
    });
}

::MS_EnvState.lightEnt = SpawnEntityFromTable("light_dynamic", {
    targetname       = "ms_env_light",
    origin           = ::MS_EnvState.consolePos + Vector(0, 0, 160),
    _light           = "0 230 255 200",
    distance         = 900,
    brightness       = 0,
    spotlight_radius = 0
});

::MS_Broadcast <- function(msg)
{
    ClientPrint(null, 3, "\x0755DDFF[BigCity VScript]\x01 " + msg);
}

::MS_ClearRain <- function()
{
    foreach (pid, ent in ::MS_EnvState.rainEnts)
    {
        if (ent != null && ent.IsValid())
            ent.Destroy();
    }
    ::MS_EnvState.rainEnts.clear();
}

::MS_UpdateRain <- function()
{
    local m = ::MS_ENV_MOODS[::MS_EnvState.moodIdx];
    if (!m.rain)
    {
        if (::MS_EnvState.rainEnts.len() > 0)
            MS_ClearRain();
        return;
    }

    for (local p = null; p = Entities.FindByClassname(p, "player"); )
    {
        if (!p.IsValid() || !p.IsAlive())
            continue;
        local pid = p.entindex();
        local rainPos = p.GetOrigin() + Vector(0, 0, 260);

        if (!(pid in ::MS_EnvState.rainEnts) || ::MS_EnvState.rainEnts[pid] == null || !::MS_EnvState.rainEnts[pid].IsValid())
        {
            local rain = SpawnEntityFromTable("info_particle_system", {
                targetname   = "ms_rain",
                effect_name  = "env_rain_002_256",
                origin       = rainPos,
                start_active = 1
            });
            if (rain != null && rain.IsValid())
            {
                EntFireByHandle(rain, "Start", "", 0.0, null, null);
                ::MS_EnvState.rainEnts[pid] <- rain;
            }
        }
        else
        {
            ::MS_EnvState.rainEnts[pid].SetAbsOrigin(rainPos);
        }
    }
}

::MS_ApplyFogToPlayers <- function(enableFog)
{
    local m = ::MS_ENV_MOODS[::MS_EnvState.moodIdx];
    local packedColor = (m.r & 255) | ((m.g & 255) << 8) | ((m.b & 255) << 16);

    // Update BigCity's actual sky_camera entity so 3D skybox buildings match the weather fog!
    local skyCam = Entities.FindByClassname(null, "sky_camera");
    if (skyCam != null && skyCam.IsValid())
    {
        if (enableFog)
        {
            NetProps.SetPropInt(skyCam, "m_skyboxData.fog.enable", 1);
            NetProps.SetPropInt(skyCam, "m_skyboxData.fog.colorPrimary", packedColor);
            NetProps.SetPropInt(skyCam, "m_skyboxData.fog.colorSecondary", packedColor);
            NetProps.SetPropFloat(skyCam, "m_skyboxData.fog.start", m.skyStart);
            NetProps.SetPropFloat(skyCam, "m_skyboxData.fog.end", m.skyEnd);
            NetProps.SetPropFloat(skyCam, "m_skyboxData.fog.maxdensity", 1.0);
        }
        else
        {
            local defCol = (185) | (175 << 8) | (145 << 16);
            NetProps.SetPropInt(skyCam, "m_skyboxData.fog.enable", 1);
            NetProps.SetPropInt(skyCam, "m_skyboxData.fog.colorPrimary", defCol);
            NetProps.SetPropInt(skyCam, "m_skyboxData.fog.colorSecondary", defCol);
            NetProps.SetPropFloat(skyCam, "m_skyboxData.fog.start", 10000.0);
            NetProps.SetPropFloat(skyCam, "m_skyboxData.fog.end", 15000.0);
            NetProps.SetPropFloat(skyCam, "m_skyboxData.fog.maxdensity", 1.0);
        }
    }

    for (local p = null; p = Entities.FindByClassname(p, "player"); )
    {
        if (!p.IsValid())
            continue;
        if (enableFog)
        {
            EntFireByHandle(p, "SetFogController", "ms_env_fog", 0.0, null, null);
            NetProps.SetPropInt(p, "m_Local.m_skybox3d.fog.enable", 1);
            NetProps.SetPropInt(p, "m_Local.m_skybox3d.fog.colorPrimary", packedColor);
            NetProps.SetPropInt(p, "m_Local.m_skybox3d.fog.colorSecondary", packedColor);
            NetProps.SetPropFloat(p, "m_Local.m_skybox3d.fog.start", m.skyStart);
            NetProps.SetPropFloat(p, "m_Local.m_skybox3d.fog.end", m.skyEnd);
            NetProps.SetPropFloat(p, "m_Local.m_skybox3d.fog.maxdensity", 1.0);
        }
        else
        {
            local defCol = (185) | (175 << 8) | (145 << 16);
            EntFireByHandle(p, "SetFogController", "", 0.0, null, null);
            NetProps.SetPropInt(p, "m_Local.m_skybox3d.fog.enable", 1);
            NetProps.SetPropInt(p, "m_Local.m_skybox3d.fog.colorPrimary", defCol);
            NetProps.SetPropInt(p, "m_Local.m_skybox3d.fog.colorSecondary", defCol);
            NetProps.SetPropFloat(p, "m_Local.m_skybox3d.fog.start", 10000.0);
            NetProps.SetPropFloat(p, "m_Local.m_skybox3d.fog.end", 15000.0);
            NetProps.SetPropFloat(p, "m_Local.m_skybox3d.fog.maxdensity", 1.0);
        }
    }
}

::MS_EnvSetMood <- function(idx, announce = true)
{
    idx = idx % ::MS_ENV_MOODS.len();
    ::MS_EnvState.moodIdx = idx;
    local m = ::MS_ENV_MOODS[idx];

    local fog = ::MS_EnvState.fogEnt;
    if (fog != null && fog.IsValid())
    {
        EntFireByHandle(fog, "SetColor", m.color, 0.0, null, null);
        EntFireByHandle(fog, "SetColorSecondary", m.color, 0.0, null, null);
        EntFireByHandle(fog, "SetStartDist", m.start.tostring(), 0.0, null, null);
        EntFireByHandle(fog, "SetEndDist", m.end.tostring(), 0.0, null, null);
        EntFireByHandle(fog, "SetMaxDensity", m.density.tostring(), 0.0, null, null);
        EntFireByHandle(fog, "SetFarZ", m.farz.tostring(), 0.0, null, null);
        if (m.fogOn)
            EntFireByHandle(fog, "TurnOn", "", 0.0, null, null);
        else
            EntFireByHandle(fog, "TurnOff", "", 0.0, null, null);
    }

    local tone = ::MS_EnvState.toneEnt;
    if (tone != null && tone.IsValid())
    {
        EntFireByHandle(tone, "SetAutoExposureMin", m.expMin, 0.0, null, null);
        EntFireByHandle(tone, "SetAutoExposureMax", m.expMax, 0.0, null, null);
    }

    local lgt = ::MS_EnvState.lightEnt;
    if (lgt != null && lgt.IsValid())
    {
        EntFireByHandle(lgt, "Color", m.lightColor, 0.0, null, null);
        EntFireByHandle(lgt, "Brightness", m.lightBright.tostring(), 0.0, null, null);
        if (m.lightBright > 0)
            EntFireByHandle(lgt, "TurnOn", "", 0.0, null, null);
        else
            EntFireByHandle(lgt, "TurnOff", "", 0.0, null, null);
    }

    // Spawn 3 orthogonal skybox_dome.mdl rings ONLY during active weather moods (seals horizon + zenith 100%)
    foreach (d in ::MS_EnvState.skyDomeEnts)
    {
        if (d != null && d.IsValid())
            d.Destroy();
    }
    ::MS_EnvState.skyDomeEnts.clear();

    if (m.fogOn)
    {
        local skyCam = Entities.FindByClassname(null, "sky_camera");
        if (skyCam != null && skyCam.IsValid())
        {
            local camPos = skyCam.GetOrigin();
            local ringAngles = [
                QAngle(0, 0, 0),    // 360-deg horizon wrap
                QAngle(90, 0, 0),   // North-South overhead arch
                QAngle(90, 45, 0),  // NE-SW diagonal arch
                QAngle(90, 90, 0),  // East-West overhead arch
                QAngle(90, 135, 0)  // NW-SE diagonal arch
            ];
            foreach (ang in ringAngles)
            {
                local ring = SpawnEntityFromTable("prop_dynamic", {
                    targetname     = "ms_env_skydome",
                    model          = MODEL_SKYDOME,
                    origin         = camPos,
                    angles         = ang,
                    solid          = 0,
                    disableshadows = 1,
                    rendermode     = 1,
                    renderamt      = 255,
                    rendercolor    = m.color,
                    modelscale     = 1.15
                });
                if (ring != null && ring.IsValid())
                    ::MS_EnvState.skyDomeEnts.append(ring);
            }
        }
    }

    MS_ApplyFogToPlayers(m.fogOn);
    MS_UpdateRain();

    if (idx == 2)
        ::MS_EnvState.nextStrikeTime = Time() + 3.0;

    if (announce)
        MS_Broadcast("Environment shifted to \x07FFCC00" + m.name + "\x01.");
}

::MS_EnvCycle <- function()
{
    MS_EnvSetMood(::MS_EnvState.moodIdx + 1, true);
}

::MS_EnvReset <- function()
{
    ::MS_EnvState.autoCycle = false;
    MS_EnvSetMood(0, true);
}

::MS_EnvToggleAuto <- function()
{
    ::MS_EnvState.autoCycle = !::MS_EnvState.autoCycle;
    ::MS_EnvState.nextCycleTime = Time() + 45.0;
    MS_Broadcast("Dynamic Environment Auto-Cycle is now \x07FFCC00" + (::MS_EnvState.autoCycle ? "ON (every 45s)" : "OFF") + "\x01.");
}

::MS_TriggerLightning <- function(customPos = null)
{
    local strikeGround = customPos;
    if (strikeGround == null)
    {
        // 65% chance to strike one of BigCity's actual skyscrapers, 35% open plaza!
        if (RandomInt(0, 99) < 65)
        {
            local tower = ::MS_SKYSCRAPERS[RandomInt(0, ::MS_SKYSCRAPERS.len() - 1)];
            strikeGround = MS_SnapToFloor(tower + Vector(RandomFloat(-250.0, 250.0), RandomFloat(-250.0, 250.0), 120.0), 600.0);
        }
        else
        {
            local rx = RandomFloat(-2200.0, 2200.0);
            local ry = RandomFloat(-2400.0, 2400.0);
            strikeGround = MS_SnapToFloor(::MS_PlazaCenter + Vector(rx, ry, 1800.0), 3400.0);
        }
    }

    // Trace straight UP to the real skybox ceiling so the top anchor is ALWAYS inside PVS!
    local upClear = MS_RaycastDist(strikeGround + Vector(0, 0, 64), Vector(0, 0, 1), 3600.0);
    if (upClear < 600.0) upClear = 1800.0;
    local skyTop = strikeGround + Vector(RandomFloat(-180.0, 180.0), RandomFloat(-180.0, 180.0), upClear - 64.0);
    local id = UniqueString("ms_bolt_");

    local tA = SpawnEntityFromTable("info_target", { targetname = id + "_a", origin = skyTop });
    local tB = SpawnEntityFromTable("info_target", { targetname = id + "_b", origin = strikeGround });

    // Two layered continuous beams (life = 0 so they render IMMEDIATELY, killed after 0.42s)
    local boltCore = SpawnEntityFromTable("env_beam", {
        targetname     = "ms_lightning",
        origin         = strikeGround,
        LightningStart = id + "_a",
        LightningEnd   = id + "_b",
        texture        = SPRITE_BEAM,
        rendercolor    = "245 252 255",
        renderamt      = 255,
        BoltWidth      = 18.0,
        NoiseAmplitude = 16.0,
        life           = 0,
        spawnflags     = 1
    });
    local boltGlow = SpawnEntityFromTable("env_beam", {
        targetname     = "ms_lightning",
        origin         = strikeGround,
        LightningStart = id + "_a",
        LightningEnd   = id + "_b",
        texture        = SPRITE_BEAM,
        rendercolor    = "110 195 255",
        renderamt      = 220,
        BoltWidth      = 42.0,
        NoiseAmplitude = 22.0,
        life           = 0,
        spawnflags     = 1
    });

    local flash = SpawnEntityFromTable("light_dynamic", {
        targetname = "ms_lightning_flash",
        origin     = strikeGround + Vector(0, 0, 220),
        _light     = "200 230 255 255",
        distance   = 2200,
        brightness = 9
    });

    local spark = SpawnEntityFromTable("env_spark", {
        targetname  = "ms_lightning_spark",
        origin      = strikeGround + Vector(0, 0, 16),
        Magnitude   = 6,
        TrailLength = 3
    });
    if (spark != null && spark.IsValid())
    {
        EntFireByHandle(spark, "SparkOnce", "", 0.0, null, null);
        EntFireByHandle(spark, "Kill", "", 1.0, null, null);
    }

    local shake = SpawnEntityFromTable("env_shake", {
        targetname = "ms_lightning_shake",
        origin     = strikeGround,
        amplitude  = 7.0,
        radius     = 3400.0,
        duration   = 1.2,
        frequency  = 40.0
    });
    if (shake != null && shake.IsValid())
    {
        EntFireByHandle(shake, "StartShake", "", 0.0, null, null);
        EntFireByHandle(shake, "Kill", "", 1.5, null, null);
    }

    if (boltCore != null && boltCore.IsValid()) EntFireByHandle(boltCore, "Kill", "", 0.42, null, null);
    if (boltGlow != null && boltGlow.IsValid()) EntFireByHandle(boltGlow, "Kill", "", 0.42, null, null);
    if (tA != null && tA.IsValid())             EntFireByHandle(tA, "Kill", "", 0.5, null, null);
    if (tB != null && tB.IsValid())             EntFireByHandle(tB, "Kill", "", 0.5, null, null);
    if (flash != null && flash.IsValid())       EntFireByHandle(flash, "Kill", "", 0.35, null, null);

    for (local p = null; p = Entities.FindByClassname(p, "player"); )
    {
        if (!p.IsValid())
            continue;
        ScreenFade(p, 210, 230, 255, 65, 0.35, 0.05, 1);
        p.EmitSound(SND_THUNDER);
    }
}

// =========================================================================
// 4. Autonomous Raycast Patrol Drones (4 Drones Over BigCity Open Corridors)
// =========================================================================
::MS_DronesEnabled <- false;
::MS_Drones <- [];

::MS_DRONE_SPAWNS <- [
    Vector(950.0,   1100.0, -10650.0), // North-East Plaza boulevard (~480 HU above -11136 street)
    Vector(1400.0, -1400.0, -10600.0), // Central Plaza heart
    Vector(700.0,  -3100.0, -10580.0), // South Plaza near R08/R18
    Vector(-2400.0, -2400.0, -10550.0) // West Avenue toward R22
];

::MS_ClearDrones <- function()
{
    foreach (d in ::MS_Drones)
    {
        if (d.ent != null && d.ent.IsValid())  d.ent.Destroy();
        if (d.beam != null && d.beam.IsValid()) d.beam.Destroy();
        if (d.tTop != null && d.tTop.IsValid()) d.tTop.Destroy();
        if (d.tBot != null && d.tBot.IsValid()) d.tBot.Destroy();
    }
    ::MS_Drones.clear();
}

::MS_SpawnSingleDrone <- function(slotIdx)
{
    local startPos = ::MS_DRONE_SPAWNS[slotIdx % ::MS_DRONE_SPAWNS.len()];
    startPos = startPos + Vector(RandomFloat(-160.0, 160.0), RandomFloat(-160.0, 160.0), 0.0);

    local ent = SpawnEntityFromTable("prop_dynamic", {
        targetname = "ms_drone",
        model      = MODEL_DRONE,
        origin     = startPos,
        angles     = QAngle(0, RandomFloat(0.0, 360.0), 0),
        solid      = 2,
        modelscale = 0.85
    });
    if (ent == null || !ent.IsValid())
        return null;

    ent.SetSolid(2); // SOLID_BBOX so bullets, rockets, and flames always register hits
    ent.SetSize(Vector(-48, -48, -24), Vector(48, 48, 32));
    ent.SetCollisionGroup(0);
    NetProps.SetPropInt(ent, "m_takedamage", 2);
    ent.SetMaxHealth(99999);
    ent.SetHealth(99999);

    return {
        ent        = ent,
        beam       = null,
        tTop       = null,
        tBot       = null,
        pos        = startPos,
        yaw        = RandomFloat(0.0, 360.0),
        speed      = RandomFloat(200.0, 260.0),
        vz         = 0.0,
        nextScanAt = 0.0,
        hp         = 180.0,
        attacker   = null,
        respawnAt  = 0.0,
        alertUntil = 0.0,
        phase      = RandomFloat(0.0, 6.28)
    };
}

::MS_InitDrones <- function()
{
    MS_ClearDrones();
    if (!::MS_DronesEnabled)
        return;
    for (local i = 0; i < ::MS_DRONE_SPAWNS.len(); i++)
    {
        local d = MS_SpawnSingleDrone(i);
        if (d != null)
            ::MS_Drones.append(d);
    }
}

::MS_ToggleDrones <- function()
{
    ::MS_DronesEnabled = !::MS_DronesEnabled;
    if (::MS_DronesEnabled)
        MS_InitDrones();
    else
        MS_ClearDrones();
    MS_Broadcast("Autonomous Raycast Patrol Drones: \x07FFCC00" + (::MS_DronesEnabled ? "ON (4 active)" : "OFF") + "\x01.");
}

::MS_RaycastDist <- function(fromPos, dirVec, maxDist)
{
    local tr = {
        start = fromPos,
        end   = fromPos + (dirVec * maxDist),
        mask  = Constants.FContents.CONTENTS_SOLID
    };
    TraceLineEx(tr);
    return tr.hit ? (tr.fraction * maxDist) : maxDist;
}

::MS_RewardNearbyPlayers <- function(originPos, radius, condDuration, msg)
{
    local rewarded = false;
    for (local p = null; p = Entities.FindByClassname(p, "player"); )
    {
        if (!p.IsValid() || !p.IsAlive())
            continue;
        if ((p.GetOrigin() - originPos).Length() <= radius)
        {
            p.AddCondEx(11, condDuration, null); // Crit boost
            p.AddCondEx(32, condDuration, null); // Speed boost
            p.EmitSound(SND_LOOT);
            rewarded = true;
        }
    }
    if (rewarded)
        MS_Broadcast(msg);
}

::MS_UpdateDrones <- function(now)
{
    if (!::MS_DronesEnabled)
        return;

    for (local i = 0; i < ::MS_Drones.len(); i++)
    {
        local d = ::MS_Drones[i];

        if (d.respawnAt > 0.0)
        {
            if (now >= d.respawnAt)
            {
                local fresh = MS_SpawnSingleDrone(i);
                if (fresh != null)
                    ::MS_Drones[i] = fresh;
            }
            continue;
        }

        if (d.ent == null || !d.ent.IsValid() || d.hp <= 0.0)
        {
            local boomPos = d.pos;
            if (d.ent != null && d.ent.IsValid())  d.ent.Destroy();
            if (d.beam != null && d.beam.IsValid()) d.beam.Destroy();
            if (d.tTop != null && d.tTop.IsValid()) d.tTop.Destroy();
            if (d.tBot != null && d.tBot.IsValid()) d.tBot.Destroy();

            local spark = SpawnEntityFromTable("env_spark", {
                targetname  = "ms_drone_boom",
                origin      = boomPos,
                Magnitude   = 8,
                TrailLength = 3
            });
            if (spark != null && spark.IsValid())
            {
                EntFireByHandle(spark, "SparkOnce", "", 0.0, null, null);
                EntFireByHandle(spark, "Kill", "", 1.0, null, null);
            }

            if (d.attacker != null && d.attacker.IsValid() && d.attacker.IsPlayer() && d.attacker.IsAlive())
            {
                d.attacker.AddCondEx(11, 6.0, null);
                d.attacker.AddCondEx(32, 6.0, null);
                d.attacker.EmitSound(SND_LOOT);
            }
            MS_RewardNearbyPlayers(boomPos, 2000.0, 6.0, "A \x0755DDFFPatrol Drone\x01 was shot down! Players gained 6s Crits + Speed!");
            d.ent = null; d.beam = null; d.tTop = null; d.tBot = null;
            d.respawnAt = now + 18.0;
            continue;
        }

        // 5-feeler raycast obstacle avoidance throttled to ~6.6 Hz (0.15s) to keep CPU ultra-light!
        if (now >= d.nextScanAt)
        {
            d.nextScanAt = now + 0.15;
            local rad  = d.yaw * 0.01745329;
            local radL = (d.yaw + 35.0) * 0.01745329;
            local radR = (d.yaw - 35.0) * 0.01745329;
            local fwdS   = Vector(cos(rad), sin(rad), 0.0);
            local left   = Vector(cos(radL), sin(radL), 0.0);
            local right  = Vector(cos(radR), sin(radR), 0.0);

            local dFwd   = MS_RaycastDist(d.pos, fwdS, 360.0);
            local dLeft  = MS_RaycastDist(d.pos, left, 360.0);
            local dRight = MS_RaycastDist(d.pos, right, 360.0);
            local dDown  = MS_RaycastDist(d.pos, Vector(0, 0, -1), 1100.0);
            local dUp    = MS_RaycastDist(d.pos, Vector(0, 0, 1), 320.0);

            if (dFwd < 280.0)
            {
                d.yaw += (dLeft >= dRight) ? 28.0 : -28.0;
            }
            else
            {
                local toHome = ::MS_PlazaCenter - d.pos;
                toHome.z = 0.0;
                if (toHome.Length() > 3400.0)
                {
                    local desiredYaw = atan2(toHome.y, toHome.x) * 57.29578;
                    local diff = desiredYaw - d.yaw;
                    while (diff > 180.0)  diff -= 360.0;
                    while (diff < -180.0) diff += 360.0;
                    d.yaw += (diff > 0.0) ? 12.0 : -12.0;
                }
                else
                {
                    d.yaw += sin(now * 0.7 + d.phase) * 4.0;
                }
            }

            d.vz = sin(now * 2.0 + d.phase) * 28.0;
            if (dDown < 300.0 && dUp > 100.0)
                d.vz = 150.0;
            else if (dDown > 660.0)
                d.vz = -120.0;
        }

        local moveRad = d.yaw * 0.01745329;
        local moveFwd = Vector(cos(moveRad), sin(moveRad), 0.0);
        d.pos = d.pos + (moveFwd * (d.speed * 0.05)) + Vector(0, 0, d.vz * 0.05);

        d.ent.SetAbsOrigin(d.pos);
        d.ent.SetAbsAngles(QAngle(0, d.yaw, sin(now * 3.0 + d.phase) * 6.0));
    }
}

// =========================================================================
// 5. Map-Aware Floating Shootable Pinatas (6 Real Plaza & Rooftop Spots)
// =========================================================================
::MS_PinatasEnabled <- false;
::MS_Pinatas <- [];

::MS_PINATA_SPOTS <- [
    Vector(700.0,   1400.0,  -9200.0), // North Plaza street
    Vector(2496.0,  2240.0,  -8750.0), // R16 Rooftop
    Vector(4800.0,  0.0,     -8620.0), // R02 Rooftop
    Vector(1100.0,  -1900.0, -9200.0), // Central Plaza street
    Vector(544.0,   -4768.0, -8240.0), // R08 Rooftop
    Vector(4800.0,  -4672.0, -7480.0)  // R10 Rooftop
];

::MS_ClearPinatas <- function()
{
    foreach (pi in ::MS_Pinatas)
    {
        if (pi.ent != null && pi.ent.IsValid())  pi.ent.Destroy();
        if (pi.beam != null && pi.beam.IsValid()) pi.beam.Destroy();
        if (pi.tTop != null && pi.tTop.IsValid()) pi.tTop.Destroy();
        if (pi.tBot != null && pi.tBot.IsValid()) pi.tBot.Destroy();
    }
    ::MS_Pinatas.clear();
}

::MS_SpawnSinglePinata <- function(slotIdx)
{
    local basePt  = ::MS_PINATA_SPOTS[slotIdx % ::MS_PINATA_SPOTS.len()];
    local floorPt = MS_SnapToFloor(basePt + Vector(RandomFloat(-140.0, 140.0), RandomFloat(-140.0, 140.0), 120.0), 4000.0);
    local anchor  = floorPt + Vector(0, 0, RandomFloat(150.0, 220.0));

    local ent = SpawnEntityFromTable("prop_dynamic", {
        targetname = "ms_pinata",
        model      = MODEL_PINATA,
        origin     = anchor,
        angles     = QAngle(0, RandomFloat(0.0, 360.0), 0),
        solid      = 2,
        modelscale = 2.8
    });
    if (ent == null || !ent.IsValid())
        return null;

    ent.SetSolid(2); // SOLID_BBOX (gift_festive.mdl has no .phy mesh, so SOLID_BBOX makes bullets/rockets hit!)
    ent.SetSize(Vector(-24, -24, -4), Vector(24, 24, 52));
    ent.SetCollisionGroup(0);
    NetProps.SetPropInt(ent, "m_takedamage", 2);
    ent.SetMaxHealth(99999);
    ent.SetHealth(99999);

    local id = UniqueString("ms_pin_");
    local tTop = SpawnEntityFromTable("info_target", { targetname = id + "_a", origin = anchor });
    local tBot = SpawnEntityFromTable("info_target", { targetname = id + "_b", origin = floorPt });
    local beam = SpawnEntityFromTable("env_beam", {
        targetname     = "ms_pinata_beam",
        origin         = anchor,
        LightningStart = id + "_a",
        LightningEnd   = id + "_b",
        texture        = SPRITE_BEAM,
        rendercolor    = "255 215 65",
        renderamt      = 140,
        BoltWidth      = 3.0,
        NoiseAmplitude = 1.0,
        life           = 0,
        spawnflags     = 1
    });

    return {
        ent       = ent,
        beam      = beam,
        tTop      = tTop,
        tBot      = tBot,
        anchor    = anchor,
        hp        = 100.0,
        attacker  = null,
        respawnAt = 0.0,
        phase     = RandomFloat(0.0, 6.28)
    };
}

::MS_InitPinatas <- function()
{
    MS_ClearPinatas();
    if (!::MS_PinatasEnabled)
        return;
    for (local i = 0; i < ::MS_PINATA_SPOTS.len(); i++)
    {
        local pi = MS_SpawnSinglePinata(i);
        if (pi != null)
            ::MS_Pinatas.append(pi);
    }
}

::MS_TogglePinatas <- function()
{
    ::MS_PinatasEnabled = !::MS_PinatasEnabled;
    if (::MS_PinatasEnabled)
        MS_InitPinatas();
    else
        MS_ClearPinatas();
    MS_Broadcast("Floating Pinatas: \x07FFCC00" + (::MS_PinatasEnabled ? "ON (6 active)" : "OFF") + "\x01.");
}

::MS_UpdatePinatas <- function(now)
{
    if (!::MS_PinatasEnabled)
        return;

    for (local i = 0; i < ::MS_Pinatas.len(); i++)
    {
        local pi = ::MS_Pinatas[i];

        if (pi.respawnAt > 0.0)
        {
            if (now >= pi.respawnAt)
            {
                local fresh = MS_SpawnSinglePinata(i);
                if (fresh != null)
                    ::MS_Pinatas[i] = fresh;
            }
            continue;
        }

        if (pi.ent == null || !pi.ent.IsValid() || pi.hp <= 0.0)
        {
            local burstPos = pi.anchor;
            if (pi.ent != null && pi.ent.IsValid())  pi.ent.Destroy();
            if (pi.beam != null && pi.beam.IsValid()) pi.beam.Destroy();
            if (pi.tTop != null && pi.tTop.IsValid()) pi.tTop.Destroy();
            if (pi.tBot != null && pi.tBot.IsValid()) pi.tBot.Destroy();

            local spark = SpawnEntityFromTable("env_spark", {
                targetname  = "ms_pinata_boom",
                origin      = burstPos,
                Magnitude   = 7,
                TrailLength = 4
            });
            if (spark != null && spark.IsValid())
            {
                EntFireByHandle(spark, "SparkOnce", "", 0.0, null, null);
                EntFireByHandle(spark, "Kill", "", 1.0, null, null);
            }

            for (local g = 0; g < 3; g++)
            {
                local loot = SpawnEntityFromTable("item_healthkit_small", {
                    targetname = "ms_pinata_loot",
                    origin     = MS_SnapToFloor(burstPos + Vector(RandomFloat(-70, 70), RandomFloat(-70, 70), 0), 500.0) + Vector(0, 0, 16)
                });
                if (loot != null && loot.IsValid())
                    EntFireByHandle(loot, "Kill", "", 12.0, null, null);
            }

            if (pi.attacker != null && pi.attacker.IsValid() && pi.attacker.IsPlayer() && pi.attacker.IsAlive())
            {
                pi.attacker.AddCondEx(11, 8.0, null);
                pi.attacker.AddCondEx(32, 8.0, null);
                pi.attacker.EmitSound(SND_LOOT);
            }
            MS_RewardNearbyPlayers(burstPos, 1800.0, 8.0, "A \x07FFCC00Floating Pinata\x01 burst open! Players gained 8s Crits + Speed!");
            pi.ent = null; pi.beam = null; pi.tTop = null; pi.tBot = null;
            pi.respawnAt = now + 15.0;
            continue;
        }

        local bobZ = sin(now * 2.6 + pi.phase) * 20.0;
        local curPos = pi.anchor + Vector(0, 0, bobZ);
        pi.ent.SetAbsOrigin(curPos);
        pi.ent.SetAbsAngles(QAngle(sin(now * 1.8 + pi.phase) * 8.0, (now * 75.0 + pi.phase * 50.0) % 360.0, 0));
        if (pi.tTop != null && pi.tTop.IsValid())
            pi.tTop.SetAbsOrigin(curPos);
    }
}

// =========================================================================
// Damage Bridge (called by sandbox_mapscripts.smx SDKHook_OnTakeDamage)
// =========================================================================
::MS_DamageTarget <- function(entIdx, attackerIdx, dmg)
{
    local ent = EntIndexToHScript(entIdx);
    if (ent == null || !ent.IsValid())
        return;

    local atk = (attackerIdx > 0) ? EntIndexToHScript(attackerIdx) : null;
    if (dmg <= 0.0)
        dmg = 25.0;

    foreach (pi in ::MS_Pinatas)
    {
        if (pi.ent == ent)
        {
            pi.hp -= dmg;
            pi.attacker = atk;
            ent.EmitSound(SND_HIT);
            return;
        }
    }

    foreach (d in ::MS_Drones)
    {
        if (d.ent == ent)
        {
            d.hp -= dmg;
            d.attacker = atk;
            ent.EmitSound(SND_ZAP);
            d.yaw += RandomFloat(-40.0, 40.0);
            return;
        }
    }
};

MS_InitDrones();
MS_InitPinatas();

// =========================================================================
// 6. Interactive World Gadgets: Human Cannons & Cinematic Skyline Flyby Camera
// =========================================================================
::MS_CANNONS <- [
    {
        name = "Central Plaza Human Cannon",
        pos  = MS_SnapToFloor(Vector(950.0, -1100.0, -9200.0), 4000.0),
        ent  = null,
        power = 2250.0
    },
    {
        name = "South Roof (R08) Human Cannon",
        pos  = MS_SnapToFloor(Vector(544.0, -4768.0, -8240.0), 400.0),
        ent  = null,
        power = 2400.0
    }
];

::MS_CannonRider <- {}; // player entindex -> { cannonIdx, enterTime }

foreach (c in ::MS_CANNONS)
{
    c.ent = SpawnEntityFromTable("prop_dynamic", {
        targetname = "ms_cannon",
        model      = MODEL_CANNON,
        origin     = c.pos + Vector(0, 0, 12),
        angles     = QAngle(-25, 0, 0),
        solid      = 2,
        modelscale = 1.9
    });
    if (c.ent != null && c.ent.IsValid())
    {
        c.ent.SetSolid(2); // SOLID_BBOX so traces / +use / selection hit cleanly
        c.ent.SetSize(Vector(-36, -36, -8), Vector(36, 36, 56));
        c.ent.SetCollisionGroup(1); // Debris: selectable/traceable without snagging players on launch
    }
}

// Cinematic Skyline Flyby Camera Tripod (Central Plaza) + 8-point BigCity spline loop
::MS_CameraTripodPos <- MS_SnapToFloor(Vector(720.0, -1100.0, -9200.0), 4000.0);
SpawnEntityFromTable("prop_dynamic", {
    targetname = "ms_cam_pole",
    model      = MODEL_POLE,
    origin     = ::MS_CameraTripodPos - Vector(0, 0, 40),
    solid      = 0,
    modelscale = 0.75
});
SpawnEntityFromTable("prop_dynamic", {
    targetname = "ms_cam_head",
    model      = MODEL_CAMERA,
    origin     = ::MS_CameraTripodPos + Vector(0, 0, 56),
    angles     = QAngle(-10, 45, 0),
    solid      = 0,
    modelscale = 2.2
});

// 8-point skyline spline routed cleanly through the open Central Plaza & ABOVE all rooftops (tallest R20 = -4288)
::MS_FLYBY_POINTS <- [
    Vector(900.0,    1200.0, -9600.0),  // Low sweep over open North Central Plaza
    Vector(2400.0,    600.0, -8200.0),  // Rising over R16 & open NE Plaza
    Vector(2800.0,  -2200.0, -7000.0),  // Climbing above open Central-East corridor
    Vector(2600.0,  -5800.0, -4900.0),  // High pass clear of R10 & R17 East Skyscraper
    Vector(-1200.0, -7800.0, -3700.0),  // Soaring ABOVE the Twin Towers (R20/R12)
    Vector(-4800.0, -6800.0, -3900.0),  // Panoramic skyline above R20 & R09
    Vector(-2400.0, -2400.0, -6800.0),  // Descending cleanly over open West-Central Plaza
    Vector(200.0,    -400.0, -9200.0)   // Gliding back into the Central Plaza park
];

::MS_FlybyState <- {}; // player entindex -> { camEnt, t, startTime }

::MS_CatmullRom <- function(p0, p1, p2, p3, t)
{
    local t2 = t * t;
    local t3 = t2 * t;
    return Vector(
        0.5 * ((2.0 * p1.x) + (-p0.x + p2.x) * t + (2.0 * p0.x - 5.0 * p1.x + 4.0 * p2.x - p3.x) * t2 + (-p0.x + 3.0 * p1.x - 3.0 * p2.x + p3.x) * t3),
        0.5 * ((2.0 * p1.y) + (-p0.y + p2.y) * t + (2.0 * p0.y - 5.0 * p1.y + 4.0 * p2.y - p3.y) * t2 + (-p0.y + 3.0 * p1.y - 3.0 * p2.y + p3.y) * t3),
        0.5 * ((2.0 * p1.z) + (-p0.z + p2.z) * t + (2.0 * p0.z - 5.0 * p1.z + 4.0 * p2.z - p3.z) * t2 + (-p0.z + 3.0 * p1.z - 3.0 * p2.z + p3.z) * t3)
    );
};

::MS_SampleFlybyPos <- function(u)
{
    local n = ::MS_FLYBY_POINTS.len();
    local scaled = (u % 1.0) * n;
    if (scaled < 0.0) scaled += n;
    local i1 = scaled.tointeger() % n;
    local i0 = (i1 - 1 + n) % n;
    local i2 = (i1 + 1) % n;
    local i3 = (i1 + 2) % n;
    local frac = scaled - i1;
    return MS_CatmullRom(::MS_FLYBY_POINTS[i0], ::MS_FLYBY_POINTS[i1], ::MS_FLYBY_POINTS[i2], ::MS_FLYBY_POINTS[i3], frac);
};

::MS_StartFlyby <- function(playerIdx)
{
    local p = EntIndexToHScript(playerIdx);
    if (p == null || !p.IsValid() || !p.IsAlive())
        return;

    local now = Time();
    if (playerIdx in ::MS_FlybyState)
    {
        if (now >= ::MS_FlybyState[playerIdx].startTime + 0.6)
            MS_StopFlyby(playerIdx);
        return;
    }

    local startPos = MS_SampleFlybyPos(0.0);
    local cam = SpawnEntityFromTable("point_viewcontrol", {
        targetname = UniqueString("ms_flyby_"),
        origin     = startPos,
        angles     = QAngle(10, -90, 0),
        wait       = 9999,
        spawnflags = 8 // Infinite hold time (unique entity per player)
    });
    if (cam == null || !cam.IsValid())
        return;

    EntFireByHandle(cam, "Enable", "", 0.0, p, p);
    ::MS_FlybyState[playerIdx] <- { camEnt = cam, t = 0.0, startTime = now };
    ClientPrint(p, 3, "\x0755DDFF[BigCity VScript]\x01 Skyline Flyby started! Press \x07FFCC00SPACE / CTRL / CLICK / E\x01 to exit.");
};

::MS_StopFlyby <- function(playerIdx)
{
    if (!(playerIdx in ::MS_FlybyState))
        return;

    local st = ::MS_FlybyState[playerIdx];
    local p = EntIndexToHScript(playerIdx);
    if (st.camEnt != null && st.camEnt.IsValid())
    {
        if (p != null && p.IsValid())
            EntFireByHandle(st.camEnt, "Disable", "", 0.0, p, p);
        EntFireByHandle(st.camEnt, "Kill", "", 0.1, null, null);
    }
    delete ::MS_FlybyState[playerIdx];
};

::MS_UpdateGadgets <- function(now, dt)
{
    // Update players sitting inside Human Cannons (barrel tracks mouse aim live!)
    local toRemoveCannon = [];
    foreach (pid, st in ::MS_CannonRider)
    {
        local p = EntIndexToHScript(pid);
        if (p == null || !p.IsValid() || !p.IsAlive())
        {
            toRemoveCannon.append(pid);
            continue;
        }
        local c = ::MS_CANNONS[st.cannonIdx];
        local eyeAng = p.EyeAngles();
        if (c.ent != null && c.ent.IsValid())
            c.ent.SetAbsAngles(QAngle(eyeAng.x, eyeAng.y, 0.0));

        p.SetAbsOrigin(c.pos + Vector(0, 0, 48));
        p.SetAbsVelocity(Vector(0, 0, 0));
    }
    foreach (pid in toRemoveCannon)
        delete ::MS_CannonRider[pid];

    // Update players riding the Cinematic Skyline Flyby Camera
    local toRemoveFlyby = [];
    foreach (pid, st in ::MS_FlybyState)
    {
        local p = EntIndexToHScript(pid);
        if (p == null || !p.IsValid() || !p.IsAlive() || st.camEnt == null || !st.camEnt.IsValid())
        {
            toRemoveFlyby.append(pid);
            continue;
        }

        st.t = (st.t + dt * 0.045) % 1.0; // ~22s per full skyline tour
        local curPos  = MS_SampleFlybyPos(st.t);
        local lookPos = MS_SampleFlybyPos((st.t + 0.04) % 1.0);
        // Blend look slightly toward BigCity's Central Plaza so the city stays framed
        local focusPt = (lookPos * 0.65) + ((::MS_PlazaCenter + Vector(0, 0, 900)) * 0.35);
        local dir = focusPt - curPos;
        local horiz = sqrt(dir.x * dir.x + dir.y * dir.y);
        local pitch = -atan2(dir.z, horiz) * 57.29578;
        local yaw   = atan2(dir.y, dir.x) * 57.29578;

        st.camEnt.SetAbsOrigin(curPos);
        st.camEnt.SetAbsAngles(QAngle(pitch, yaw, 0.0));
    }
    foreach (pid in toRemoveFlyby)
        MS_StopFlyby(pid);
};

// =========================================================================
// 7. C++-Speed VScript Controller Think & SourceMod Button Bridges
// =========================================================================
::MS_ZipState <- {};
::MS_UpdraftCD <- {};
::MS_UseCooldown <- {};

// Called directly from sandbox_mapscripts.smx OnPlayerRunCmd / voicemenu on E (+use) press!
::MS_OnPlayerUse <- function(playerIdx)
{
    local p = EntIndexToHScript(playerIdx);
    if (p == null || !p.IsValid() || !p.IsAlive())
        return;

    local now = Time();
    // Self-debounce in VScript so voicemenu 0 0 + vehicles.sp's injected IN_USE on the next tick can NEVER double-fire!
    if ((playerIdx in ::MS_UseCooldown) && now < ::MS_UseCooldown[playerIdx])
        return;
    ::MS_UseCooldown[playerIdx] <- now + 0.6;

    local pPos = p.GetOrigin();

    // 0. If currently in Flyby Camera, E toggles out (after 0.6s grace period)
    if (playerIdx in ::MS_FlybyState)
    {
        if (now >= ::MS_FlybyState[playerIdx].startTime + 0.6)
            MS_StopFlyby(playerIdx);
        return;
    }

    // 1. Weather Console
    if ((pPos - ::MS_EnvState.consolePos).Length() <= 130.0 && now >= ::MS_EnvState.lastUseTime + 1.0)
    {
        ::MS_EnvState.lastUseTime = now;
        p.EmitSound(SND_BLIP);
        MS_EnvCycle();
        return;
    }

    // 2. Human Cannons (hop in / hop out)
    if (playerIdx in ::MS_CannonRider)
    {
        if (now >= ::MS_CannonRider[playerIdx].enterTime + 0.6)
        {
            delete ::MS_CannonRider[playerIdx];
            p.EmitSound(SND_ZIP_END);
        }
        return;
    }
    for (local i = 0; i < ::MS_CANNONS.len(); i++)
    {
        if ((pPos - ::MS_CANNONS[i].pos).Length() <= 120.0)
        {
            ::MS_CannonRider[playerIdx] <- { cannonIdx = i, enterTime = now };
            p.SetAbsOrigin(::MS_CANNONS[i].pos + Vector(0, 0, 48));
            p.SetAbsVelocity(Vector(0, 0, 0));
            p.EmitSound(SND_ZIP_ON);
            ClientPrint(p, 3, "\x0755DDFF[BigCity VScript]\x01 Mounted \x07FFCC00" + ::MS_CANNONS[i].name + "\x01! Aim with mouse & \x07FFCC00LEFT-CLICK\x01 to FIRE (or SPACE / E to exit).");
            return;
        }
    }

    // 3. Cinematic Flyby Camera Tripod
    if ((pPos - ::MS_CameraTripodPos).Length() <= 125.0)
    {
        MS_StartFlyby(playerIdx);
        return;
    }
};

// Called directly from sandbox_mapscripts.smx OnPlayerRunCmd on Left-Click (IN_ATTACK) press!
::MS_OnPlayerAttack <- function(playerIdx)
{
    local now = Time();
    if (playerIdx in ::MS_FlybyState)
    {
        if (now >= ::MS_FlybyState[playerIdx].startTime + 0.5)
            MS_StopFlyby(playerIdx);
        return;
    }

    if (!(playerIdx in ::MS_CannonRider))
        return;

    local st = ::MS_CannonRider[playerIdx];
    if (now < st.enterTime + 0.35)
        return;

    local c = ::MS_CANNONS[st.cannonIdx];
    delete ::MS_CannonRider[playerIdx];

    local p = EntIndexToHScript(playerIdx);
    if (p == null || !p.IsValid() || !p.IsAlive())
        return;

    local fwd = p.EyeAngles().Forward();
    if (fwd.z < 0.12)
        fwd.z = 0.12;
    fwd.Norm();

    p.SetAbsOrigin(c.pos + Vector(0, 0, 72) + fwd * 48.0);
    NetProps.SetPropEntity(p, "m_hGroundEntity", null);
    p.SetAbsVelocity(fwd * c.power);
    p.AddCondEx(81, 4.0, null); // TFCond_BlastJumping (enables Market Gardener mid-flight!)
    p.EmitSound(SND_THUNDER);

    local spark = SpawnEntityFromTable("env_spark", {
        targetname  = "ms_cannon_spark",
        origin      = c.pos + Vector(0, 0, 56) + fwd * 48.0,
        Magnitude   = 8,
        TrailLength = 3
    });
    if (spark != null && spark.IsValid())
    {
        EntFireByHandle(spark, "SparkOnce", "", 0.0, null, null);
        EntFireByHandle(spark, "Kill", "", 1.0, null, null);
    }

    local shake = SpawnEntityFromTable("env_shake", {
        targetname = "ms_cannon_shake",
        origin     = c.pos,
        amplitude  = 6.0,
        radius     = 600.0,
        duration   = 0.6,
        frequency  = 40.0
    });
    if (shake != null && shake.IsValid())
    {
        EntFireByHandle(shake, "StartShake", "", 0.0, null, null);
        EntFireByHandle(shake, "Kill", "", 0.8, null, null);
    }
};

// Called directly from sandbox_mapscripts.smx OnPlayerRunCmd on Space/Ctrl press!
::MS_OnPlayerDismount <- function(playerIdx, isJump)
{
    local now = Time();
    if (playerIdx in ::MS_FlybyState)
    {
        if (now >= ::MS_FlybyState[playerIdx].startTime + 0.5)
            MS_StopFlyby(playerIdx);
        return;
    }

    if (playerIdx in ::MS_CannonRider)
    {
        if (now >= ::MS_CannonRider[playerIdx].enterTime + 0.4)
        {
            delete ::MS_CannonRider[playerIdx];
            local p = EntIndexToHScript(playerIdx);
            if (p != null && p.IsValid())
                p.EmitSound(SND_ZIP_END);
        }
        return;
    }

    if (!(playerIdx in ::MS_ZipState))
        return;

    local st = ::MS_ZipState[playerIdx];
    if (now <= st.mountTime + 0.12)
        return;

    local p = EntIndexToHScript(playerIdx);
    local z = ::MS_ZIPLINES[st.zipIdx];
    delete ::MS_ZipState[playerIdx];
    ::MS_UpdraftCD[playerIdx] <- now + 1.0;

    if (p == null || !p.IsValid() || !p.IsAlive())
        return;

    local v = (z.end - z.start);
    v.Norm();
    v = v * (z.speed * st.dir);
    if (isJump != 0)
    {
        if (v.z < 120.0)
            v.z = 320.0;
        else
            v.z += 260.0;
    }
    else
    {
        v.z = 40.0;
    }

    p.SetAbsOrigin(p.GetOrigin() + Vector(0, 0, 16));
    NetProps.SetPropEntity(p, "m_hGroundEntity", null);
    p.SetAbsVelocity(v);
    p.EmitSound(SND_ZIP_END);
};

local ctrl = SpawnEntityFromTable("info_target", {
    targetname = "ms_bigcity_ctrl",
    origin     = plazaCenter
});

if (ctrl != null && ctrl.IsValid())
{
    ctrl.ValidateScriptScope();
    local scope = ctrl.GetScriptScope();
    scope.nextWorldTick <- 0.0;
    scope.nextRainTick  <- 0.0;
    scope.lastThinkTime <- Time();

    scope.BigCityThink <- function()
    {
        // Fast O(MaxClients) human check + cache alive players (avoids scanning 2048 entities!)
        local hasHuman = false;
        local alivePlayers = [];
        local maxP = MaxClients().tointeger();
        for (local idx = 1; idx <= maxP; idx++)
        {
            local pl = PlayerInstanceFromIndex(idx);
            if (pl != null && pl.IsValid())
            {
                if (!IsPlayerABot(pl))
                    hasHuman = true;
                if (pl.IsAlive())
                    alivePlayers.append(pl);
            }
        }
        if (!hasHuman)
        {
            lastThinkTime = Time();
            return 5.0;
        }

        local now = Time();
        local dt  = now - lastThinkTime;
        lastThinkTime = now;
        if (dt <= 0.0 || dt > 0.15) dt = 0.05;

        if (now >= nextWorldTick)
        {
            nextWorldTick = now + 0.15;

            if (::MS_EnvState.autoCycle && now >= ::MS_EnvState.nextCycleTime)
            {
                ::MS_EnvState.nextCycleTime = now + 45.0;
                MS_EnvCycle();
            }
            if (::MS_EnvState.moodIdx == 2 && now >= ::MS_EnvState.nextStrikeTime)
            {
                ::MS_EnvState.nextStrikeTime = now + RandomFloat(8.0, 15.0);
                MS_TriggerLightning(null);
            }

            if (::MS_DronesEnabled)
                MS_UpdateDrones(now);
            if (::MS_PinatasEnabled)
                MS_UpdatePinatas(now);
        }

        if (now >= nextRainTick)
        {
            nextRainTick = now + 0.50;
            if (::MS_EnvState.moodIdx == 2 || ::MS_EnvState.rainEnts.len() > 0)
                MS_UpdateRain();
        }

        if (::MS_CannonRider.len() > 0 || ::MS_FlybyState.len() > 0)
            MS_UpdateGadgets(now, dt);

        foreach (p in alivePlayers)
        {
            if (!p.IsValid() || !p.IsAlive())
                continue;

            local pid = p.entindex();
            if ((pid in ::MS_CannonRider) || (pid in ::MS_FlybyState))
                continue;

            local pPos = p.GetOrigin();
            local btns = NetProps.GetPropInt(p, "m_nButtons") | NetProps.GetPropInt(p, "m_afButtonPressed");

            // Interactive Plaza Environment Console (press E near console)
            if ((btns & Constants.FButtons.IN_USE) && now >= ::MS_EnvState.lastUseTime + 1.2)
            {
                if ((pPos - ::MS_EnvState.consolePos).Length() <= 115.0)
                {
                    ::MS_EnvState.lastUseTime = now;
                    p.EmitSound(SND_BLIP);
                    MS_EnvCycle();
                }
            }

            // Active Zipline Rider (66.7 Hz so quick Space/Ctrl taps are NEVER missed!)
            if (pid in ::MS_ZipState)
            {
                local st = ::MS_ZipState[pid];
                local z = ::MS_ZIPLINES[st.zipIdx];

                local wantsOff = (btns & (2 | 4)) != 0; // IN_JUMP (2) or IN_DUCK (4)
                if (wantsOff && now > st.mountTime + 0.12)
                {
                    local v = (z.end - z.start);
                    v.Norm();
                    v = v * (z.speed * st.dir);
                    if ((btns & 2) != 0)
                    {
                        // Space: jump off with full forward momentum + upward hop
                        if (v.z < 120.0)
                            v.z = 320.0;
                        else
                            v.z += 260.0;
                    }
                    else
                    {
                        // Ctrl: clean drop off keeping forward speed
                        v.z = 40.0;
                    }

                    p.SetAbsOrigin(pPos + Vector(0, 0, 16));
                    NetProps.SetPropEntity(p, "m_hGroundEntity", null);
                    p.SetAbsVelocity(v);
                    p.EmitSound(SND_ZIP_END);
                    delete ::MS_ZipState[pid];
                    ::MS_UpdraftCD[pid] <- now + 1.0;
                    continue;
                }

                local totalDist = (z.end - z.start).Length();
                if (totalDist < 1.0) totalDist = 1.0;

                local step = (z.speed * dt) / totalDist;
                st.progress += step * st.dir;

                if (st.progress >= 1.0 || st.progress <= 0.0)
                {
                    local endPt = (st.dir > 0) ? z.end : z.start;
                    local exitDir = (z.end - z.start) * st.dir;
                    exitDir.z = 0.0;
                    if (exitDir.Length() > 1.0)
                        exitDir.Norm();

                    p.SetAbsOrigin(endPt + exitDir * 36.0 + Vector(0, 0, 20));
                    p.SetAbsVelocity(exitDir * 380.0 + Vector(0, 0, 220.0));
                    p.EmitSound(SND_ZIP_END);
                    delete ::MS_ZipState[pid];
                    ::MS_UpdraftCD[pid] <- now + 1.6;
                    continue;
                }

                local curPt = z.start + ((z.end - z.start) * st.progress);
                p.SetAbsOrigin(curPt + Vector(0, 0, 26));
                p.SetAbsVelocity(Vector(0, 0, 0));
                continue;
            }

            // Zipline Entry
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

            // Rooftop Wind Updrafts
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

        // Adaptive Think rate: 66.7 Hz while riding a cannon/flyby, 33 Hz on zipline, ~8 Hz idle!
        if (::MS_CannonRider.len() > 0 || ::MS_FlybyState.len() > 0)
            return 0.015;
        if (::MS_ZipState.len() > 0)
            return 0.03;
        return 0.12;
    };

    AddThinkToEnt(ctrl, "BigCityThink");
}
