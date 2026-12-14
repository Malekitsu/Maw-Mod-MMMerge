-- Spellstrike.lua -- Austerity: offensive spells add the caster's weapon damage, and
-- weapon hits can channel a heal. Other modes: nothing here runs.
--
-- Who: the class lines in SPELLSTRIKE_KINDS below (Archer, Cleric, Dark Elf, Druid,
-- Minotaur, Monk, Paladin, Ranger, Sorcerer, Necromancer and Seraphim). Classes with
-- their own spell rules (Death Knight, Thief, Shaman) are left out, and so are Dragon,
-- Knight, Troll, Vampire, Peasant and Elementalist.
--
--   1. Spellstrike. Offensive spells add what the weapon would deal in the time the
--      spell takes to recover: one weapon hit (the character sheet's damage roll, with
--      weapon speed, might, crit and Weak applied the same way a real hit gets them;
--      both arrows of a Master bow shot) x spell recovery / weapon recovery. Spells keep
--      their own recovery.
--      The weapon part is divided by 1 + DIVISOR_STEP (0.5) for each maxed mastery, see
--      Spellstrike.divisor and SKILL_POINTS_TEXT (the Skill Points description).
--      Mana held by reserved spells (getReservedManaShare in zzMaw-Spells, Buff Rework
--      only) takes the same share off the weapon part: 80% of the mana pool reserved =
--      80% less weapon damage.
--      Area and shotgun spells pass on the weapon part per hit at the share zzMaw-Spells'
--      austerityAoeRate gives (the spell's AoE factor, 1/sqrt(shots) per projectile for
--      shotgun spells), the same share as their enchant damage. It is added before
--      res-and-retaliation, so the spell's resistance applies to the whole hit.
--   2. Channeled healing. While the first keyed spell (ExtraQuickSpells slot 1, see
--      HEAL_SLOT) is a heal (Remove Curse, Heal, Cure Disease, Power Cure), every weapon
--      hit casts it: heal x min(1, weapon recovery / spell recovery), paying the same
--      share of its mana, and not at all when the mana is short. With two arrows per bow
--      shot each arrow does half. The divisor applies to the heal and its mana alike.
--
-- The weapon is the bow when the target is beyond MELEE_RANGE (or only a bow is
-- equipped), otherwise the melee weapon. Blasters count as melee, as in the mod's own
-- weapon roll.

local Spellstrike = {}
MawCore.Spellstrike = Spellstrike

-- edge distance (minus the monster's body radius) up to which a spell uses
-- the melee weapon instead of the bow
local MELEE_RANGE = 400

-- fallback if zzMaw-Spells' austerityAoeRate is missing: weapon damage on aoespells / this
local AOE_DIVIDER = 2.5

local SHOOT, SHOOT_FIRE, SHOOT_BLASTER = 133, 134, 135

-- which spell weapon hits cast when it is a heal: 1-4 = that keyed spell slot
-- (the Merge's extra quick spells), 0 = the regular quick spell
local HEAL_SLOT = 1

-- heals weapon hits can cast; the value runs after the heal lands
local ON_HIT_HEALS = {
	[const.Spells.RemoveCurse] = function(pl) pl.Cursed = 0 end,
	[const.Spells.Heal] = false,
	[const.Spells.CureDisease] = function(pl) pl.Disease1 = 0 pl.Disease2 = 0 pl.Disease3 = 0 end,
	[const.Spells.PowerCure] = "party",
}

-- class lines (Kind in Data/Tables/Class Extra.txt) that get spellstrike and
-- channeled healing
local SPELLSTRIKE_KINDS = {
	[1] = "Archer", [2] = "Cleric", [3] = "Dark Elf", [5] = "Druid", [7] = "Minotaur",
	[8] = "Monk", [9] = "Paladin", [10] = "Ranger", [14] = "Sorcerer",
	[15] = "Necromancer", [17] = "Seraphim",
}

-- does this player have spellstrike and channeled healing?
local function hasSpellstrike(pl)
	if pl == nil or not (vars and vars.AusterityMode) then
		return false
	end
	local extra = Game.ClassesExtra and Game.ClassesExtra[pl.Class]
	return extra ~= nil and SPELLSTRIKE_KINDS[extra.Kind] ~= nil
end
Spellstrike.hasSpellstrike = hasSpellstrike

-- the divisor on the weapon part: 1 + DIVISOR_STEP for each of
--   a weapon skill at the class's highest mastery (any weapon, counted once)
--   a magic school at the class's highest mastery (counted once)
--   Meditation at Master, and again at Grandmaster
--   Armsmaster at Grandmaster
--   Ascension at Master or Grandmaster
-- "Highest mastery" is the class's own cap (Game.Classes.Skills); a skill the class
-- can only have at Novice never counts. Trained masteries only.
Spellstrike.DIVISOR_STEP = 0.5
local S = const.Skills
local WEAPON_SKILLS = {S.Staff, S.Sword, S.Dagger, S.Axe, S.Spear, S.Bow, S.Mace, S.Blaster, S.Unarmed}
local MAGIC_SCHOOLS = {S.Fire, S.Air, S.Water, S.Earth, S.Spirit, S.Mind, S.Body, S.Light, S.Dark}

-- mastery of a skill, or `asMastery` for `asSkill` (to ask "what if")
local function masteryOf(pl, skill, asSkill, asMastery)
	if skill == asSkill then
		return asMastery
	end
	local _, m = SplitSkill(pl.Skills[skill])
	return m
end

local function atClassMax(pl, skill, asSkill, asMastery)
	local caps = Game.Classes.Skills[pl.Class]
	local cap = caps and caps[skill] or 0
	if cap < 2 then
		return false
	end
	return masteryOf(pl, skill, asSkill, asMastery) >= cap
end

local function anyAtClassMax(pl, list, asSkill, asMastery)
	for _, skill in ipairs(list) do
		if atClassMax(pl, skill, asSkill, asMastery) then
			return true
		end
	end
	return false
end

-- asSkill/asMastery (optional): count as if that skill had that mastery
function Spellstrike.divisor(pl, asSkill, asMastery)
	local n = 0
	if anyAtClassMax(pl, WEAPON_SKILLS, asSkill, asMastery) then n = n + 1 end
	-- the melee school sits in a magic school's slot but isn't magic
	local melee = MawCore.MeleeSchool and MawCore.MeleeSchool.hostOf(pl)
	for _, skill in ipairs(MAGIC_SCHOOLS) do
		if skill ~= melee and atClassMax(pl, skill, asSkill, asMastery) then
			n = n + 1
			break
		end
	end
	local med = masteryOf(pl, S.Meditation, asSkill, asMastery)
	if med >= 3 then n = n + 1 end
	if med >= 4 then n = n + 1 end
	if masteryOf(pl, S.Armsmaster, asSkill, asMastery) >= 4 then n = n + 1 end
	if masteryOf(pl, S.Learning, asSkill, asMastery) >= 3 then n = n + 1 end
	return 1 + Spellstrike.DIVISOR_STEP*n, n
end

-- would raising this skill to this mastery raise the divisor?
function Spellstrike.raisesDivisor(pl, skill, mastery)
	local _, now = Spellstrike.divisor(pl)
	local _, after = Spellstrike.divisor(pl, skill, mastery)
	return after > now
end

-- Auto-mastery (zzMAW-Skills.lua) normally grants every mastery as a skill passes
-- 3/6/9, also after a skill reset (Austerity doesn't restore stored masteries; auto-
-- mastery gives them back). A character can ask it to hold back the ones that raise
-- the divisor: H on the Stats or Skills page switches it. Off by default; kept per
-- character in the save. A trainer still sells them.
function Spellstrike.holdsMasteries(pl)
	return hasSpellstrike(pl) and vars.holdDivisorMasteries ~= nil
		and vars.holdDivisorMasteries[pl:GetIndex()] == true
end

local function toggleHoldMasteries(pl)
	vars.holdDivisorMasteries = vars.holdDivisorMasteries or {}
	local id = pl:GetIndex()
	vars.holdDivisorMasteries[id] = not vars.holdDivisorMasteries[id] or nil
	return vars.holdDivisorMasteries[id] == true
end

-- ===========================================================================
-- Helpers
-- ===========================================================================

-- per-player stat tracking, same shape as the damage pipeline's track()
local function track(name, id, amount)
	vars[name] = vars[name] or {}
	vars[name][id] = (vars[name][id] or 0) + amount
	mapvars[name] = mapvars[name] or {}
	mapvars[name][id] = (mapvars[name][id] or 0) + amount
end

local function partyHPSum()
	local sum = 0
	for i = 0, Party.High do
		if Party[i].Dead == 0 and Party[i].Eradicated == 0 then
			sum = sum + Party[i].HP
		end
	end
	return sum
end

-- the mod's standard weapon damage roll: average of two dice
local function rollDice(lo, hi)
	if hi < lo then
		hi = lo
	end
	return round((math.random(lo, hi) + math.random(lo, hi))/2)
end

-- the sheet bakes the might multiplier at player level; real hits use the
-- monster's level (same as Damage.lua)
local function mightLevelSwap(pl, mon)
	if not mon then return 1 end
	local might = pl:GetMight()
	return (1 + GetMightDamageMultiplier(might, safeGetMonsterLevel(mon)))
		/(1 + GetMightDamageMultiplier(might, pl.LevelBase))
end

local function edgeDistance(mon)
	return math.sqrt((Party.X - mon.X)^2 + (Party.Y - mon.Y)^2) - mon.BodyRadius
end

-- nearest live hostile monster; cached per game tick
local nearestCache = {time = -1, dist = math.huge}
local function nearestHostileDistance()
	if nearestCache.time == Game.Time then
		return nearestCache.dist
	end
	local ai = const.AIState
	local best = math.huge
	for i = 0, Map.Monsters.High do
		local mon = Map.Monsters[i]
		if mon.HP > 0 and mon.Hostile and mon.AIState ~= ai.Dead
			and mon.AIState ~= ai.Removed and mon.AIState ~= ai.Invisible then
			best = math.min(best, edgeDistance(mon))
		end
	end
	nearestCache.time, nearestCache.dist = Game.Time, best
	return best
end

-- true = the bow, false = the melee weapon
local function usesBow(pl, mon)
	local bow = pl:GetActiveItem(2) ~= nil
	local melee = pl:GetActiveItem(1) ~= nil
	if bow ~= melee then
		return bow
	end
	if not bow then
		return false	-- unarmed
	end
	local dist = mon and edgeDistance(mon) or nearestHostileDistance()
	return dist > MELEE_RANGE
end

-- weapon recovery; calling GetAttackDelay also refreshes the mod's
-- damageMultiplier[index] for that weapon. Cached per game tick.
local delayCache = {}
local function weaponDelay(pl, bow)
	local key = pl:GetIndex()*2 + (bow and 1 or 0)
	local c = delayCache[key]
	if c and c.time == Game.Time then
		return c.delay
	end
	local delay = pl:GetAttackDelay(bow)
	delayCache[key] = {time = Game.Time, delay = delay}
	return delay
end

-- one weapon hit as the sheet shows it, the way stage_weaponRecompute rolls it
local function weaponHit(pl, mon, bow)
	weaponDelay(pl, bow)
	local damage
	if bow then
		damage = rollDice(pl:GetRangedDamageMin(), pl:GetRangedDamageMax())
	else
		damage = rollDice(pl:GetMeleeDamageMin(), pl:GetMeleeDamageMax())
	end
	local mult = damageMultiplier and damageMultiplier[pl:GetIndex()]
	mult = mult and mult[bow and "Ranged" or "Melee"] or 1
	damage = damage*mult*mightLevelSwap(pl, mon)

	local _, critMult, success = getCritInfo(pl, false, safeGetMonsterLevel(mon))
	if success then
		damage = damage*critMult
		MawCore.DamageState.setCrit(true)
	end
	if pl.Weak > 0 then
		damage = damage*0.5
	end
	return damage
end

-- arrows per bow shot (two from Master on), 1 for melee
local function arrowsPerShot(pl, bow)
	if not bow then
		return 1
	end
	local _, m = SplitSkill(pl:GetSkill(const.Skills.Bow))
	return m >= const.Master and 2 or 1
end

local function isOffensiveSpell(spell)
	return spell ~= nil and spell > 1 and spell < 132
		and spellPowers ~= nil and spellPowers[spell] ~= nil
		and not (healingSpells and healingSpells[spell])
end

-- heal amount, mana cost and recovery of a heal spell for this player,
-- computed the way ascendHealingSpells / processAutoTargetHeal do, but for
-- this player without touching the shared spell tables
local function healFor(pl, spell)
	local school = math.ceil(spell/11) + 11
	local s, m = SplitSkill(pl:GetSkill(school))
	if m == 0 or not pl.Spells[spell] then
		return
	end
	local base = getBaseHealingSpells()[spell]
	if not base or (base.Cost[m] or 0) == 0 then
		return	-- not castable at this mastery
	end
	local as, am = GetAscensionLevel(pl)
	local scaling, flat, cost
	if isAscensionFocused and isAscensionFocused(pl) and isFocusSpell(spell) then
		-- focused Ascension (zzMaw-Spells): same numbers the spell book shows
		local fBase, fScaling, fCost = focusedHealValues(spell, m, as, am)
		flat, scaling = round(fBase), round(fScaling)
		cost = math.ceil(round(fCost*getPersonalityManaCostReduction(pl)))
	else
		scaling, flat = ascendHealingValues(as, base.Base[m], base.Scaling[m])
		cost = math.ceil(round(base.Cost[m]*MawCore.Formulas.spellManaScale(as, am)
			*getPersonalityManaCostReduction(pl)))
	end
	local heal = (flat + scaling*s)*getHealSpellMultiPlier(pl)
	return heal, cost, getSpellDelay(pl, spell)
end

-- fractional mana owed from partial heals, per player index
local manaCarry = {}

-- share of this player's mana pool held by reserved spells, 0..1 (0 without
-- the buff rework, which is what reserves mana)
local function reservedShare(pl)
	if not getReservedManaShare then
		return 0
	end
	local idx = pl:GetIndex()
	for i = 0, Party.High do
		if Party[i]:GetIndex() == idx then
			return getReservedManaShare(i)
		end
	end
	return 0
end

local function payMana(pl, cost)
	if pl.SP < cost then
		return false
	end
	local idx = pl:GetIndex()
	local due = (manaCarry[idx] or 0) + cost
	local whole = math.floor(due)
	pl.SP = pl.SP - whole
	manaCarry[idx] = due - whole
	return true
end

local function healPlayer(target, amount)
	target.HP = math.min(target.HP + amount, GetMaxHP(target))
	if target.HP > 0 then
		target.Unconscious = 0
	end
end

-- ===========================================================================
-- Damage pipeline stages
-- ===========================================================================

-- before res-and-retaliation: offensive spells add the weapon's damage
local function stage_spellWeapon(t)
	if t.MeleeAbility then return end	-- melee school abilities use their own weapon damage
	local data = t.Hit
	if not (data and data.Player and hasSpellstrike(data.Player)) then return end
	local spell = data.Spell
	if not isOffensiveSpell(spell) or t.Result <= 0 then return end

	local pl, mon = data.Player, t.Monster
	local bow = usesBow(pl, mon)
	-- what the weapon deals in the time the spell takes
	local damage = weaponHit(pl, mon, bow)*arrowsPerShot(pl, bow)
		*getSpellDelay(pl, spell)/math.max(1, weaponDelay(pl, bow))
	-- maxed masteries divide it, reserved mana takes the same share off it
	damage = damage/Spellstrike.divisor(pl)
	damage = damage*(1 - reservedShare(pl))
	-- area and shotgun spells pass on their AoE share per hit (austerityAoeRate, zzMaw-Spells)
	if austerityAoeRate then
		damage = damage*austerityAoeRate(spell, data.Object and data.Object.SpellMastery)
	elseif table.find(aoespells, spell) then
		damage = damage/AOE_DIVIDER
	end
	t.SpellstrikeWeaponFrac = damage/(t.Result + damage)	-- for the hit message
	t.Result = t.Result + damage
end

-- the spell in the HEAL_SLOT slot, 0 when empty
local function healSlotSpell(pl)
	if HEAL_SLOT == 0 then
		return pl.QuickSpell
	end
	local slots = ExtraQuickSpells and ExtraQuickSpells.SpellSlots
	local mine = slots and slots[pl:GetIndex()]
	return mine and mine[HEAL_SLOT] or 0
end

-- after the class overrides: weapon hits cast the HEAL_SLOT spell when it is a heal
local function stage_onHitHeal(t)
	if t.Result <= 0 then return end
	if t.MeleeAbilityMulti then return end	-- Whirlwind / Multishot hits don't channel a heal each
	local data = t.Hit
	if not (data and data.Player and hasSpellstrike(data.Player)) then return end

	local bow
	if data.Object == nil then
		if t.DamageKind ~= const.Damage.Phys then return end	-- one heal per swing
		bow = false
	elseif data.Spell == SHOOT or data.Spell == SHOOT_FIRE then
		if data.Spell == SHOOT and t.DamageKind ~= const.Damage.Phys then return end
		bow = true
	elseif data.Spell == SHOOT_BLASTER then
		bow = false
	else
		return	-- a spell, not a weapon hit
	end

	local pl = data.Player
	local spell = healSlotSpell(pl)
	local effect = ON_HIT_HEALS[spell]
	if effect == nil then return end

	local heal, cost, spellDelay = healFor(pl, spell)
	if not heal or heal <= 0 then return end

	local share = math.min(1, weaponDelay(pl, bow)/math.max(1, spellDelay))
	if bow then
		local _, bowM = SplitSkill(pl:GetSkill(const.Skills.Bow))
		if bowM >= const.Master then
			share = share/2		-- two arrows per shot
		end
	end
	share = share/Spellstrike.divisor(pl)	-- the heal and its mana alike
	if not payMana(pl, cost*share) then return end

	local amount = round(heal*share)
	local idx = pl:GetIndex()
	local partyHP = partyHPSum()
	t.SpellstrikeHeal = amount	-- read by stage_hitMessage

	if effect == "party" then
		for i = 0, Party.High do
			local target = Party[i]
			if target.Dead == 0 and target.Eradicated == 0 then
				healPlayer(target, amount)
			end
		end
	else
		local slot, lowest = pickLowestPartyMember()
		-- online: a lower party member elsewhere gets it, as with the Seraph
		if OnlineLowestHealthPercentage and SendHeal and lowest > 0.25 then
			local percent, partyId, playerId = OnlineLowestHealthPercentage()
			if percent and percent < lowest then
				SendHeal(partyId, playerId, amount, pl.Name)
				local p = vars.online and vars.online.partyHealthMana
					and vars.online.partyHealthMana.Parties[partyId]
					and vars.online.partyHealthMana.Parties[partyId][playerId]
				if p then
					track("healingDone", idx, math.max(0, math.min(amount, p.FHP - p.HP)))
				end
				return
			end
		end
		local target = Party[slot]
		if not target then return end
		healPlayer(target, amount)
		if effect then
			effect(target)
		end
	end

	local healed = partyHPSum() - partyHP
	if healed > 0 and (Party.EnemyDetectorRed or Party.EnemyDetectorYellow) then
		track("healingDone", idx, healed)
	end
end

-- after track-and-clamp: annotate the hit message.
--   spell hit:  "Fire Bolt hits Goblin for 30 points (20 spell + 10 weapon)!"
--   weapon hit: "Paladin hits Goblin for 15 points and heals 5!"
-- track-and-clamp shows its message on the next tick; this queues its own
-- next-tick callback after that one (Tick handlers run in the order they
-- were added), reads the message back and inserts the parts before the
-- first "!". Hits landing in the same tick (two arrows, one area spell
-- hitting several monsters) are summed, the same way the damage in that
-- message is. The spell/weapon split of the final damage uses the share the
-- weapon had when it was added; everything after that (resistances,
-- legendaries, map affixes) scales both parts alike.
local hitMsg = {pending = 0, heal = 0, total = 0, weapon = 0}

local function resetHitMsg()
	hitMsg.pending, hitMsg.heal, hitMsg.total, hitMsg.weapon = 0, 0, 0, 0
end

local function fmt(n)
	return shortenNumber and shortenNumber(n, 4, true) or tostring(n)
end

local function stage_hitMessage(t)
	local data = t.Hit
	if not (data and data.Player and hasSpellstrike(data.Player)) then return end
	local heal, frac = t.SpellstrikeHeal, t.SpellstrikeWeaponFrac
	if not heal and not frac then return end

	if hitMsg.time ~= Game.Time then	-- a new tick; drops anything stale
		resetHitMsg()
		hitMsg.time = Game.Time
	end
	if heal then
		hitMsg.heal = hitMsg.heal + heal
		hitMsg.healer = data.Player.Name
	end
	if frac then
		-- the damage exactly as track-and-clamp counted it for the message
		local shown = t.Result
		if data.Spell == 44 then
			shown = shown*MawCore.MonsterHP.scale(t.Monster)
		end
		shown = math.ceil(shown)
		hitMsg.total = hitMsg.total + shown
		hitMsg.weapon = hitMsg.weapon + shown*frac
	end
	hitMsg.pending = hitMsg.pending + 1

	RunNextTick(function()
		local parts = ""
		if hitMsg.total > 0 then
			local weapon = round(hitMsg.weapon)
			parts = string.format(" (%s spell + %s weapon)", fmt(hitMsg.total - weapon), fmt(weapon))
		end
		if hitMsg.heal > 0 then
			parts = parts .. " and heals " .. fmt(hitMsg.heal)
		end
		if parts ~= "" then
			local msg = Game.StatusMessage or ""
			local first = msg:find("!", 1, true)
			if first and msg:find(" points", 1, true)
				and not msg:find(" weapon)", 1, true) and not msg:find(" and heals ", 1, true) then
				Game.ShowStatusText(msg:sub(1, first - 1) .. parts .. msg:sub(first))
			elseif hitMsg.heal > 0 then
				Game.ShowStatusText(string.format("%s heals %s!", hitMsg.healer, fmt(hitMsg.heal)))
			end
		end
		hitMsg.pending = hitMsg.pending - 1
		if hitMsg.pending <= 0 then
			resetHitMsg()
		end
	end)
end

-- ===========================================================================
-- Activation
-- ===========================================================================

-- the rules, on the Skill Points description (Austerity only)
local SKILL_POINTS_TEXT = "\n\nEvery character without special rules for spells has spellstrike; "
	.. "their weapon damage is added to spelldamage. The weapon damage is divided by 1 + 0.5 for each of these:"
	.. "\n- a weapon skill at the highest mastery your class can reach (melee and bow count once)"
	.. "\n- a magic school at the highest mastery your class can reach (counts once)"
	.. "\n- Meditation at Master, and again at Grandmaster"
	.. "\n- Armsmaster at Grandmaster"
	.. "\n- Ascension at Master or Grandmaster"

local function skillPointsText(pl)
	local text = SKILL_POINTS_TEXT
	if pl and hasSpellstrike(pl) then
		local d, n = Spellstrike.divisor(pl)
		text = text .. ("\n\nThis character: weapon damage divided by %s (%d counted)."):format(d, n)
		if Spellstrike.holdsMasteries(pl) then
			text = text .. "\nHolding back: auto-mastery skips masteries that would raise the divisor (a trainer still sells them). Press H to stop holding back."
		else
			text = text .. "\nAuto-mastery gives every mastery, including ones that raise the divisor. Press H to hold those back."
		end
	elseif pl then
		text = text .. "\n\nThis character has no spellstrike."
	end
	return text
end
Spellstrike.skillPointsText = skillPointsText

function Spellstrike.start()
	-- H on the Stats or Skills page: auto-mastery holds back divisor masteries, or not
	function events.KeyDown(t)
		if t.Key ~= const.Keys.H or not (vars and vars.AusterityMode) or Game.CurrentScreen ~= 7
			or (Game.CurrentCharScreen ~= 100 and Game.CurrentCharScreen ~= 101) then
			return
		end
		local pl = Party[Game.CurrentPlayer]
		if not pl then return end
		if not hasSpellstrike(pl) then
			Game.ShowStatusText("No spellstrike: auto-mastery gives every mastery")
		elseif toggleHoldMasteries(pl) then
			Game.ShowStatusText("Auto-mastery: holding back divisor masteries")
		else
			Game.ShowStatusText("Auto-mastery: every mastery")
		end
	end

	local pipe = MawCore.Damage.pipe
	pipe:addStage("spellstrike-weapon", "before", "res-and-retaliation")
	pipe:on("spellstrike-weapon", "Spellstrike", stage_spellWeapon)
	pipe:addStage("spellstrike-heal", "after", "assassin-attack")
	pipe:on("spellstrike-heal", "Spellstrike", stage_onHitHeal)
	pipe:addStage("spellstrike-message", "after", "track-and-clamp")
	pipe:on("spellstrike-message", "Spellstrike", stage_hitMessage)
end
