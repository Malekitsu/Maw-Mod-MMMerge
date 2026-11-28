-- zzzzzzMaw_Unarmed.lua -- Austerity: bare-handed melee damage x (1 + 4% per trained Unarmed rank).
-- Other modes unchanged. Kept out of the stock MAW files: delete this file to undo it.
--
-- Bare-handed = nothing in either hand (no weapon, no shield), Unarmed at Novice or better,
-- not a dragon (dragons have their own fang damage). The rank is the trained Unarmed level,
-- without item bonuses. A Grandmaster staff with Unarmed does not count: it already adds
-- Unarmed on top of the staff's item-level damage.
--
-- It multiplies MAW's melee damage rows (CalcStatBonusByItems for MeleeDamageMin/Max, the
-- handler in zzMaw-Items.lua that hands the game its numbers), so the character sheet,
-- the hits and spellstrike's weapon part all use it. This file loads after zzMaw-Items.lua.

local PER_RANK = 0.04

function MawUnarmedBareMult(pl)
	if not (vars and vars.AusterityMode) or not pl or pl:GetActiveItem(0) or pl:GetActiveItem(1) then
		return 1
	end
	local portrait = Game.CharacterPortraits[pl.Face]
	if portrait and portrait.Race == const.Race.Dragon then
		return 1
	end
	local s, m = SplitSkill(pl.Skills[const.Skills.Unarmed])
	if m < 1 or s <= 0 then
		return 1
	end
	return 1 + PER_RANK*s
end

function events.CalcStatBonusByItems(t)
	if t.Stat ~= const.Stats.MeleeDamageMin and t.Stat ~= const.Stats.MeleeDamageMax then
		return
	end
	local mult = MawUnarmedBareMult(t.Player)
	if mult > 1 then
		t.Result = math.round(t.Result*mult)
	end
end

function events.BuildSkillInformationBox(t)
	if t.Skill ~= const.Skills.Unarmed or not (vars and vars.AusterityMode) then
		return
	end
	local line = ("\n\nBare-handed (nothing in either hand): melee damage x(1 + %d%% per trained Unarmed rank)."):format(PER_RANK*100)
	local mult = MawUnarmedBareMult(t.Player)
	if mult > 1 then
		line = line .. (" Now x%.2f."):format(mult)
	end
	t.ExtraText = (t.ExtraText or "") .. line
end
