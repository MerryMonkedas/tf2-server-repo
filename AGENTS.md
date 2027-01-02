# TF2 Multi-Mode & Sandbox Server (`tf2-server-repo`)

This repository contains the SourceMod 1.13 plugins, custom C++17 extension (`forge_native`), gamemode configs, Web Portal (`docs/`), and CI/CD deployment pipeline for **[AU] The Forge** (32-bit Linux `srcds_linux` on Pterodactyl, 66.67 tick).

---

## 1. Compiling & Deploying (Mandatory Workflow)

- **Plugins CI** ([.github/workflows/build-plugins.yml](.github/workflows/build-plugins.yml)): Compiles modified top-level `.sp` files in `addons/sourcemod/scripting/` with SourceMod 1.13 `spcomp -E -w234` (warnings treated as errors) and SFTP-deploys to Pterodactyl on every push to `main`.
- **C++ Extension CI** ([.github/workflows/build-extension.yml](.github/workflows/build-extension.yml)): Builds 32-bit C++17 `forge_native.ext.2.tf2.so` (+ static `libopus 1.5.2`) on pushes to `extensions_src/forge_native/**`. Requires a TF2 server restart to load a new `.so`.
- **GitHub Pages CI** ([.github/workflows/deploy-pages.yml](.github/workflows/deploy-pages.yml)): Manual-only (`workflow_dispatch`) for `docs/index.html`, `docs/studio.html`, `docs/forge.html`, `docs/radio.html`, `docs/join.html`.

### Local Compile Check (Windows PowerShell 5.1)
Always compile-verify every modified plugin before committing. Local `halflife.inc(668)` emits warning 234 on `1.13.0.7503` (patched in CI), so compile locally without `-E -w234` and confirm **0 errors and 0 warnings in plugin code**:
```powershell
.\addons\sourcemod\scripting\spcomp64.exe addons\sourcemod\scripting\<plugin>.sp -i addons\sourcemod\scripting\include -o "$env:TEMP\<plugin>.smx"
```
*(On Windows PowerShell 5.1, use `;` and check `$LASTEXITCODE` instead of `&&`.)*

---

## 2. Files to NEVER Commit

Never stage or commit local/secret/untracked files:
- `cfg/sourcemod/server_webhooks.cfg` (Discord webhook URLs & Bot Token — server-only)
- `maps/`, `*.nav` (large files belong on VPS/FastDL, not Git)
- `extensions/`, `CommandDump.txt`, `*.xlsx`, `maplist*.txt`, `friendlyfire*`, `TF2server.code-workspace`, `gbombs/`, `portalmod_gun_server_files/`

---

## 3. Core Architecture & Key Modules

| Component | Role |
| --- | --- |
| `extensions_src/forge_native/` | Custom C++17 SourceMod extension v1.4.0: `dim_transmit`, `vphysics_bridge`, `voice_dsp` (off-thread 40kbps CBR Opus DJ), `spatial_bridge`, `async_bridge` (off-thread atomic writes + UDP IPC), `stability_guard` (`!perf`/`!health`), `havok_joints` (welds/motors/rotors), `nav_pathfinder` (TF2 `.nav` binary parser + A* street routing). |
| `server_core.sp` | Central mode resolver (`Core_GetActiveMode`, `Core_IsLowPopActive`), Grapple/x10/Randomizer rules & votes, SteamWorks Game Description, `!help`, `!welcome`, `!tpa`, `!speed`, `!discord`, rotating tips, VIP/Admin fun commands. |
| `TF2MultiMode.sp` | Tiered Gamemode → Map RTV & `!nominate` voting and dynamic mode plugin/config loading via `addons/sourcemod/configs/gamemodes.cfg`. |
| `dimensions.sp` | Parallel Sandbox Dimensions (`!dim`, `!dim private`, `!dim invite`) with `forge_native` `SetTransmit`, `PassServerEntityFilter`, `CCollisionEvent::ShouldCollide`, combat & audio isolation. |
| `weapon_forge.sp` | Live Weapon Forge (`!forge`, `!forgepublish`, Web Forge 1-to-1 parity via `docs/forge.html`) — projectile overrides, homing (admin-only), 14 perks, 8 custom projectile models, tiny-player damage lock (`< 0.75x`), SQLite community recipes, auto-pauses during x10/Randomizer. |
| `sandbox_vehicles_custom.sp` | Phase 1 Havok Multi-Part Vehicles (`!heli`, `!truck`, `!vbuild`, `!seat`, `[R]` self-righting flip, `E` mount via `voicemenu 0 0`). |
| `sandbox_destructible.sp` | Phase 2 Real-Time Havok Destructible Structures (`!structure`, `!tower`, `!bridge`, `!fort`) using `1.0x` native large stock models flush at `z=0`. |
| `sandbox_living_city.sp` | Phase 3 Living City AI & GTA 5-Star Wanted System (`*bigcity*` Sandbox) — Patrol Helicopters (3500 HP), `.nav` A* street-routing Pursuit Turret Trucks (1800 HP), Recon Drones (900 HP), quiet audio, client-only alerts, PhysGun-blocked. |
| `TF2Sandbox*.sp` | Sandbox core, Physics Gun, Tool Gun, Contraptions (Thrusters/Balloons/Welds/Ropes/Springs), Cameras, Teleporter, SaveSystem + Community Blueprints (`!bp`, `!publish`). |
| `sandbox_nuke.sp` / `blackhole.sp` / `sandbox_portalgun.sp` / `sandbox_chaos.sp` / `sandbox_events.sp` / `sandbox_atmosphere.sp` | Physical G-Bombs style Nuke (`!nuke`), Black Hole Launcher (`!blackhole`), Momentum-Preserving Portal Gun (`!portal`), Chaos Roulette (`!chaos`), Micro-Events (`!fevent`), VScript Fog Atmospheres (`!weather`). |
| `forge_economy.sp` / `forge_radio.sp` / `forge_native_tools.sp` | Credits/XP/Shop (`!shop`), Live YouTube/SoundCloud Opus DJ (`!dj`, `scripts/forge_dj_daemon.py`), and C++ perf/health diagnostics (`!perf`). |
| `tf2itemplugin_cosmetics.sp` / `tf2itemplugin_weapons.sp` | `/hats`, `/weapons`, Any-Hat & Any-Weapon equippers, Web Studio live sync (`docs/studio.html`), SQLite auto-save. |
| `fun_extras.sp` / `boss_director.sp` / `stac.sp` / `server_discord.sp` | Kill Effects, Homing, Multi-Jump, Killstreaks, Yeet Ragdolls, Jump Pads, Soundboard, 3D AFK; Multi-phase mutant bosses; Mode-aware zero-false-ban StAC; Discord webhooks & live status embed. |

---

## 4. Coding Conventions & Battle-Tested Gotchas

- **Mode Gating:** Gameplay-altering toys must respect `server_core` and stay disabled in competitive/objective modes (`deathrun`, `prophunt`, `microtf2`, `smashbros`, `surf`). Purely cosmetic/social features work everywhere.
- **`tf_ragdoll` Player Prop:** Modern TF2 uses `m_hPlayer` (`GetEntPropEnt` / `SetEntPropEnt`), not `m_iPlayerIndex` — always check `HasEntProp(..., "m_hPlayer")` first.
- **`prop_dynamic_override` Damage:** Defaults to `m_takedamage = 0` — set `m_takedamage = 2`, `m_iHealth = 99999`, `m_iMaxHealth = 99999`, `m_CollisionGroup = 0`; never set `m_bGlowEnabled` on `prop_dynamic`.
- **`prop_physics_override` Scale & Hiding:** `modelscale > 1.0` scales visuals only, not the `.phy` hull (use `1.0x` native models); hide with `EF_NODRAW` (`m_fEffects |= 32`), not `RENDER_NONE`.
- **TF2 `E` Key:** Sends `voicemenu 0 0` ("MEDIC!"), not `IN_USE`.
- **`tf_econ_data` Offset Gotcha:** Never call `TF2Econ_GetEquipRegionMask` (throws `Invalid address 0x8`); use `TF2Econ_GetItemDefinitionString`.
- **Zero-FastDL & Public Polish:** Prefer 100% stock TF2 assets where possible and keep all chat/HUD text clean for public players.
