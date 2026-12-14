# MawCore — the Maw greenfield core

The clean structure the legacy mod gets migrated into, one system at a time
(strangler pattern). Full context: `GREENFIELD.md` at the repo root.
**`NOTES.md` (next to this file) holds the traps and the "why does it look
like this" behind the migrated code** — the source files only point at it.

## Decisions in force (2026-08-04)

- **Same repo, side by side.** Legacy mod keeps running; systems migrate one at
  a time and their legacy counterparts get deleted when the replacement takes over.
- **Clean break on saves.** The finished greenfield requires a new game.
- **Multiplayer in scope (2026-09-08).** `Sync.lua` owns the host/client
  question and the host-owned game state; the damage pipeline publishes its
  final result as the `MawMonsterDamage` event, which the base multiplayer
  module consumes instead of hooking the engine event itself.

## Load path

```
Scripts/General/zzzzzMaw_Core.lua      five z's -> loads after everything legacy
  -> require "MawCoreMain"             defines everything, in the order of ONE list
  -> MawCore.start()                   activates modules, same order
```

Load order inside the core is the `MawCore.ModuleOrder` list in
`MawCoreMain.lua` — never filenames, never extra z's.

## Files

| File | Owns |
|---|---|
| `Engine.lua` | the Tier-4 boundary: **only file allowed to use `mem.*`, raw addresses, struct offsets**; named address table + patch ledger |
| `Fixes.lua` | port of `MAW_Fixes.dll` (skill-hint format, recovery floor 30→1, mm8.ini fix) so the DLL could be deleted; backpack item limit (all 138 item records, at most 122 backpack items) |
| `SpecialItems.lua` | what shops do with quest and special items (the merge refuses Value 0 / Material 3 for every service): identify and repair always; sell once the item has a price and no quest needs it (quest bits in `QuestBound`), unique re-issuable items once per game; the engine side is `Engine.setShopItemFilter` |
| `Formulas.lua` | single source for gameplay formulas that appear at an effect site AND a display site (leeches, regen rates, reduction %); pure value-in/value-out functions — effect code and tooltips both call these instead of keeping private copies |
| `Classes.lua` | the custom class registry: class id lists (published as the legacy `dkClass`/`shamanClass`/… globals) + the presentation swap `checkSkills` runs; first batch of the zzClasses content port |
| `Skills.lua` | port of `Skillz.dll`, stage 1: storage, engine GetSkill, bonus clamp, persistence, mastery tables, full `Skillz.*` API + legacy DLL bridge — **bridges to the DLL if `ExeMods/Skillz.dll` exists** |
| `SkillTooltip.lua` | per-player skill tooltip text (`SKILL_TOOLTIPS.md`): `getTooltipText(pl, skillId)` + per-(skill, part) dynamic builders — replaces the legacy Tick handlers that rewrote the global desc store for the current player |
| `SkillsUI.lua` | `Skillz.dll` stage 2: char-screen rows for extended skills, skill hints (text from `SkillTooltip`), house Learn-Skills integration (see `SKILLZ_PORT.md` engineering notes) |
| `TrainerHint.lua` | optional block appended to the skill tooltip (after the bonus line) naming the nearest trainer for the next mastery, or "Grand Master reached." Sources: the NPCs' teacher topics (`Game.NPC` events → `Game.TeacherTopics`), teachers moved by `zzMAW_MoveTrainers.lua` (`MawTrainerMoves`). "Nearest" is ranked: (1) the party's map (in a dungeon also the outdoor map it came from, `vars.LastOutdoorMap`), (2) maps one step away on foot (`Game.OutdoorTravels`) or by coach/boat (`Game.TransportIndex`/`TransportLocations`), (3) the rest of the continent, (4) everywhere else. Off unless the per-save MAW setting "Trainer Hints" is ON. Index and map links are rebuilt on every map load |
| `Pipeline.lua` | ordered named-stage chains — the replacement for N anonymous event handlers (damage is the first pipeline) |
| `MonsterHP.lua` | real monster HP beyond the engine's 16-bit cap: per-map ledger (`mapvars.MawMonsterHP`), engine keeps a capped proxy; registered via `MawSetMonsterHP` at the recalc/spawn sites, applied by the pipeline's `monster-hp` stage (see `DAMAGE_PIPELINE.md` "MonsterHP") |
| `MonsterAttackSpeed.lua` | per-monster attack speed multiplier (`mapvars.MawAttackSpeed`, set via `MawSetMonsterAttackSpeed(mon, mult)`): scales the engine's own progress on `CurrentActionStep` during attack states (animation and hit timing together) and divides the recovery set at each attack start; synced with `mawmapvarsend` |
| `Damage.lua` | both damage pipelines (`DAMAGE_PIPELINE.md`): `CalcDamageToMonster` (30 stages) and `CalcDamageToPlayer` (8 stages), all legacy handlers as named stages; registered per playthrough by `Scripts/Global/zzzzzMaw_Damage.lua` |
| `MeleeSchool.lua` | Austerity: the Melee school. Each class line gets the one of Water/Spirit/Dark Magic none of its promotions can learn, shown as "Melee" while selected; four weapon abilities (Hamstring, Lunge, Multishot, Whirlwind) unlocked by mastery, cast through four slots of that school, caught first in `PlayerCastSpell`; stages `melee-school` (after `weapon-recompute`) and `melee-exposed` (player pipeline); Whirlwind hits through `Engine.hitMonsterFromPlayer` |
| `WeatherFX.lua` | rain and snow as world-space particles drawn in `PostRender` with the engine's depth formula, so terrain, models and sprites hide them; `General/Weather.lua` decides when (`show`/`setOpacity`/`hide`); camera and D3D calls go through `Engine.readOutdoorView`/`Engine.drawBlendedTLTriangles` |
| `Scheduler.lua` | one `events.Tick`; named tasks at real-time intervals (game-time stays with MMExtension's `Timer`/`RefillTimer`) |
| `ItemFields.lua` | the item struct registry — the save format, with its two hazards documented |
| `Tooltip.lua` | item tooltips — ONE `BuildItemInformationBox` handler running 13 named ordered sections, whose bodies (moved verbatim from the legacy files) live in this file |
| `Save.lua` | `vars.MawCore` namespace + the clean-break version stamp |
| `Sync.lua` | multiplayer: `inGame/isHost/isClient`, the host-owned game state list (`GameStateVars`, `GameStateGame`) mirrored to clients at join (`GatherGameData`/`ProcessGameData`) and live (`MawGameState` questdata, host-side change detection every 2 s) |

## The two rules

1. **Loading defines, `start()` activates.** No module registers events, applies
   patches, or touches game state at load time.
2. **Only `Engine.lua` touches the engine.** Everything else asks it for a named
   function. Every patch goes through `Engine.patch` so the ledger stays complete.

Everything registered anywhere carries a **unique string id** — that's what makes
`describe()` output readable and single handlers replaceable during migration.

## Migration status

Live: `Fixes` (DLL patches), `Formulas` (shared effect/display formulas —
also used by legacy files), `Skills`/`SkillsUI` (Skillz port), `Damage`
(the CalcDamageToMonster pipeline), `MonsterHP`, `SkillTooltip` (skill
hints), `TrainerHint` (opt-in appended trainer hint), `Tooltip` (all 13 item-tooltip sections), `Scheduler` (27 named
tasks — every top-level Tick handler from the General/ mod files, bodies
still in their home files, all at 0ms pending an interval-tuning pass;
raw `events.Tick` remains only in sync files, self-removing transients,
and Global/ scripts). Still idle: `ItemFields` (no fields registered).

## Console inspection (in-game)

```lua
print(MawCore.Scheduler.describe())
print(MawCore.Tooltip.describe())
print(MawCore.SkillTooltip.describe())
print(MawCore.TrainerHint.describe())
print(MawCore.Engine.describe())
print(MawCore.ItemFields.describe())
print(MawCore.WeatherFX.describe())
```
