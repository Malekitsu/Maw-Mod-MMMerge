-- zzzzzzMaw_SightGate.lua -- Austerity: Spirit Lash, Immolation and Whirlwind only hurt monsters
-- that can see the party. Other modes unchanged. Delete this file to undo it.
--
-- The check is the engine's own: mm8.exe 0x40788f, fastcall(pid1, pid2), nonzero when the line
-- between the two is clear. Monster AI calls it with (monster, party) to notice the party
-- (0x401940) and between monsters to pick targets (0x4013a8). It doesn't care which way the
-- monster faces, so fleeing or turned monsters still count. A monster behind a wall takes 0.
--
-- The stage sits just ahead of "friendly-fire-zero", so the whole hit is zeroed (spellstrike's
-- weapon part and the other additions included) and a zeroed hit doesn't leech.

local SIGHT = 0x40788f
local PARTY_PID = 4		-- (character 0 << 3) | 4

local GATED_SPELLS = {
	[const.Spells.Immolation] = true,
	[const.Spells.SpiritLash] = true,
}

local function seesParty(monIndex)
	return mem.call(SIGHT, 2, monIndex*8 + 3, PARTY_PID) ~= 0
end

local function stage_sightGate(t)
	if not (vars and vars.AusterityMode) or not t.Result or t.Result <= 0 then
		return
	end
	local data = t.Hit
	if not (data and data.Player) or not t.MonsterIndex then
		return
	end
	local gated = (data.Object and data.Spell and GATED_SPELLS[data.Spell])
		or (t.MeleeAbilityMulti and data.Object == nil)	-- Whirlwind's engine melee hits
	if gated and not seesParty(t.MonsterIndex) then
		t.Result = 0
	end
end

local Damage = MawCore and MawCore.Damage
if Damage and Damage.pipe then
	Damage.pipe:addStage("sight-gate", "before", "friendly-fire-zero")
	Damage.pipe:on("sight-gate", "SightGate", stage_sightGate)
end
