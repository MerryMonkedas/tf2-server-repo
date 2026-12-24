# Next-Gen SourceMod 1.13 Roadmap (`tf2-server-repo`)

High-impact, zero-FastDL features leveraging underutilized SourceMod 1.13, DHooks, SDKHooks, TF2Attributes, VScript, SteamWorks, and SQLite capabilities.

---

## Priority 1 — Parallel Sandbox Dimensions (`dimensions.sp`)
**Status:** Completed (`!dim`, `!dim private`, `!dim invite`)

Allow players on the **same Sandbox map** to switch between isolated parallel dimensions (`!dim`):
- **Dimension 1:** Main Hub (default)
- **Dimension 2:** Quiet Build Zone
- **Dimension 3:** Chaos / Boss Testing
- **Dimension 4:** 1v1 / Duel Zone
- **Private Dimensions:** Personal invite-only dimension (`!dim private`, `!dim invite <player>`)

### Technical Architecture
1. **Per-Entity Dimension Tracking:** `g_iPlayerDim[MAXPLAYERS + 1]` and `g_iEntityDim[2049]` — props, vehicles, wearables, weapons, and projectiles automatically inherit their owner's dimension on spawn (`OnEntityCreated` / `TF2Sandbox` hook).
2. **Per-Client Visibility (`SDKHook_SetTransmit`):** Hide players, hats/wearables, weapons, projectiles, props, and vehicles in other dimensions so clients never even receive network packets for them.
3. **Combat Isolation (`SDKHook_OnTakeDamage` & `SDKHook_TraceAttack`):** Block all damage, knockback, and bullet traces across different dimensions.
4. **Collision Isolation:** Prevent players from colliding/rubber-banding against props or players in other dimensions (via `PassServerEntityFilter` / `ShouldCollide` isolation).
5. **Audio Isolation (`AddNormalSoundHook`):** Filter gunshots, footsteps, explosions, and Physics Gun sounds so you only hear your own dimension.
6. **Mode Gating:** Active in Sandbox / Trade / Idle / Low-Pop Freedom; automatically merges everyone to Dimension 1 in competitive/objective modes.

---

## Priority 2 — Live Weapon Forge (`!forge`)
**Status:** Completed (`weapon_forge.sp` — projectile overrides, homing, lifesteal, on-hit effects, SQLite community recipes, x10/Randomizer auto-pause)
- Interactive menu using `TF2Attributes` to customize weapons live in Sandbox (projectile type overrides, knockback, blast radius, lifesteal, clip/reload, custom trails) with strict crash-safe clamps.
- SQLite recipe saving & community sharing (like `!bp` / `!publish` for custom weapons).
- Automatically pauses when `tf2x10` or `randomizer` is active so attributes never stack dangerously.

---

## Priority 2.5 — Physical G-Bombs Style Nuke (`!nuke`)
**Status:** Completed (`sandbox_nuke.sp` — upright concrete pipe physics hull + 2.8x `atom_bomb.mdl`, `E`/`+use`/`!armnuke`, gunshot trigger, mushroom cloud, Blueprint-compatible `env_physexplosion`, fallout haze)
- Heavy `prop_physics_override` bomb (uses stock TF2 `models/props_td/atom_bomb.mdl` by default, swappable to a custom G-Bombs `.mdl` anytime) that can be carried with the Physics Gun or loaded into vehicles.
- Press **`+use` (`E`)** near it to arm a 10s countdown with rising alarms, flashing red glow, and floating 3D countdown annotation.
- **Unstable Trigger:** Shooting it before it's armed (~250 HP) causes sparks/smoke and premature detonation.
- **Detonation Spectacle:** Blinding white flash, massive `env_shake` earthquake, multi-stage rising mushroom cloud + expanding shockwave ring that vaporizes players & flings physics props across the active dimension, followed by a brief scorched orange fallout aftermath.

---

## Priority 3 — Momentum-Preserving Portal Gun (`!portal`)
- Fire Blue & Orange portals onto any wall, floor, or ceiling using stock TF2 ring particles (`TE_SetupBeamRingPoint`).
- Preserves and transforms full velocity vectors across surface normals (fall into floor portal → launch out of wall portal).
- Teleports players, rockets, pipes, flares, arrows, and `prop_physics` seamlessly.

---

## Priority 4 — Sandbox Wiremod-Lite & 3D Hologram Signs
- **3D Signs (`!sign <text>`):** Native TF2 `point_worldtext` floating signs saved inside `SaveSystem` & Community Blueprints.
- **Wireable Props (`!wire`):** Link buttons/pressure plates to sliding doors, Jump Pads, Soundboard triggers, or Destructible Explosive Barrels.
- **Destructible Siege Props (`!destruct` / `!explosive` / `!siegemode`):** Opt-in breakable props with HP bars, spark hits, chain-reaction explosions, and optional auto-rebuild.

---

## Priority 5 — Black Hole Launcher & Sweeping Laser Bosses
- **Black Hole (`!blackhole` / `!bh`):** **Completed** (`blackhole.sp` — swirling dark-purple singularity pulling players, projectiles, and physics props before supernova collapse; dimension-safe & mode-gated).
- **Boss Director Laser Beams:** Rotating `env_beam` + raytrace sweep attacks that players must jump/duck over.

---

## Priority 6 — Surf / Deathrun Ghost Racing & Two-Way Discord Chaos Director
- **Ghost Replays:** Record player PB runs (origin/angles at 20 Hz into SQLite) and replay as a `SetTransmit`-private translucent ghost.
- **Discord Chaos Director:** Trigger Sandbox mini-events or boss spawns directly from Discord via `SteamWorks`.
