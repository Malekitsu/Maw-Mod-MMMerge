-- zzzzzzMaw_SpellTweaks.lua -- a spell change for testing, kept out of the
-- stock MAW files so this file can simply be deleted again.
--
-- Fire Spike: casting with the maximum number of spikes already out
--    (5 Expert, 7 Master, 9 Grandmaster -- the engine's numbers, mm8.exe
--    0x426668) removes your oldest spike instead of failing the spell. The
--    engine counts a caster's spikes as map objects with Type ~= 0,
--    Spell == 7 and Owner == player index * 8 + 4 (0x426697-0x4266D7), so
--    this counts the same way, just before the engine does.

local SPIKE_MAX = {[1] = 3, [2] = 5, [3] = 7, [4] = 9}	-- by mastery, as in mm8.exe
local FIRE_SPIKE = 7

-- Fire Spike: make room by removing the caster's oldest spike
function events.PlayerCastSpell(t)
	if t.Handled or t.SpellId ~= FIRE_SPIKE or t.CurseInterrupt then
		return
	end
	local max = SPIKE_MAX[t.Mastery]
	if not max then
		return
	end
	-- only when the cast will go through, so a failed cast doesn't cost a spike
	if not t.IsSpellScroll and t.Player.SP < (t.SPCost or 0) then
		return
	end

	local owner = t.PlayerIndex*8 + 4
	local spikes = {}
	for i = 0, Map.Objects.High do
		local obj = Map.Objects[i]
		if obj.Type ~= 0 and obj.Spell == FIRE_SPIKE and obj.Owner == owner then
			spikes[#spikes + 1] = obj
		end
	end
	-- oldest first (Age grows while an object exists); remove enough to leave
	-- room for one more, also when there are more than the maximum
	table.sort(spikes, function(a, b) return a.Age > b.Age end)
	for i = 1, #spikes - max + 1 do
		spikes[i].Type = 0
		spikes[i].TypeIndex = 0
	end
end
