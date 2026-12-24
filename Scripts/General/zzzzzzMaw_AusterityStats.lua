-- zzzzzzMaw_AusterityStats.lua -- Austerity: stat and enchant rebalance. Other modes are untouched.
--
-- What changes, and where it is applied:
--   * HP and SP enchants are worth S.HPSP_MULT times as much: normal items and artifacts
--     (Formulas.vitalityEnchantPower, overridden below), and the average character in the
--     model (Estimates.lua computeHealth/computeMana), so monsters keep up.
--   * AC enchants x S.AC_MULT (zzMaw-Items.lua collectEnchant), and artifacts' AC bonus too
--     where the artifact rework (zzzzzzMaw_ArtifactRework.lua) is installed. Armor skill still
--     multiplies only the armor pieces' own AC.
--   * Luck adds Luck/S.LUCK_RES_DIVISOR to every resistance instead of its statistic effect
--     (Luck/5) (zzMaw-Items.lua addLuckRes, Estimates.lua estimateResistance).
--   * Accuracy adds Accuracy/S.ACC_ATTACK_DIVISOR to melee and ranged attack instead of
--     Accuracy/5 (zzMaw-Items.lua addAccuracyAttack). The model's expected attack moves the
--     same way, so an average character still hits 75% at par and the hit chance is
--     re-centred on it (Estimates.lua getPlayerEstimatedAttack).
--   * Resistances: there is no separate % resist enchant any more. A resistance enchant
--     (Bonus 11-16) is a + resistance: it adds to the resistance stat, stacks across items
--     and is multiplied by body-armor skill like any + resistance. A resistance that covers
--     ONE element -- the regular resistance enchants, the "+X Fire Resistance" special and an
--     artifact with exactly one resistance -- also gives the old item reduction (damage /
--     (1 + v/100)) at v = S.PCT_MULT x value^S.PCT_POW; only the best item per element
--     counts for it, as before. Multi-element resistances give the + part only.
--     (zzMaw-Items.lua collectEnchant, collectEquipEffects, collectArtifactBonuses;
--     Estimates.lua estimateResistance/estimateEnchantResistance; Tooltip.lua shows both.)
--   * The +Mind and Body resistance special enchant (79) is worth S.MIND_BODY_MULT times
--     as much (zzMaw-Items.lua collectEquipEffects and its tooltip line).
--   * Where the artifact rework (zzzzzzMaw_ArtifactRework.lua) is installed, an artifact with
--     resistances on two or more elements gets them x S.MULTI_RES_ARTIFACT_MULT (rings still
--     halve them first), so they sit closer to the several-element resistance specials.

MawAusterityStats = MawAusterityStats or {}
local S = MawAusterityStats

S.HPSP_MULT = 2
S.AC_MULT = 2
S.LUCK_RES_DIVISOR = 1
S.ACC_ATTACK_DIVISOR = 2
S.PCT_MULT = 3
S.PCT_POW = 0.5
S.MIND_BODY_MULT = 2
S.MIND_BODY_ENCHANT = 79
S.MULTI_RES_ARTIFACT_MULT = 2	-- artifact resistances on two or more elements

function S.on()
	return vars ~= nil and vars.AusterityMode == true
end

-- the item reduction a one-element resistance of this value gives
function S.pctPart(value)
	if not value or value <= 0 then
		return 0
	end
	return S.PCT_MULT*value^S.PCT_POW
end

function S.luckResistance(luck)
	return math.floor(luck/S.LUCK_RES_DIVISOR)
end

function S.accuracyAttack(accuracy)
	return math.floor(accuracy/S.ACC_ATTACK_DIVISOR)
end

-- resistance keys of const.Stats (FireResistance..BodyResistance)
function S.isResistanceStat(stat)
	local last = const.Stats.BodyResistance or const.Stats.PoisonResistance
	return stat >= const.Stats.FireResistance and stat <= last
end

local F = MawCore.Formulas

local origVitality = F.vitalityEnchantPower
function F.vitalityEnchantPower(roll, slotMult)
	local value = origVitality(roll, slotMult)
	if S.on() then
		value = value*S.HPSP_MULT
	end
	return value
end

-- stat window: what Accuracy and Luck now give (appended to zzMaw_StatTooltip.lua's text)
function events.BuildStatInformationBox(t)
	if not S.on() or not t.Text then
		return
	end
	local i = Game.CurrentPlayer
	if i < 0 or i > Party.High then
		return
	end
	local pl = Party[i]
	if t.Stat == 4 then
		t.Text = t.Text .. "\n\nAttack from Accuracy: +" .. S.accuracyAttack(pl:GetAccuracy())
	elseif t.Stat == 6 then
		t.Text = t.Text .. "\n\nAll resistances from Luck: +" .. S.luckResistance(pl:GetLuck())
	end
end
