# TF2 Multi-Mode & Sandbox Server (`tf2-server-repo`)

This repository contains the SourceMod 1.13 plugins, gamemode configs, and CI/CD deployment pipeline for **[AU] Monkedas Multi-Mode & Sandbox** (Linux TF2 SRCDS on Pterodactyl, 66.67 tick).

---

## 1. Compiling & Deploying (Mandatory Workflow)

Every top-level `.sp` file in `addons/sourcemod/scripting/` is compiled by GitHub Actions ([.github/workflows/build-plugins.yml](.github/workflows/build-plugins.yml)) using SourceMod 1.13 `spcomp` with **`-E -w234`** (warnings treated as errors) and automatically SFTP-deployed to Pterodactyl on every push to `main`.

### Local Compile Check (Windows)
Always compile-verify every modified plugin with **0 errors and 0 warnings** before committing:
```powershell
.\addons\sourcemod\scripting\spcomp64.exe addons\sourcemod\scripting\<plugin>.sp -i addons\sourcemod\scripting\include -E -w234 -o "$env:TEMP\<plugin>.smx"
```
*(On Windows PowerShell 5.1, use `;` and check `$LASTEXITCODE` instead of `&&`.)*

### CI Routing Notes
- **Mode-isolated plugins** automatically move to `plugins/disabled/modes/` and are loaded/unloaded dynamically by `TF2MultiMode.sp` via `addons/sourcemod/configs/gamemodes.cfg`:
  - `bowling.smx`, `deathrun.smx`, `dodgeball.smx`, `JailbreakFromScratch*.smx`, `microtf2.smx`, `smashbros.smx`, `tfdb_*.smx`
- **Support files synced by CI SFTP:** `addons/sourcemod/data/microtf2/*`, `addons/sourcemod/gamedata/microtf2.txt`, `addons/sourcemod/gamedata/dimensions.txt`, `addons/sourcemod/translations/microtf2.phrases.txt`, `addons/sourcemod/configs/bowling/maps.cfg`, `addons/sourcemod/configs/gamemodes.cfg`, `cfg/gamemodes/*.cfg`.
- **GitHub Pages** ([.github/workflows/deploy-pages.yml](.github/workflows/deploy-pages.yml) for `docs/join.html`) is manual-only (`workflow_dispatch`).

---

## 2. Files to NEVER Commit

Never stage or commit local/secret/untracked files:
- `cfg/sourcemod/server_webhooks.cfg` (Discord webhook URLs & Bot Token — server-only)
- `maps/` (large `.bsp` files belong on VPS/FastDL, not Git)
- `extensions/`, `CommandDump.txt`, `*.xlsx`, `maplist*.txt`, `friendlyfire*`, `TF2server.code-workspace`

---

## 3. Core Architecture & Key Plugins

| Plugin | Role |
| --- | --- |
| `server_core.sp` | Central mode resolver (`Core_GetActiveMode`, `Core_IsLowPopActive`), Grapple/x10/Randomizer rules & votes, dynamic SteamWorks Game Description, `!help`, `!tpa`, `!speed`, `!discord`/`!steam`, rotating chat adverts, VIP/Admin fun commands. |
| `TF2MultiMode.sp` | Tiered Gamemode → Map RTV voting and dynamic mode plugin/config loading using `addons/sourcemod/configs/gamemodes.cfg`. |
| `stac.sp` | Steph's AntiCheat with mode-aware **zero-false-ban** profiles (`ApplySafeStacModeProfile` in `stac.sp`). Bare minimum in Sandbox, Low-Pop, WarioWare, Smash Bros, and Bowling (`stac_work_with_sv_cheats 1` on WarioWare & Bowling). |
| `server_discord.sp` | Discord webhooks (`#anticheat-logs`, `#server-events`, `#admin-alerts`, `#sandbox-blueprints`) + in-place live Server Status embed via Bot Token + `!status` bridge. |
| `tf2itemplugin_cosmetics.sp` | `/hats` manager + Any-Hat Equipper & Search (`tf2itemplugin_cosmetics_anyhat.sp`), SQLite auto-save on edits/disconnect, medal exclusion, cosmetic-only Unusual filter, stale-edict auto-refresh. |
| `tf2itemplugin_weapons.sp` | `/weapons` War Paint / Unusual / Killstreak manager with stale-edict auto-refresh. |
| `TF2Sandbox*.sp` | Sandbox core, Physics Gun (`DisableMotion` while holding `prop_physics`), Tool Gun, Teleporter, and SaveSystem + SQLite Community Blueprints (`!bp`, `!publish`, `!bpdelete`). |
| `fun_extras.sp` | Homing projectiles (`!homing`), Multi-Jump (`!multijump`), Pro Killstreaks (`!ks`), Yeet Ragdolls (`!ragdoll`), Jump Pads (`!jumppad`), Stock TF2 Soundboard (`!vo`, no cooldown for admins), Floating 3D AFK (`!afk [reason]`). |
| `l4d2_toys.sp` | `[Extra Toys]` — Kill Effects (dissolve, gold/ice statues), Ammo Boxes, wearable Heal Pack & Jukebox, Airstrike. |
| `boss_director.sp` | Multi-phase mutant bosses, live Boss HP HUD (skips Merasmus), real Skeleton King. |
| `smashbros.sp` | Super Smash Bros (`sb_*`) — Damage %, weapon-power knockback, zero-KB DoT, Smash Hitstun double-jump lockout, stock-safe ring-outs/suicide, `sv_airaccelerate 3`, no fall damage, grapple blocked. |
| `bowling.sp` | TF2 Bowling (`bowl_*`) — Native `TF2Items` + silent `sv_cheats` toggle for pin bot spawning. |
| `dimensions.sp` | Parallel Sandbox Dimensions (`!dim`, `!dim private`, `!dim invite`) with `SetTransmit`, `PassServerEntityFilter`, `CCollisionEvent::ShouldCollide`, combat & audio isolation. |
| `weapon_forge.sp` | Live Weapon Forge (`!forge`, `!forgepublish`) — real-time projectile overrides, homing, damage/knockback/lifesteal/on-hit effects, SQLite community recipes, auto-pauses during x10/Randomizer. |
| `sandbox_nuke.sp` | Physical G-Bombs style nuke (`!nuke`, `E`/`+use`/`!armnuke`) — Physics Gun grabbable, gunshot detonation, towering mushroom cloud, Blueprint-compatible `env_physexplosion`, persistent fallout haze. |
| `blackhole.sp` | Black Hole Launcher (`!blackhole` / `!bh`) — swirling gravitational vortex pulling players, projectiles, and physics props before supernova collapse (dimension-safe & mode-gated). |
| `fastdl_trigger.sp` | `sm_syncfastdl` host trigger + throttled progress monitor. |

---

## 4. Coding Conventions & Known Gotchas

- **Mode Gating:** Gameplay-altering toys (noclip, homing, multijump, jump pads, RTD, grappling hooks, Extra Toys) must respect `server_core` and stay disabled in competitive/objective modes: `deathrun`, `prophunt`, `vsh`, `dodgeball`, `jailbreak`, `microtf2`, `zi`, `smashbros`, `bowling`, `surf`. Purely cosmetic/social features (`!ks`, `!ragdoll`, `!vo`, `!afk`) work everywhere.
- **Zero-FastDL First:** Prefer 100% stock TF2 models, particles, and sounds for new features so players join without extra downloads.
- **Public-Facing Polish:** Keep all chat messages, menus, and HUD text clean for public players (no internal/dev jargon like "No FastDL" or "WIP").
- **`tf_econ_data` Offset Gotcha:** Do **not** call `TF2Econ_GetEquipRegionMask` (its gamedata offset is outdated on current TF2 and throws `Invalid address 0x8`). Use `TF2Econ_GetItemDefinitionString` for KeyValues lookups instead.
- **Linux Case Sensitivity:** The production server runs Linux — avoid creating `.sp` files that differ only by capitalization from existing plugins on the server.
- **Map List Order:** Keep map lists in `addons/sourcemod/configs/gamemodes.cfg` alphabetized; exclude `jump_*` and `mge_*` maps.
