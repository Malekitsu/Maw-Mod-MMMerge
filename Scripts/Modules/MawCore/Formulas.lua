-- Formulas.lua -- gameplay formulas shared by the code that APPLIES them
-- and the tooltips that PRINT them. Pure functions, no state.
-- Rationale and the two curves that must not be merged: NOTES.md.

local Formulas = {}
MawCore.Formulas = Formulas

-- Real seconds in one const.Minute of game time. Durations are stored in game
-- time; tooltips show players real seconds.
Formulas.gameMinuteSeconds = 2

Formulas.soloSkillPointMult = 2
Formulas.soloBaseVitalsMult = 2
Formulas.soloRecoveryMult = 0.7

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

-- Austerity bow (Dec 2026): attack and recovery per Bow skill point by mastery (other modes
-- keep the skillAttack / skillRecovery rows in zzMAW-Skills), and from Master on each of the
-- two arrows does 25% less, weapon and enchants alike.
Formulas.austerityBowAttack = {[0] = 0, 2, 3, 3, 4}
Formulas.austerityBowRecovery = {[0] = 0, 1, 2, 2, 3}
Formulas.austerityDoubleArrowMult = 0.75

-- Austerity: monster area and spray spells (Dec 2026). Their damage multiplier replaces the
-- monsterSpellMultiplierList one (which cut them for hitting several characters), and
-- Perception reduces what each character takes: x (1 - 0/25/40/50% by mastery) / (1 + 1% per rank).
Formulas.perceptionAoeReduction = {[0] = 0, 0, 0.25, 0.4, 0.5}
local aoeSpellMult
function Formulas.austerityAoeSpellMult(spell)
	if not aoeSpellMult then
		local S = const.Spells
		aoeSpellMult = {
			[S.Fireball] = 1, [S.DragonBreath] = 1, [S.RockBlast] = 1, [S.SpiritLash] = 1,
			[S.Sparks] = 1, [S.PoisonSpray] = 1, [S.IceBlast] = 1,
			[S.MeteorShower] = 0.5, [S.Shrapmetal] = 0.5,
		}
	end
	return aoeSpellMult[spell]
end

function Formulas.perceptionAoeMult(pl)
	if not pl then
		return 1
	end
	local s, m = SplitSkill(pl:GetSkill(const.Skills.Perception))
	if s <= 0 then
		return 1
	end
	return (1 - (Formulas.perceptionAoeReduction[m] or 0))/(1 + 0.01*s)
end

-- a monster spell's multiplier on this character in Austerity; nil when it isn't an area spell
function Formulas.austerityMonsterSpellMult(spell, pl)
	local base = Formulas.austerity() and Formulas.austerityAoeSpellMult(spell)
	if not base then
		return nil
	end
	return base*Formulas.perceptionAoeMult(pl)
end

Formulas.trapAllDamageMult = 0.5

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

Formulas.speedDodgeShare = 0.75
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

-- AUSTERITY SKILL FLOOR -- the one number to edit.
-- Every skill % that is taken of an item value counts that value as at least
-- this much in Austerity: weapon AC and resistances (Staff, Sword, Spear; the
-- Staff's party resistances too), body armor and shield AC and resistances
-- (of the worn armor AC / the shield's AC), and weapon damage (of the weapon
-- rows + Armsmaster). 100 means a % is never worth less than its own number
-- per rank: Spear GM 8% -> at least 8 AC per rank, weapon damage 4% -> at
-- least 4 damage per point. 0 turns it off (damage then keeps MAW's 1 per point).
Formulas.austSkillFloor = 100

-- The item value a skill % is taken of: the value, or the Austerity floor if higher.
function Formulas.skillFloorValue(value)
	if Formulas.austerity() then
		return math.max(value, Formulas.austSkillFloor)
	end
	return value
end

-- Damage a weapon skill point is worth at least: MAW's 1, or the skill's % of
-- the Austerity floor if that is more.
function Formulas.skillDamageFloorPerPoint(pct)
	if Formulas.austerity() then
		return math.max(1, pct*Formulas.austSkillFloor/100)
	end
	return 1
end

-- MAW's spell damage and mana from Ascension (a), getAscensionManaMult in Estimates.lua:
--   level = level with ascensionRefMana effective mana + level with skill a
--   mult  = estimated effective mana at that level / ascensionRefMana
--   norm  = level with ascensionRefMana / level
--   cost (spellBaseCost): cost + max(cheapSpellRefCost - cost, 0) x cheapSpellCostShare x min(a/cheapSpellFullAscension, 1)
--   spell table (spellTableDamage), rel = cost / spellRefCost:
--     base = spellRefBase x rel^spellTableExp x coefBase, average die = spellRefScaling x rel^spellTableExp x coefScaling
--   spell level (getSpellLevelSkill): estimated skill at the level whose effective mana is cost x spellLevelCasts
--   damage (ascendSpellParts), dice = SKILL_ENCHANT_MULT x a, reference = the spell table at coefficients 1 / 1:
--     level base = max(reference base, SKILL_ENCHANT_MULT x spell level x reference average die)
--     bonus = (mult^ascensionManaEfficiency - 1) x (reference base + dice x norm x reference average die) / 2
--     base  = (level base + bonus) x coefBase x (1 + ascensionDamageBase x a) (the recovery slowdown is ascensionRecoveryMult(a))
--     die   = (average die + bonus x coefScaling / dice) x (1 + ascensionDamageBase x a)
--   spellAddScale / spellDiceScale: what base and die end up multiplied by, for a spell of cheapSpellRefCost mana
--   mana:  cost x mult x (1 - 0.125m)
Formulas.ascensionRefMana   = 330
Formulas.spellLevelCasts    = 20
Formulas.ascensionManaEfficiency = 1
Formulas.ascensionDamageBase = 0.015
Formulas.ascensionRecoveryBase = 0.015
Formulas.spellRefCost       = 2
Formulas.spellRefBase       = 2
Formulas.spellRefScaling    = 1
Formulas.spellTableExp      = 0.6
Formulas.spellDamageMult    = 0.7
Formulas.cheapSpellRefCost  = 30
Formulas.cheapSpellCostShare = 1/5
Formulas.cheapSpellFullAscension = 50
Formulas.spellEnchantTotal  = 0.3

function Formulas.ascensionRecoveryMult(a)
	return 1 + Formulas.ascensionRecoveryBase*a
end

function Formulas.spellBaseCost(cost, a)
	if Formulas.austerity() or cost >= Formulas.cheapSpellRefCost then
		return cost
	end
	return cost + (Formulas.cheapSpellRefCost - cost)*Formulas.cheapSpellCostShare
		*math.min(a/Formulas.cheapSpellFullAscension, 1)
end

function Formulas.spellTableDamage(cost, coefBase, coefScaling)
	local scale = (cost/Formulas.spellRefCost)^Formulas.spellTableExp
	return Formulas.spellRefBase*scale*coefBase, Formulas.spellRefScaling*scale*coefScaling
end

local function ascensionCurve(a)
	if vars == nil then
		return 1, 1
	end
	return getAscensionManaMult(a)
end

local function spellLevelDice(cost)
	if cost == nil or vars == nil then
		return 0
	end
	return SKILL_ENCHANT_MULT*getSpellLevelSkill(cost)
end

local function ascensionPartMults(a, cost)
	cost = cost or Formulas.cheapSpellRefCost
	local tableBase, tableDie = Formulas.spellTableDamage(cost, 1, 1)
	tableBase = Formulas.ascendSpellParts(tableBase, tableDie, 0, 1, 1, cost)
	local raised = Formulas.spellBaseCost(cost, a)
	local refBase, refDie = Formulas.spellTableDamage(raised, 1, 1)
	local base, die = Formulas.ascendSpellParts(refBase, refDie, a, 1, 1, raised)
	return base/tableBase, die/tableDie
end

-- Austerity: spell damage from Ascension (a) and the trained level of the spell's own school (s):
--   flat part: dmgAdd  x addNorm  x (1 + addPerSkillSq*a^2) x ascensionRecoveryMult(a)
--   dice top:  diceMax x diceNorm x (1 + dicePerSkill*a) x (1 + dicePerSchool*s) x ascensionRecoveryMult(a)
-- ascensionRecoveryMult(a) is the recovery slowdown, so per second Ascension only adds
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
	addNorm       = 0.85,
	diceNorm      = 0.665,
	boostRefCost  = 30,
	boostCostExp  = 0.7,
	boostRate     = 0.035,
}

-- the Ascension part alone (the Ascension tooltip shows these)
function Formulas.spellAddAscension(a, cost)
	if Formulas.austerity() then
		local A = Formulas.ascensionSpell
		return (1 + A.addPerSkillSq*a*a)*Formulas.ascensionRecoveryMult(a)
	end
	return (ascensionPartMults(a, cost))
end

function Formulas.spellDiceAscension(a, cost)
	if Formulas.austerity() then
		local A = Formulas.ascensionSpell
		return (1 + A.dicePerSkill*a)*Formulas.ascensionRecoveryMult(a)
	end
	local _, die = ascensionPartMults(a, cost)
	return die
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

function Formulas.ascendSpellParts(refBase, refDie, a, coefBase, coefScaling, cost)
	local base, avgDie = math.max(refBase, refDie*spellLevelDice(cost))*coefBase, refDie*coefScaling
	if a <= 0 then
		return base, avgDie
	end
	local mult, diceNorm = ascensionCurve(a)
	mult = mult^Formulas.ascensionManaEfficiency
	local dice = SKILL_ENCHANT_MULT*a
	local bonus = (mult - 1)*(refBase + dice*diceNorm*refDie)/2
	local growth = 1 + Formulas.ascensionDamageBase * a
	return (base + bonus*coefBase)*growth, (avgDie + bonus*coefScaling/dice)*growth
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

-- Austerity spell curve (Dec 2026, rules v3). a = Ascension, s = trained level of the spell's own
-- school. Dice are still rolled once per point of school (items included), as in the old game.
--   growth G(a) = growth^a up to breakRank, then growth^breakRank x (1 + (growth - 1) x (a - breakRank))
--   mana   M(a) = manaGrowth^a, same break
--   slow        = 1 + slowPerRank x a: recovery, damage and mana all take it, so per second it is
--                 neutral and only makes casts bigger and slower (zzMaw-Stats getSpellDelay)
--   damage = table row x k x G(a) x slow x type modifier x B (the base and the average die alike;
--            the low end of the die stays put and the top takes the scaling)
--   mana   = table cost x manaK x M(a) x slow x B (no mastery term, no school term)
--   B      = cheap-spell boost (austCheapBoost), the same on damage and mana
--   type modifier (austeritySpellClass in zzMaw-Spells.lua):
--     base spells      min(baseCap, a/s)^baseExp          below 1 when the school is higher
--     dice spells      1 + dicePerRank x (s - a)          below 1 when Ascension is higher
--     balanced spells  max(1, min(balancedCap, a/s))^balancedExp
-- k and manaK put an even build's Incinerate (29 + 1d18) at about 1-2x the melee model's damage
-- per recovery (95-205%, enchants included), chain-casting it on about all of Meditation regen at
-- levels 150-200 and more at lower and higher levels. (Dec 20: was k 0.82, manaK 0.35, about 2/3
-- of melee on half of regen; cost x 1/0.35 and damage x (1/0.35)^0.5.) Heals, control spells, focused
-- Ascension and the old-curve classes (dragons, Death Knights, Assassins) keep their own curves.
Formulas.austSpell = {
	k = 1.386, manaK = 1, growth = 1.035, manaGrowth = 1.05, breakRank = 60, slowPerRank = 0.01,
	baseCap = 3, baseExp = 0.5, balancedCap = 2, balancedExp = 0.5, dicePerRank = 0.005,
	boostRefCost = 30, boostRefDelay = 90, boostCostExp = 0.55, boostRate = 0.10,
	overloadAscDiv = 2, overloadExpBase = 0.5, overloadCostDiv = 200, overloadExpFloor = 0.2,
	overloadCostRef = 30, overloadFlat = 1,
}

local function austCurve(rate, a)
	local b = Formulas.austSpell.breakRank
	if a <= b then
		return rate^a
	end
	return rate^b*(1 + (rate - 1)*(a - b))
end

Formulas.austCurve = austCurve	--growth to rank a: rate^a up to breakRank, then linear

function Formulas.austSlow(a)
	return 1 + Formulas.austSpell.slowPerRank*math.max(a or 0, 0)
end

-- the split modifier on damage for a spell of class kind ("base", "dice", "balanced")
function Formulas.austTypeMult(kind, a, s)
	local P = Formulas.austSpell
	a = math.max(a or 0, 1)	--at least one rank, so a base spell never rounds to nothing
	s = math.max(s or a, 0)
	if kind == "base" then
		return math.min(P.baseCap, s > 0 and a/s or P.baseCap)^P.baseExp
	elseif kind == "dice" then
		return math.max(0, 1 + P.dicePerRank*(s - a))
	elseif kind == "balanced" then
		return math.max(1, math.min(P.balancedCap, s > 0 and a/s or P.balancedCap))^P.balancedExp
	end
	return 1
end

-- Cheap-spell boost: damage AND mana cost x B, so a cheap spell keeps its damage per mana and
-- gains damage per recovery. R is how far the spell's GM cost and recovery sit below the
-- reference spell (Incinerate: 30 mana, recovery 90) on the table's cost^0.7 curve, by the trade
-- rule "damage per recovery x sqrt(damage per mana) is worth the same":
--   R = (boostRefCost/cost)^0.55 x (boostRefDelay/delay)^0.5, at least 1
-- Ascension closes the gap: B = R/((R - 1)/(1 + boostRate x a) + 1). The gap left is halved at
-- Ascension 10 and never quite closes. Spells at 30 mana or more get no boost.
function Formulas.austCheapBoost(a, cost, delay)
	local P = Formulas.austSpell
	if not cost or cost <= 0 then
		return 1
	end
	local R = (P.boostRefCost/cost)^P.boostCostExp*(P.boostRefDelay/(delay or P.boostRefDelay))^0.5
	if R <= 1 then
		return 1
	end
	return R/((R - 1)/(1 + P.boostRate*math.max(a or 0, 0)) + 1)
end

-- Overload (focused Ascension: trained Ascension above trained Meditation) on the rules v3 curve:
-- the normal v3 cast (split modifier and cheap-spell boost included) with
--   damage    x D^e, D = 1 + Ascension/overloadAscDiv,
--             e = max(overloadExpFloor, overloadExpBase - GM cost/overloadCostDiv)
--   mana cost x C, C = 1 + Ascension x GM cost/overloadCostRef, less overloadFlat x C mana, never
--             below the normal cost (austOverloadCost); a 30 mana spell pays x(1 + Ascension)
-- Cost grows with the spell's own cost and damage gains less the dearer the spell, so cheap spells
-- come out well ahead of a normal cast and expensive ones about even or behind.
-- Cast time and enchants are those of the normal cast. Utility and control spells pay the same C on
-- their listed cost (ascendFocusCosts); heals keep the focus curves further down. Returns the damage
-- and the cost multiplier.
function Formulas.austOverload(a, cost)
	local P = Formulas.austSpell
	a = math.max(a or 0, 0)
	local D = 1 + a/P.overloadAscDiv
	local e = math.max(P.overloadExpFloor, P.overloadExpBase - (cost or 0)/P.overloadCostDiv)
	return D^e, 1 + a*(cost or P.overloadCostRef)/P.overloadCostRef
end

-- overload mana cost from a spell's normal cost (before Personality): x C, less overloadFlat x C
-- mana (a flat discount that matters for cheap spells at low Ascension), never below the normal cost.
-- cost: the spell's GM table cost, which sets C
function Formulas.austOverloadCost(normal, a, cost)
	local _, A = Formulas.austOverload(a, cost)
	return math.max(normal, (normal - Formulas.austSpell.overloadFlat)*A)
end

-- multipliers for the table row's damage (base and average die) and for its mana cost
-- (before Personality and the cheap-spell boost)
function Formulas.austSpellScales(a, s, kind)
	local P = Formulas.austSpell
	a = math.max(a or 0, 0)
	local slow = Formulas.austSlow(a)
	return P.k*austCurve(P.growth, a)*slow*Formulas.austTypeMult(kind, a, s),
		P.manaK*austCurve(P.manaGrowth, a)*slow
end

-- Focused Ascension: a character whose TRAINED Ascension is above their TRAINED
-- Meditation casts with these curves (isAscensionFocused in zzMaw-Spells.lua).
-- Base and dice grow separately so that on an ideal spell (base 3k, k per school
-- point, school = Ascension) the base stays about 1/7 of the damage. Mana puts the
-- spell's own cost in the exponent: cheap spells stay castable, expensive ones
-- price themselves out. Cast time keeps the normal ascensionRecoveryMult(a) slowdown.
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
	return (1 + 0.02*s)*Formulas.ascensionRecoveryMult(s)
end

function Formulas.healBaseScale(s)
	return (1 + 0.01*s^2)*Formulas.ascensionRecoveryMult(s)
end

function Formulas.spellManaScale(s, m)
	return (1 + s*0.125)*1.04^s*(1 - 0.125*m)
end

--Austerity heals: past Ascension 50 the cost grows 3.5% per rank instead of spellManaScale's
--own ~5-6%, so chain-cast heals (Power Cure) keep about 5-7% of max HP per second late
Formulas.austHealCostKnee = 50
Formulas.austHealCostGrowth = 0.035

function Formulas.healManaScale(s, m)
	local knee = Formulas.austHealCostKnee
	if Formulas.austerity() and s > knee then
		return Formulas.spellManaScale(knee, m)*(1 + Formulas.austHealCostGrowth)^(s - knee)
	end
	return Formulas.spellManaScale(s, m)
end

function Formulas.damageManaScale(a, m)
	if Formulas.austerity() then
		return Formulas.spellManaScale(a, m)
	end
	return ascensionCurve(a)*(1 - 0.125*m)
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

Formulas.spRegenRate = {0.015, 0.02, 0.025, 0.03}

function Formulas.spRegenPerSec(fullSP, s, m)
	local rate = Formulas.spRegenRate[math.min(m or 0, #Formulas.spRegenRate)]
	if not rate or s <= 0 or fullSP <= 0 then
		return 0
	end
	local expected = getPlayerEstimatedMana(levelAtCasterSkill(s)/2)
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

-- Austerity Shaman. His magic schools cost full skill points (no shared discount), and
-- each school bonus is a plain function of its rank, so specializing pays off by itself.
-- Tuned on an even-split Shaman (all twelve of his skills at the same rank): Fire, Earth
-- and Spirit each add about the same and bring his dagger to ~80% of an Archer's; Water
-- and Air bring his toughness to where Expert Bodybuilding would have put it.
Formulas.shamanAusterity = {
	fireRankExp = 1.25, fireHpExp = 0.75, fireDiv = 150,	-- Fire^1.25 x (monster's current HP)^0.75 / 150
	earthExp = 2, earthDiv = 7,		-- + Earth^2 / 7 weapon damage, Armsmaster-style
	spiritPct = 1.25, spiritExp = 1,	-- + 1.25% x Spirit melee damage
	waterPct = 0.40, waterExp = 1.25, waterRef = 0.64,	-- 40% of an average hit at rank 0.64 x expected skill, x (rank/that)^1.25
	airExp = 1, airDiv = 80,		-- damage / (1 + 1.25% x Air), after Water's flat reduction
	mindExp = 1.5, mindDiv = 2,		-- Mind^1.5 / 2 SP per melee hit (about a Sorcerer's regen while hitting with 20-30% of his points in Mind)
	bodyExp = 1.75, bodyDiv = 100,		-- sqrt(full HP) x Body^1.75 / 100 x (0.5 + mastery/2) HP per melee hit
	spellDiv = 130, spellCostExp = 1.75,	-- damage spells x (1 + school total/130), cost x that^1.75
	healDiv = 260,				-- heals x (1 + school total/260), cost x the same
}

-- Shaman melee hit: HP leeched (Body magic).
function Formulas.bodyLeech(fullHP, s, m)
	if Formulas.austerity() then
		local A = Formulas.shamanAusterity
		return math.max(round(fullHP^0.5 * s^A.bodyExp/A.bodyDiv * (0.5 + m/2)), s)
	end
	return math.max(round(fullHP^0.5 * s^1.5/70 * (0.5 + m/2)), s)
end

-- Shaman melee hit: SP restored (Mind magic).
function Formulas.mindLeech(s)
	if Formulas.austerity() then
		local A = Formulas.shamanAusterity
		return s^A.mindExp/A.mindDiv
	end
	return s^1.25
end

-- Shaman melee hit: extra fire damage before the monster's fire resistance.
-- Austerity: Fire^1.25 x (current HP)^0.75 / 150; otherwise 0.1% of the current HP per point.
function Formulas.shamanFireDamage(s, currentHP)
	if s <= 0 then
		return 0
	end
	if Formulas.austerity() then
		local A = Formulas.shamanAusterity
		return s^A.fireRankExp*math.max(currentHP, 0)^A.fireHpExp/A.fireDiv
	end
	return math.max(currentHP*s*0.001, s)
end

-- Austerity: weapon damage Earth adds, Earth^2/7 (Armsmaster-style, before the weapon skill multiplier).
function Formulas.shamanEarthFlat(s)
	local A = Formulas.shamanAusterity
	return s > 0 and s^A.earthExp/A.earthDiv or 0
end

-- Melee damage multiplier Spirit adds (0.27 = +27%).
function Formulas.shamanSpiritMult(s)
	if Formulas.austerity() then
		local A = Formulas.shamanAusterity
		return s > 0 and A.spiritPct*s^A.spiritExp/100 or 0
	end
	return s/100
end

-- Air: damage taken is divided by this.
function Formulas.shamanAirDiv(s)
	if Formulas.austerity() then
		local A = Formulas.shamanAusterity
		return 1 + (s > 0 and s^A.airExp/A.airDiv or 0)
	end
	return 1 + 0.01*s
end

-- Austerity Water: at the reference rank (shamanAusterity.waterRef x the expected skill for the
-- character's level, about what an even-split Shaman has) it takes waterPct of an average hit at
-- that level off every hit taken; it grows with (rank/reference)^waterExp.
Formulas.shamanWaterPctNonAusterity = 0.25
Formulas.shamanMaxReduction = 0.75
Formulas.seraphSpiritPct = 0.25
-- Shaman Water / Seraph Spirit flat reduction: the most of a hit it can take off
Formulas.flatClassMaxReduction = 0.5
Formulas.flatClassMaxReductionAusterity = 0.8

function Formulas.flatClassCap()
	return Formulas.austerity() and Formulas.flatClassMaxReductionAusterity or Formulas.flatClassMaxReduction
end

-- Austerity: Shaman Water and Mana Shield efficiency are divided by this in a small party:
-- one member /2, two members /1.5, three or more /1
Formulas.lowPartyDivisors = {2, 1.5}

function Formulas.lowPartyDivisor(members)
	return Formulas.lowPartyDivisors[members] or 1
end

function Formulas.shamanSchoolReference(level)
	return Formulas.shamanAusterity.waterRef*math.max(estimateSkill(math.max(level or 1, 1)), 1)
end

function Formulas.shamanSchoolFactor(s, level)
	return (s/Formulas.shamanSchoolReference(level))^Formulas.shamanAusterity.waterExp
end

-- Shaman spells and heals grow with the total of his seven school ranks. In Austerity damage
-- spells get no Ascension and their mana cost grows with the damage bonus to the power 1.75;
-- heals keep Ascension and cost x their healing bonus.
function Formulas.shamanSchoolSum(pl)
	local sum = 0
	for school = 12, 18 do
		sum = sum + SplitSkill(pl.Skills[school])
	end
	return sum
end

function Formulas.shamanSpellBonus(sum)
	if Formulas.austerity() then
		return 1 + sum/Formulas.shamanAusterity.spellDiv
	end
	return 1 + sum/200
end

function Formulas.shamanSpellCostMult(sum)
	return Formulas.shamanSpellBonus(sum)^Formulas.shamanAusterity.spellCostExp
end

function Formulas.shamanHealBonus(sum)
	if Formulas.austerity() then
		return 1 + sum/Formulas.shamanAusterity.healDiv
	end
	return 1 + sum/400
end

function Formulas.shamanHealCostMult(sum)
	return Formulas.shamanHealBonus(sum)
end

Formulas.shamanAscensionCostShare = 0.25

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
