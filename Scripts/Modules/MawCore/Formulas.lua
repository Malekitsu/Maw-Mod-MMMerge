-- Formulas.lua -- gameplay formulas shared by the code that APPLIES them
-- and the tooltips that PRINT them. Pure functions, no state.
-- Rationale and the two curves that must not be merged: NOTES.md.

local Formulas = {}
MawCore.Formulas = Formulas

-- Real seconds in one const.Minute of game time. Durations are stored in game
-- time; tooltips show players real seconds.
Formulas.gameMinuteSeconds = 2

Formulas.ringReductionDivisor = 200

function Formulas.resistanceEnchantPower(roll, isRing)
	if isRing then
		return roll*100/Formulas.ringReductionDivisor
	end
	return roll
end

function Formulas.skillEnchantPower(roll)
	return math.ceil(math.max(roll^0.5, roll/10))
end

Formulas.vitalityEnchantHalfPoint = 50
Formulas.vitalityEnchantCap = 5
function Formulas.vitalityEnchantPower(roll, slotMult)
	local growth = roll/Formulas.vitalityEnchantHalfPoint/(slotMult or 1)
	return roll*(1 + math.min(growth, Formulas.vitalityEnchantCap))
end

-- Display % for the "divide by (1 + power/100)" reductions. decimals=2 for
-- two shown digits. Takes STORED power: run a raw ring roll through
-- resistanceEnchantPower first.
function Formulas.reductionPercent(power, decimals)
	local f = decimals == 2 and 100 or 10
	local fraction = 1 - 1/(power/100 + 1)
	return round(fraction * 100 * f) / f
end


Formulas.damageFloor = 0.01

Formulas.monsterHealthGrowthPastGear = 1.002
Formulas.monsterDamageGrowthPastGear = 1.001

Formulas.soloCoverDamageTaken = 0.5

Formulas.carnageDamageMult = 0.4

-- Retaliation damage per stack, before the monster's resistance: melee power
-- and vitality (calcPowerVitality) each shrunk by the exponent, times skill.
Formulas.retaliationExponent = 0.25
function Formulas.retaliationCoefficients(power, vitality)
	local e = Formulas.retaliationExponent
	return round(power^e), round(vitality^e)
end
function Formulas.retaliationDamage(power, vitality, skill)
	local p, v = Formulas.retaliationCoefficients(power, vitality)
	return p*v*skill
end

Formulas.armorDivisorBase = 200
Formulas.armorDivisorPerLevel = 1
function Formulas.armorDamageTaken(ac, monsterLevel)
	local divisor = Formulas.armorDivisorBase + monsterLevel*Formulas.armorDivisorPerLevel
	return 1/(ac/divisor + 1)
end

Formulas.resistanceDivisorBase = 100
Formulas.resistanceDivisorPerLevel = 2
function Formulas.resistanceDamageTaken(resistance, monsterLevel)
	local divisor = Formulas.resistanceDivisorBase + monsterLevel*Formulas.resistanceDivisorPerLevel
	return 1/(resistance/divisor + 1)
end

function Formulas.enchantResistanceDamageTaken(itemResistance)
	return 1/(itemResistance/100 + 1)
end

Formulas.speedDodgeShare = 0.5
function Formulas.chanceToBeHit(speed, monsterLevel)
	local expected = estimateStat(monsterLevel)
	return 1/(1 + speed/(100 + expected)*Formulas.speedDodgeShare)
end

-- Vitality counts physical for half, the elements for the other half.
Formulas.physicalVitalityShare = 0.5

Formulas.hitAtPar    = 0.75	--attack == expected for the monster's level
Formulas.hitMax      = 1	--reached at hitOverPar above par
Formulas.hitMin      = 0.25	--floor
Formulas.hitOverPar  = 0.5
Formulas.blessHitMin = 0.05	--Bless with no caster skill behind it
Formulas.blessHitMax = 0.10	--Bless at the buff skill cap

function Formulas.blessHitBonusForSkill(s)
	local cap = skillEffectCap.buff
	return Formulas.blessHitMin
		+ (Formulas.blessHitMax - Formulas.blessHitMin)*math.min(s or 0, cap)/cap
end

function Formulas.blessHitBonus(pl)
	if vars.MAWSETTINGS and vars.MAWSETTINGS.buffRework ~= "ON" then
		return 0
	end
	if not pl or not pl.SpellBuffs then
		return 0
	end
	local buff = pl.SpellBuffs[const.PlayerBuff.Bless]
	if not buff or buff.ExpireTime < Game.Time then
		return 0
	end
	return Formulas.blessHitBonusForSkill(getBuffSkill(const.Spells.Bless, pl))
end

--one straight line through par, clamped at both ends
function Formulas.mawHitChance(atk, monsterLevel, hitBonus)
	local expected = getPlayerEstimatedAttack(monsterLevel)
	if not expected or expected <= 0 then
		return nil
	end
	local overPar = (Formulas.hitAtPar * 10 + atk)/(expected + 10) - 1
	local slope = (Formulas.hitMax - Formulas.hitAtPar)/Formulas.hitOverPar
	return math.min(math.max(Formulas.hitAtPar + overPar*slope + (hitBonus or 0),
		Formulas.hitMin), Formulas.hitMax)
end

function Formulas.hitCapLevel(atk, hitBonus, from)
	from = math.max(from or 1, 1)
	if (Formulas.mawHitChance(atk, from, hitBonus) or 0) < Formulas.hitMax then
		return nil
	end
	local lo, hi = from, from
	repeat
		hi = hi*2 + 100
		if hi > 100000 then
			return hi
		end
	until (Formulas.mawHitChance(atk, hi, hitBonus) or 0) < Formulas.hitMax
	while hi - lo > 1 do
		local mid = math.floor((lo + hi)/2)
		if (Formulas.mawHitChance(atk, mid, hitBonus) or 0) < Formulas.hitMax then
			hi = mid
		else
			lo = mid
		end
	end
	return lo
end

--what the PlayerHitOrMiss hook rolls against; nil leaves the engine's roll
function Formulas.mawPlayerHitChance(pl, mon, range, bonus)
	local atk = (range == 0 and pl:GetMeleeAttack() or pl:GetRangedAttack()) + (bonus or 0)
	return Formulas.mawHitChance(atk, getMonsterLevel(mon), Formulas.blessHitBonus(pl))
end

-- Austerity uses its own spell damage formula (below); every other mode keeps MAW's.
-- vars is nil before a game is loaded, which counts as not Austerity.
function Formulas.austerity()
	return vars ~= nil and vars.AusterityMode == true
end

-- MAW's spell damage from Ascension (a):
--   flat part: dmgAdd  x (1 + spellAddPerSkillSq*a^2) x spellSkillBase^a
--   dice top:  diceMax x (1 + spellDicePerSkill*a) x spellSkillBase^a
Formulas.spellDicePerSkill  = 0.02
Formulas.spellAddPerSkillSq = 0.01
Formulas.spellSkillBase     = 1.02
Formulas.spellDamageMult    = 0.7

-- Austerity: spell damage from Ascension (a) and the trained level of the spell's own school (s):
--   flat part: dmgAdd  x addNorm  x (1 + addPerSkillSq*a^2) x skillBase^a
--   dice top:  diceMax x diceNorm x (1 + dicePerSkill*a) x (1 + dicePerSchool*s) x skillBase^a
-- skillBase equals the 1.015^a recovery slowdown, so per second Ascension only adds
-- the polynomial part and Ascension-heavy builds keep a steady lead instead of running away.
-- The two norms keep an even split (a = s) at MAW's damage around Ascension 45
-- (base +8% at 20 to -10% at 70, dice -16% at 20 to +13% at 70).
-- Cheap-spell boost: R = (boostRefCost/cost)^boostCostExp is how far below the reference
-- spell a cheaper spell sits on the cost curve; Ascension closes that gap, the remaining
-- gap shrinking as 1/(1 + boostRate*a), and never quite reaches it. Costs at or above the
-- reference get no boost.
Formulas.ascensionSpell = {
	dicePerSkill  = 0.02,
	dicePerSchool = 0.02,
	addPerSkillSq = 0.015,
	skillBase     = 1.015,
	addNorm       = 0.85,
	diceNorm      = 0.665,
	boostRefCost  = 30,
	boostCostExp  = 0.7,
	boostRate     = 0.035,
}

-- the Ascension part alone (the Ascension tooltip shows these)
function Formulas.spellAddAscension(a)
	if Formulas.austerity() then
		local A = Formulas.ascensionSpell
		return (1 + A.addPerSkillSq*a*a)*A.skillBase^a
	end
	return (1 + Formulas.spellAddPerSkillSq*a*a)*Formulas.spellSkillBase^a
end

function Formulas.spellDiceAscension(a)
	if Formulas.austerity() then
		local A = Formulas.ascensionSpell
		return (1 + A.dicePerSkill*a)*A.skillBase^a
	end
	return (1 + Formulas.spellDicePerSkill*a)*Formulas.spellSkillBase^a
end

function Formulas.spellAddScale(a)
	if Formulas.austerity() then
		return Formulas.ascensionSpell.addNorm*Formulas.spellAddAscension(a)
	end
	return Formulas.spellAddAscension(a)
end

-- s: trained school skill; callers without one (estimates, racial spells) get an even split
function Formulas.spellDiceScale(a, s)
	if Formulas.austerity() then
		local A = Formulas.ascensionSpell
		s = s or a
		return A.diceNorm*Formulas.spellDiceAscension(a)*(1 + A.dicePerSchool*s)
	end
	return Formulas.spellDiceAscension(a)
end

-- 1 outside Austerity
function Formulas.spellCheapBoost(a, cost)
	if not Formulas.austerity() or not cost or cost <= 0 then
		return 1
	end
	local A = Formulas.ascensionSpell
	local R = (A.boostRefCost/cost)^A.boostCostExp
	if R <= 1 then
		return 1
	end
	return R/((R - 1)/(1 + A.boostRate*a) + 1)
end

-- Focused Ascension: a character whose TRAINED Ascension is above their TRAINED
-- Meditation casts with these curves (isAscensionFocused in zzMaw-Spells.lua).
-- Base and dice grow separately so that on an ideal spell (base 3k, k per school
-- point, school = Ascension) the base stays about 1/7 of the damage. Mana puts the
-- spell's own cost in the exponent: cheap spells stay castable, expensive ones
-- price themselves out. Cast time keeps the normal 1.015^a slowdown.
--   damage: 0.7 x (dmgAdd x focusBaseScale(a) + school x die x focusDiceScale(a))
--   heals:  base x focusHealBaseScale(a) + school x scaling x focusHealDiceScale(a)
--   mana:   (cost^(a/focusCostDiv + focusCostAdd) + a^focusFlatPow/focusFlatDiv
--            + max(cost - focusCostRankOffset, 0) x a) x (1 - 0.125m)
Formulas.focusBasePow     = 3.5
Formulas.focusBaseDiv     = 2180	--a middle spell (base 3k, average roll k) is about 1/3 base
Formulas.focusDicePow     = 3	--A^3/2260: same as A^2.5/358 at Ascension 40, lower before
Formulas.focusDiceDiv     = 2260
Formulas.focusHealBasePow = 2.5
Formulas.focusHealBaseDiv = 100
Formulas.focusHealDicePow = 2.5
Formulas.focusHealDiceDiv = 1000
Formulas.focusHealDrift   = 0.997
Formulas.focusCostDiv     = 25
Formulas.focusCostAdd     = 1.2
Formulas.focusFlatPow     = 3.25
Formulas.focusFlatDiv     = 500

function Formulas.focusBaseScale(a)
	return 1 + a^Formulas.focusBasePow/Formulas.focusBaseDiv
end

function Formulas.focusDiceScale(a)
	return 1 + a^Formulas.focusDicePow/Formulas.focusDiceDiv
end

function Formulas.focusHealBaseScale(a)
	return (1 + a^Formulas.focusHealBasePow/Formulas.focusHealBaseDiv)*Formulas.focusHealDrift^a
end

function Formulas.focusHealDiceScale(a)
	return (1 + a^Formulas.focusHealDicePow/Formulas.focusHealDiceDiv)*Formulas.focusHealDrift^a
end

--focused mana cost of a spell whose normal base cost is `cost`, before Personality
Formulas.focusCostRankOffset = 2	--(cost - 2) x rank: burst isn't free at low rank; 2-mana spells pay nothing extra

function Formulas.focusMana(cost, a, m)
	if not cost or cost <= 0 then
		return 0
	end
	return (cost^(a/Formulas.focusCostDiv + Formulas.focusCostAdd) + a^Formulas.focusFlatPow/Formulas.focusFlatDiv
		+ math.max(cost - Formulas.focusCostRankOffset, 0)*a)*(1 - 0.125*(m or 0))
end

-- Ascension curves for healing spells (ascendHealingValues) and the
-- mana cost of damage / control spells (ascendSpellCosts / ascendCCSpellCosts)
function Formulas.healScalingScale(s)
	return (1 + 0.02*s)*1.015^s
end

function Formulas.healBaseScale(s)
	return (1 + 0.01*s^2)*1.015^s
end

function Formulas.spellManaScale(s, m)
	return (1 + s*0.125)*1.04^s*(1 - 0.125*m)
end

function Formulas.ccManaScale(s, m)
	return (1 + s*0.2)*1.03^s*(1 - 0.125*m)
end

function Formulas.critCap(madness)
	return madness and 3000 or 2000
end

function Formulas.critChance(luck, monsterLevel)
	return luck/math.min(500 + monsterLevel*5, 3000) + 0.05
end

function Formulas.critDiminishingLevel(monsterLevel, madness)
	return math.min(250 + monsterLevel*2.5, Formulas.critCap(madness))
end

function Formulas.critDamageMult(stat, monsterLevel, madness, isSpell)
	local dim = Formulas.critDiminishingLevel(monsterLevel, madness)
	if isSpell then
		return stat/(dim*4) + 1.5
	end
	return stat/dim + 1.5
end

Formulas.hpRegenRate = {0.05, 0.075, 0.10, 0.10}

function Formulas.hpRegenPerSec(fullHP, s, m)
	local rate = Formulas.hpRegenRate[math.min(m or 0, #Formulas.hpRegenRate)]
	if not rate or s <= 0 or fullHP <= 0 then
		return 0
	end
	local expected = getPlayerEstimatedHealth(s^1.4)
	return rate*math.sqrt(expected*fullHP)
end

Formulas.spRegenRate = {0.02, 0.025, 0.03, 0.04}

function Formulas.spRegenPerSec(fullSP, s, m)
	local rate = Formulas.spRegenRate[math.min(m or 0, #Formulas.spRegenRate)]
	if not rate or s <= 0 or fullSP <= 0 then
		return 0
	end
	local expected = getPlayerEstimatedMana(s^1.4/2)
	return rate*math.sqrt(expected*fullSP)
end

function Formulas.meditationRegenPerSec(fullSP, s, m, reserved, legendary20)
	reserved = math.min(math.max(reserved or 0, 0), 1)
	local pool = fullSP
	if reserved > 0 then
		pool = math.max(math.ceil(fullSP*(1 - reserved)^0.5), 0)
	end
	local regen = Formulas.spRegenPerSec(pool, s, m)
	if legendary20 and reserved > 0 then
		regen = regen*(1 + reserved)
	end
	return regen, pool
end

Formulas.enlightenmentManaPerSkill = {0.5, 1, 1.5, 2}

function Formulas.enlightenmentManaBonus(s, m)
	local t = Formulas.enlightenmentManaPerSkill
	local pct = t[math.min(m, #t)]
	if not pct then
		return 0
	end
	return pct/100*s
end

Formulas.legendary24Health = 0.10
Formulas.legendary24Mana = 0.05

Formulas.legendary29DamageTaken = 1
Formulas.legendary29BowMult = 0.5
Formulas.legendary29CarnageMult = 0.25

-- Shaman melee hit: HP leeched (Body magic).
function Formulas.bodyLeech(fullHP, s, m)
	return math.max(round(fullHP^0.5 * s^1.5/70 * (0.5 + m/2)), s)
end

-- Shaman melee hit: SP restored (Mind magic).
function Formulas.mindLeech(s)
	return s^1.25
end

-- Shaman Fire, Earth and Water passives, steady across levels. The reference rank is
-- shamanSchoolRef x the expected skill for the character's level (about what a Shaman
-- spreading points over all seven schools has). At the reference rank Fire adds 15% of
-- the melee hit as fire damage, Earth adds 15% melee damage and Water takes 25% off an
-- average hit; each grows with (rank/reference)^2.
Formulas.shamanSchoolRef = 0.81
Formulas.shamanFirePct   = 0.15
Formulas.shamanEarthPct  = 0.15
Formulas.shamanWaterPct  = 0.25
Formulas.shamanWaterPctNonAusterity = 0.25
Formulas.shamanMaxReduction = 0.75
Formulas.seraphSpiritPct = 0.25
Formulas.flatClassMaxReduction = 0.5

function Formulas.shamanSchoolReference(level)
	return Formulas.shamanSchoolRef*math.max(estimateSkill(math.max(level or 1, 1)), 1)
end

function Formulas.shamanSchoolFactor(s, level)
	return (s/Formulas.shamanSchoolReference(level))^2
end

-- Shaman damage spells use no Ascension; their mana cost grows like their damage bonus
-- (1 + sum of trained schools/200), squared. Heals keep Ascension (its mana increase at
-- shamanAscensionCostShare) and cost x (1 + sum/400), like their healing bonus.
function Formulas.shamanSchoolSum(pl)
	local sum = 0
	for school = 12, 18 do
		sum = sum + SplitSkill(pl.Skills[school])
	end
	return sum
end

function Formulas.shamanSpellCostMult(sum)
	return (1 + sum/200)^2
end

function Formulas.shamanHealCostMult(sum)
	return 1 + sum/400
end

Formulas.shamanAscensionCostShare = 0.2

function Formulas.shamanAscensionCost(mult)
	return 1 + (mult - 1)*Formulas.shamanAscensionCostShare
end

-- Death Knight active Blood Leech per hit (spell 74 doubles it at its
-- call sites).
function Formulas.bloodLeech(fullHP, s, m)
	return math.max(fullHP^0.5 * s^1.5/70 * (1 + m/4), s*2)
end

-- Death Knight passive on-hit leech; the Body tooltip passes fullHP=100
-- to show it as a % vs same-level monsters.
Formulas.dkBloodLeech = 0.10

-- Regeneration buff/potion: HP/sec for the buff's stored skill.
function Formulas.hpRegenBuffPerSec(fullHP, s, m)
	return fullHP^0.5 * s^1.25 * ((m+1)/1000)
end

-- Assassin passive: energy (SP)/sec from Water magic mastery.
function Formulas.assassinEnergyPerSec(m)
	return (0.6 + m*0.2) * 10
end

------------------------------------------------------------------------
-- Item "bonus power" (MaxCharges) scaling -- itemStats applies these,
-- checktext and the item tooltips print them.
------------------------------------------------------------------------

-- Special-enchant (Bonus2) stat multiplier.
function Formulas.chargesStatMult(charges)
	return math.min(1 + charges/25, 5)
end

-- Enchant weapon-damage curve; unclamped on purpose (NOTES.md).
function Formulas.chargesDamageScale(charges)
	return (0.5 + charges/20)^1.5
end

-- Spell-school skill bonus from school enchants.
function Formulas.chargesSchoolSkill(charges)
	return math.floor(charges/4) + 5
end

-- Meditation skill bonus from meditation-granting special enchants.
function Formulas.chargesMeditationSkill(charges)
	return math.floor(charges*3/20) + 3
end

-- Armor AC growth: reference (top-tier sibling) AC scaled by charges.
function Formulas.chargesArmorAC(referenceAC, charges)
	return referenceAC * (charges/40)
end
