-- MeleeSchool.lua -- Austerity: a "Weapon Mastery" school for every class line.
--
-- Each class line gets whichever of Water, Spirit and Dark Magic none of its
-- promotions can learn (in that order of preference) and sees it as "Weapon Mastery"
-- while that character is selected, the way the Death Knight sees Frost /
-- Blood / Unholy. Instead of spells the school teaches weapon abilities,
-- unlocked by mastery (no spell books). They cost no mana: recovery is the
-- price. Each rank adds 1% to every ability's damage multiplier.
--
--   Novice       Hamstring  a melee hit on the nearest monster in reach (with
--                           none in reach and a bow, one poisoned shot): 50%
--                           damage, slows the target, twice the recovery
--   Expert       Lunge      the same hit at 250% damage, twice the recovery, and
--                           double damage taken until that recovery ends
--   Master       Poison     Poison Spray's fan from the bow (1/3/5/7 by Bow
--                Multishot  mastery), 40% of a bow shot each, nothing to
--                           monsters in melee reach, normal recovery; with a
--                           monster in reach, a plain melee attack instead
--   Melee hits come from the engine (to-hit roll, swing); shots are Poison
--   Spray cast directly. Neither makes a spell sound.
--   Grandmaster  Whirlwind  a melee hit on every monster in reach, 40% each,
--                           twice the recovery
--
-- The school's mastery cap is the class's best weapon mastery (melee weapons,
-- bow and unarmed; not blasters), and every character with a cap starts at
-- Novice 1. The four abilities sit in four slots of the host school that no
-- buff, utility or crowd-control system intercepts (Raise Dead, Spirit's
-- Lunge slot, still asks for a character when cast from the book); the cast is
-- caught in PlayerCastSpell before anything else sees it.
--
-- Austerity only: in other modes nothing here runs and the class caps stay as
-- the data tables have them.

local MeleeSchool = {}
MawCore.MeleeSchool = MeleeSchool

local S = const.Skills
local HOSTS = {S.Water, S.Spirit, S.Dark}	-- order of preference
local HOST_NAMES = {[S.Water] = "Water Magic", [S.Spirit] = "Spirit Magic", [S.Dark] = "Dark Magic"}
local WEAPONS = {S.Staff, S.Sword, S.Dagger, S.Axe, S.Spear, S.Bow, S.Mace, S.Unarmed}

local HAMSTRING, LUNGE, MULTISHOT, WHIRLWIND = 1, 2, 3, 4	-- = the mastery that unlocks it
-- ability slots per host school, in unlock order
local SLOTS = {
	[S.Water]  = {26, 29, 24, 32},	-- Ice Bolt, Acid Burst, Poison Spray, Ice Blast
	[S.Spirit] = {45, 53, 54, 52},	-- Detect Life, Raise Dead, Shared Life, Spirit Lash
	[S.Dark]   = {90, 97, 93, 99},	-- Toxic Cloud, Dragon Breath, Shrapmetal, Souldrinker
}
MeleeSchool.SLOTS = SLOTS

-- damage multiplier per ability; each rank of the school adds RANK_PCT
MeleeSchool.PCT = {[HAMSTRING] = 0.50, [LUNGE] = 2.50, [MULTISHOT] = 0.40, [WHIRLWIND] = 0.40}
MeleeSchool.RANK_PCT = 0.01
MeleeSchool.NAMES = {[HAMSTRING] = "Hamstring", [LUNGE] = "Lunge", [MULTISHOT] = "Poison Multishot", [WHIRLWIND] = "Whirlwind"}
local REACH = 400			-- Whirlwind: edge distance, as Spellstrike's melee range
local SHOT_RANGE = 8000		-- Multishot: farthest monster it aims at
local SPRAY = const.Spells.PoisonSpray	-- poisoned shots: Poison Spray's fan and graphics, bow damage
local SHOOT, SHOOT_FIRE = 133, 134

MeleeSchool.SCHOOL_NAME = "Weapon Mastery"

local function austerity()
	return vars ~= nil and vars.AusterityMode == true
end
MeleeSchool.active = austerity

-- ===========================================================================
-- Which school, which cap
-- ===========================================================================

local origCaps			-- [class] = {[skill] = cap}, captured once before any change
local hostOfKind = {}	-- [Kind] = host skill
local capOfClass = {}	-- [class] = melee school cap (0 = none)

local function lineKind(class)
	local extra = Game.ClassesExtra[class]
	return extra and extra.Kind or 0
end

local function captureCaps()
	if origCaps then
		return
	end
	origCaps = {}
	for c = 0, Game.ClassNames.High do
		local caps = Game.Classes.Skills[c]
		local row, best = {}, 0
		if caps then
			for _, sk in ipairs(HOSTS) do
				row[sk] = caps[sk]
			end
			for _, sk in ipairs(WEAPONS) do
				best = math.max(best, caps[sk] or 0)
			end
		end
		origCaps[c] = row
		capOfClass[c] = best
	end
	-- a line's host is the first of HOSTS that none of its classes can learn
	local free = {}
	for c = 0, Game.ClassNames.High do
		local k = lineKind(c)
		if k ~= 0 then
			free[k] = free[k] or {[S.Water] = true, [S.Spirit] = true, [S.Dark] = true}
			for _, sk in ipairs(HOSTS) do
				if (origCaps[c][sk] or 0) > 0 then
					free[k][sk] = nil
				end
			end
		end
	end
	for k, f in pairs(free) do
		for _, sk in ipairs(HOSTS) do
			if f[sk] then
				hostOfKind[k] = sk
				break
			end
		end
	end
end

-- the host school of this player's melee school, or nil
function MeleeSchool.hostOf(pl)
	if not (pl and austerity() and origCaps) then
		return nil
	end
	local host = hostOfKind[lineKind(pl.Class)]
	if host and (capOfClass[pl.Class] or 0) > 0 then
		return host
	end
	return nil
end
local hostOf = MeleeSchool.hostOf

-- Austerity: open the host school up to the class's best weapon mastery and
-- start everyone at Novice 1. Other modes: the data tables' caps.
local function applyCaps()
	captureCaps()
	local on = austerity()
	for c = 0, Game.ClassNames.High do
		local host = hostOfKind[lineKind(c)]
		if host and Game.Classes.Skills[c] then
			Game.Classes.Skills[c][host] = on and math.max(capOfClass[c], origCaps[c][host] or 0) or (origCaps[c][host] or 0)
		end
	end
	if not on then
		return
	end
	for i = 0, Party.High do
		local pl = Party[i]
		local host = hostOf(pl)
		if host and SplitSkill(pl.Skills[host]) == 0 then
			pl.Skills[host] = JoinSkill(1, const.Novice)
		end
	end
end

local function rankBonus(pl)
	local host = hostOf(pl)
	return host and SplitSkill(pl.Skills[host])*MeleeSchool.RANK_PCT or 0
end

function MeleeSchool.mult(pl, ability)
	return MeleeSchool.PCT[ability] + rankBonus(pl)
end

-- the ability behind this spell slot for this player, or nil
function MeleeSchool.abilityOf(pl, spell)
	local host = hostOf(pl)
	if not host then
		return nil
	end
	for i, id in ipairs(SLOTS[host]) do
		if id == spell then
			return i
		end
	end
	return nil
end

local function unlocked(pl, ability)
	local host = hostOf(pl)
	if not host then
		return false
	end
	local _, m = SplitSkill(pl.Skills[host])
	return m >= ability
end

-- ===========================================================================
-- Texts
-- ===========================================================================

local function pct(x)
	return round(x*1000)/10
end

local function abilityText(pl, ability)
	local m = MeleeSchool.mult(pl, ability)
	if ability == HAMSTRING then
		local cc = CCMAP and CCMAP[const.Spells.Slow]
		local function secs(mastery)
			return cc and round(cc.Duration*GetCCMasteryMult(cc, mastery)/const.Minute*MawCore.Formulas.gameMinuteSeconds*10)/10 or 0
		end
		local host = hostOf(pl)
		local wm = host and SplitSkill(pl.Skills[host]) or 0
		local it = pl:GetActiveItem(1)
		local ws = it and SplitSkill(pl:GetSkill(GetWeaponSkillFor(pl, it))) or 0
		local res = (pl.LevelBase/4 + 30)/(1 + 0.01*(wm + ws)) - 30
		local chance = math.max(0.15, 30/(30 + math.max(res, 0)))
		return string.format("A melee attack on the nearest monster in reach dealing %s%% damage that may slow it to half speed (a quarter with a Grandmaster weapon). With nothing in reach and a bow equipped, it fires one poisoned shot at the nearest monster instead. Takes twice the normal recovery.\n\nThe slow lands with the old Slow chance: %s%% against a monster of your level without physical resistance. That is 30/(30 + monster level/4 + physical resistance), improved by 1%% per rank of Weapon Mastery and of the weapon, at least 15%%; bosses resist twice as well.\n\nThe slow lasts %ss with a Novice weapon up to %ss with a Grandmaster one, x1.015 per 3 ranks of the weapon (the bow for a bow hit), the way Ascension lengthens the Slow spell. Physical resistance shortens it.", pct(m), round(chance*100), secs(1), secs(4))
	elseif ability == LUNGE then
		return string.format("A melee attack on the nearest monster in reach dealing %s%% damage. With nothing in reach and a bow equipped, it fires one poisoned shot at the nearest monster instead. Takes twice the normal recovery, and until that recovery ends you take double damage.", pct(m))
	elseif ability == MULTISHOT then
		return string.format("Sprays a fan of poisoned shots at the nearest monster: 1, 3, 5 or 7 shots at Bow Novice, Expert, Master or Grandmaster, each dealing %s%% of a bow shot as physical damage. With a monster in melee reach you make a plain melee attack instead, and shots that reach a monster in melee reach do no damage. No double arrow and no Grandmaster fire arrows. Normal bow recovery. Needs a bow.", pct(m))
	elseif ability == WHIRLWIND then
		return string.format("Strikes every monster within reach with a melee hit dealing %s%% damage each. Takes twice the normal recovery.", pct(m))
	end
	return ""
end

local function schoolText(pl)
	return string.format("Weapon Mastery is the art of fighting with weapons. Instead of spells it teaches combat abilities that use your weapon's damage, one at each mastery. They cost no mana: their price is recovery time, and the school cannot learn spells from books.\n\nEach rank adds %s%% to the damage of every ability (now +%s%%). The school's mastery goes as high as your class's best weapon mastery.\n",
		pct(MeleeSchool.RANK_PCT), pct(rankBonus(pl)))
end

-- SkillTooltip hook: the host school's text for a player who has one
function MeleeSchool.tooltip(pl, id, part)
	local host = hostOf(pl)
	if host ~= id then
		return nil
	end
	if part == 1 then
		return schoolText(pl)
	end
	local ability = part - 1
	if MeleeSchool.NAMES[ability] then
		return "Unlocks " .. MeleeSchool.NAMES[ability]
	end
	return nil
end

-- ===========================================================================
-- Presentation: while a melee-school character is selected the host school
-- reads "Weapon Mastery" and its four slots show the abilities at no mana. reset()
-- puts back exactly what apply() changed.
-- ===========================================================================

local TEXT_FIELDS = {"Name", "Description", "Normal", "Expert", "Master", "GM"}
local applied

function MeleeSchool.reset()
	if not applied then
		return
	end
	for id, saved in pairs(applied.spells) do
		local txt = Game.SpellsTxt[id]
		for k, v in pairs(saved.text) do
			txt[k] = v
		end
		for i = 1, 4 do
			Game.Spells[id]["SpellPoints" .. masteryName[i]] = saved.cost[i]
		end
	end
	Skillz.setName(applied.skill, applied.name)
	applied = nil
end

function MeleeSchool.apply(index)
	MeleeSchool.reset()
	if not (index and index >= 0 and index <= Party.High) then
		return
	end
	local pl = Party[index]
	local host = hostOf(pl)
	if not host then
		return
	end
	applied = {skill = host, name = Skillz.getName(host), spells = {}}
	Skillz.setName(host, MeleeSchool.SCHOOL_NAME)
	for ability, id in ipairs(SLOTS[host]) do
		local txt, sp = Game.SpellsTxt[id], Game.Spells[id]
		local saved = {text = {}, cost = {}}
		for _, k in ipairs(TEXT_FIELDS) do
			saved.text[k] = txt[k]
		end
		for i = 1, 4 do
			saved.cost[i] = sp["SpellPoints" .. masteryName[i]]
			sp["SpellPoints" .. masteryName[i]] = 0
		end
		applied.spells[id] = saved
		txt.Name = MeleeSchool.NAMES[ability]
		txt.Description = abilityText(pl, ability)
		txt.Normal, txt.Expert, txt.Master, txt.GM = "No mana cost", "No mana cost", "No mana cost", "No mana cost"
	end
end

-- a spell's own name, also while apply() shows an ability in its slot: monsters' spells and
-- other characters' real casts keep their names
function MeleeSchool.realName(id)
	local saved = applied and applied.spells[id]
	if saved then
		return saved.text.Name
	end
	local txt = Game.SpellsTxt[id]
	return txt and txt.Name
end

-- ===========================================================================
-- Spellbook and learning
-- ===========================================================================

local function spellbook(t)
	if t.Action ~= 105 or not austerity() then
		return
	end
	local id = Game.CurrentPlayer
	if id < 0 or id > Party.High then
		return
	end
	local pl = Party[id]
	local host = hostOf(pl)
	if not host then
		return
	end
	local first = (host - 12)*11 + 1
	for spell = first, first + 10 do
		pl.Spells[spell] = false
	end
	local _, m = SplitSkill(pl.Skills[host])
	for ability = 1, math.min(m, 4) do
		pl.Spells[SLOTS[host][ability]] = true
	end
end

local function canLearnSpell(t)
	if not austerity() then
		return
	end
	local host = hostOf(t.Player)
	if host and t.Spell and math.floor((t.Spell - 1)/11) + 12 == host then
		t.NeedMastery = 5
		Game.ShowStatusText(MeleeSchool.SCHOOL_NAME .. " abilities come with mastery, not from books")
	end
end

-- ===========================================================================
-- Abilities
-- ===========================================================================

local exposed = {}	-- [player index] = true while a Lunge's recovery runs
local direct		-- {id =, ability =, mult =} while engine melee hits resolve (nil ability = a plain attack)
local pending = {}	-- [player index] = {spell =, ability =, bow =, mult =, delay =} from an ability to its direct cast
local tagged = {}	-- [object index] = {id =, ability =, bow =, mult =} for the projectiles of that cast
local borrowed = {}	-- [spell] = {cost = {}} while an ability borrows that spell
local quiet = false	-- an ability's direct cast is being processed: its cast sound is dropped
local silent = {}	-- [object index] = true: an ability projectile's sounds are dropped

local ai = const.AIState
local gone = {[ai.Dying] = true, [ai.Dead] = true, [ai.Removed] = true, [ai.Summoned] = true, [ai.Invisible] = true}

local function hostileAlive(mon)
	return mon.HP > 0 and mon.Hostile and not gone[mon.AIState]
end

local function edgeDistance(mon)
	local dx, dy = mon.X - Party.X, mon.Y - Party.Y
	local dz = mon.Z + mon.BodyHeight/2 - Party.Z
	return math.sqrt(dx*dx + dy*dy + dz*dz) - mon.BodyRadius
end

local function nearestTarget(range)
	local target, best = nil, range
	for i = 0, Map.Monsters.High do
		local mon = Map.Monsters[i]
		if hostileAlive(mon) then
			local d = edgeDistance(mon)
			if d < best then
				target, best = i, d
			end
		end
	end
	return target
end

local function hasBow(pl)
	local it = pl:GetActiveItem(2)
	return it ~= nil and GetWeaponSkillFor(pl, it) == S.Bow
end

local function later(ticks, f)
	RunNextTick(function()
		if ticks <= 1 then
			f()
		else
			later(ticks - 1, f)
		end
	end)
end

-- recovery: the ability's own, overriding whatever the engine set
local function setRecovery(pl, delay, lunge)
	RunNextTick(function()
		pl:SetRecoveryDelay(delay)
		if lunge then
			exposed[pl:GetIndex()] = true
		end
	end)
end

-- real melee hits from the engine (to-hit roll, the damage pipeline, the
-- usual messages) on these monsters at the ability's multiplier
local function meleeHits(pl, targets, ability, mult)
	direct = {id = pl:GetIndex(), ability = ability, mult = mult}
	for _, i in ipairs(targets) do
		local ok, err = pcall(MawCore.Engine.hitMonsterFromPlayer, pl, i)
		if not ok then
			direct = nil
			error(err)
		end
	end
	direct = nil
end

local function whirlwind(pl)
	local targets = {}
	for i = 0, Map.Monsters.High do
		local mon = Map.Monsters[i]
		if hostileAlive(mon) and edgeDistance(mon) <= REACH then
			targets[#targets + 1] = i
		end
	end
	if #targets == 0 then
		Game.ShowStatusText("No monster in reach")
		return
	end
	-- GetAttackDelay also refreshes damageMultiplier, which the melee recompute reads
	local delay = pl:GetAttackDelay(false)
	meleeHits(pl, targets, WHIRLWIND, MeleeSchool.mult(pl, WHIRLWIND))
	setRecovery(pl, 2*delay)
end

-- An ability that fires borrows Poison Spray for exactly one direct cast at no
-- mana cost; restore() puts the costs back.
local function borrow(spell)
	if borrowed[spell] then
		return
	end
	local sp = Game.Spells[spell]
	local b = {cost = {}}
	for i = 1, 4 do
		b.cost[i] = sp["SpellPoints" .. masteryName[i]]
		sp["SpellPoints" .. masteryName[i]] = 0
	end
	borrowed[spell] = b
end

local function restore(spell)
	local b = borrowed[spell]
	if not b then
		return
	end
	local sp = Game.Spells[spell]
	for i = 1, 4 do
		sp["SpellPoints" .. masteryName[i]] = b.cost[i]
	end
	borrowed[spell] = nil
end

local function restoreAll()
	for spell in pairs(borrowed) do
		restore(spell)
	end
end

-- if the direct cast never comes through, give the spell back anyway
local function watchdog(id, ticks)
	RunNextTick(function()
		local p = pending[id]
		if not p then
			return
		end
		if ticks <= 0 then
			pending[id] = nil
			restore(p.spell)
			MawCore.Engine.clearDirectCastTarget(p.target)
		else
			watchdog(id, ticks - 1)
		end
	end)
end

-- a poisoned shot or fan from the bow: Poison Spray cast directly, its
-- projectiles carrying a bow shot. Queued next tick: the spell slot being
-- processed now is cleared after this event
local function fire(pl, p, mastery, target)
	local id = pl:GetIndex()
	local s = SplitSkill(pl:GetSkill(S.Bow))
	p.spell = SPRAY
	p.target = target
	RunNextTick(function()
		pending[id] = p
		borrow(SPRAY)
		CastSpellDirect(SPRAY, math.max(s, 1), mastery, id, target, nil, 3)
		watchdog(id, 30)
	end)
end

-- Poison Multishot: the fan, or a plain melee attack when a monster is in reach
local function multishot(pl)
	local _, m = SplitSkill(pl:GetSkill(S.Bow))
	if not hasBow(pl) then
		Game.ShowStatusText(MeleeSchool.NAMES[MULTISHOT] .. " needs a bow")
		return
	end
	local close = nearestTarget(REACH)
	if close then
		local delay = pl:GetAttackDelay(false)
		meleeHits(pl, {close}, nil, 1)
		setRecovery(pl, delay)
		return
	end
	local target = nearestTarget(SHOT_RANGE)
	if not target then
		Game.ShowStatusText("No target")
		return
	end
	fire(pl, {ability = MULTISHOT, bow = true, mult = MeleeSchool.mult(pl, MULTISHOT),
		delay = pl:GetAttackDelay(true)}, math.max(m, 1), target)
end

-- Hamstring / Lunge: a melee hit on the nearest monster in reach; with
-- nothing in reach and a bow equipped, a single poisoned shot at the nearest
local function strike(pl, ability)
	local mult = MeleeSchool.mult(pl, ability)
	local target = nearestTarget(REACH)
	if target then
		local delay = pl:GetAttackDelay(false)
		meleeHits(pl, {target}, ability, mult)
		setRecovery(pl, 2*delay, ability == LUNGE)
		return
	end
	if not hasBow(pl) then
		Game.ShowStatusText("No monster in reach")
		return
	end
	target = nearestTarget(SHOT_RANGE)
	if not target then
		Game.ShowStatusText("No target")
		return
	end
	-- GetAttackDelay also refreshes damageMultiplier, which the shot reads
	fire(pl, {ability = ability, bow = true, mult = mult, delay = 2*pl:GetAttackDelay(true)}, 1, target)
end

local function perform(pl, ability)
	if ability == HAMSTRING or ability == LUNGE then
		strike(pl, ability)
	elseif ability == MULTISHOT then
		multishot(pl)
	elseif ability == WHIRLWIND then
		whirlwind(pl)
	end
end

-- first PlayerCastSpell handler: ability casts end here (handled, so the
-- engine casts nothing); an ability's own direct cast passes through, its
-- projectiles tagged and silenced. Both are marked MeleeDirect so the
-- elementalist and assassin handlers leave them alone
local function castSpell(t)
	if not austerity() then
		return
	end
	local pl, id = t.Player, t.PlayerIndex
	local p = pending[id]
	if p and t.SpellId == p.spell then
		pending[id] = nil
		t.MeleeDirect = true
		quiet = true
		BeginGrabObjects()
		RunNextTick(function()
			quiet = false
			local base = Map.Objects[0]["?ptr"]
			for _, o in ipairs{GrabObjects()} do
				if o.Spell == p.spell then
					local i = (o["?ptr"] - base)/o["?size"]
					tagged[i] = {id = id, ability = p.ability, bow = p.bow, mult = p.mult}
					silent[i] = true
				end
			end
			restore(p.spell)
			MawCore.Engine.clearDirectCastTarget(p.target)
			pl:SetRecoveryDelay(p.delay)
			if p.ability == LUNGE then
				exposed[id] = true
			end
		end)
		return
	end
	local ability = MeleeSchool.abilityOf(pl, t.SpellId)
	if not ability or t.IsSpellScroll then
		return
	end
	t.Handled = true
	t.MeleeDirect = true	-- class handlers that key on spell ids skip it
	if unlocked(pl, ability) then
		perform(pl, ability)
	end
end

-- the abilities sound like a plain weapon hit: no cast or projectile sounds
local function playSound(t)
	if quiet then
		t.Allow = false
		return
	end
	local ref = t.ObjRef
	if ref and ref % 8 == 2 and silent[(ref - 2)/8] then
		t.Allow = false
	end
end

-- ===========================================================================
-- Damage
-- ===========================================================================

local function rollDice(lo, hi)
	if hi < lo then
		hi = lo
	end
	return round((math.random(lo, hi) + math.random(lo, hi))/2)
end

local function mightLevelSwap(pl, mon)
	local might = pl:GetMight()
	return (1 + GetMightDamageMultiplier(might, safeGetMonsterLevel(mon)))
		/(1 + GetMightDamageMultiplier(might, pl.LevelBase))
end

-- one bow shot's arrow, enchants included, before resistances
local function arrowHit(pl, mon)
	local idx = pl:GetIndex()
	local damage = rollDice(pl:GetRangedDamageMin(), pl:GetRangedDamageMax())
	local speed = damageMultiplier and damageMultiplier[idx] and damageMultiplier[idx].Ranged or 1
	damage = damage*speed*mightLevelSwap(pl, mon)
	local _, critMult, success = getCritInfo(pl, false, safeGetMonsterLevel(mon))
	if success then
		damage = damage*critMult
		MawCore.DamageState.setCrit(true)
	end
	local it = pl:GetActiveItem(2)
	if it then
		local crit = success and critMult or nil
		damage = damage + (calcFireAuraDamage(pl, it, 0, true, false, "damage", crit) or 0)
		if enchantbonusdamage[it.Bonus2] then
			damage = damage + (calcEnchantDamage(pl, it, 0, true, false, "damage", crit) or 0)
		end
	end
	if pl.Weak > 0 then
		damage = damage*0.5
	end
	return damage
end

local function hamstring(t, pl, bow)
	local skill = S.Bow
	if not bow then
		local it = pl:GetActiveItem(1)
		skill = it and GetWeaponSkillFor(pl, it) or S.Unarmed
	end
	local s, m = SplitSkill(pl:GetSkill(skill))
	local cc = CCMAP and CCMAP[const.Spells.Slow]
	if not cc then
		return
	end
	local mon = t.Monster
	-- lands with the old (pre-February) CC chance, Austerity's CC rule: 30/(30 + level/4
	-- + physical resistance), the gap closed 1% per rank of Weapon Mastery and of the
	-- weapon used, at least 15%; bosses count the excess double (calcEffectChance)
	if calcEffectChance and oldCCResistance then
		local host = hostOf(pl)
		local wm = host and SplitSkill(pl.Skills[host]) or 0
		local lvl = math.min(getMonsterLevel(mon), 255)
		local newLevel = calcEffectChance(lvl, oldCCResistance(mon, const.Damage.Phys), wm + s, 0.01, mon)
		if math.random() >= math.max(0.15, 30/(30 + newLevel/4)) then
			return
		end
	end
	local duration = cc.Duration*GetCCMasteryMult(cc, m)*1.015^(s/3)/(1 + (mon.Resistances[4]%1000)/100)
	duration = calcDebuffDuration(mon, cc, duration)
	if duration > 0 then
		local buff = mon.SpellBuffs[const.MonsterBuff.Slow]
		buff.ExpireTime = math.max(buff.ExpireTime, Game.Time + duration)
		buff.Power = m >= 4 and 4 or 2
		MawCore.Sync.monsterBuffChanged(t.MonsterIndex, const.MonsterBuff.Slow)
	end
end

-- after weapon-recompute, before resistances
local function stage_melee(t)
	if not austerity() then
		return
	end
	local data = t.Hit
	if not (data and data.Player) then
		return
	end
	local pl = data.Player
	local id = pl:GetIndex()
	local obj = data.Object

	-- poisoned shots: Poison Multishot's fan (a bow shot each, nothing to a
	-- monster in melee reach) and the bow version of Hamstring / Lunge
	if obj and data.ObjectIndex and data.Spell == SPRAY then
		local i = data.ObjectIndex
		local shot = tagged[i]
		if shot and shot.id == id then
			tagged[i] = nil
			later(30, function()
				silent[i] = nil
			end)
			t.Result = arrowHit(pl, t.Monster)*shot.mult
			t.DamageKind = const.Damage.Phys
			t.MeleeAbility = true
			t.AbilityName = MeleeSchool.NAMES[shot.ability]
			if shot.ability == MULTISHOT then
				t.MeleeAbilityMulti = true
				if edgeDistance(t.Monster) <= REACH then
					t.Result = 0
				end
			elseif shot.ability == HAMSTRING then
				hamstring(t, pl, true)
			end
		end
		return
	end

	-- engine melee hits: Whirlwind, Hamstring, Lunge (a plain attack keeps its numbers)
	if direct and direct.ability and direct.id == id and obj == nil and t.DamageKind == const.Damage.Phys then
		local ability = direct.ability
		t.Result = t.Result*direct.mult
		t.MeleeAbility, t.MeleeAbilityMult = true, direct.mult
		t.AbilityName = MeleeSchool.NAMES[ability]
		if ability == WHIRLWIND then
			t.MeleeAbilityMulti = true
		elseif ability == HAMSTRING then
			hamstring(t, pl, false)
		end
	end
end

-- player damage: a Lunge's recovery doubles what you take
local function pstage_exposed(t)
	local pl = t.Player
	if not pl then
		return
	end
	local id = pl:GetIndex()
	if exposed[id] then
		if pl.RecoveryDelay > 0 then
			t.Result = t.Result*2
		else
			exposed[id] = nil
		end
	end
end

-- ===========================================================================
-- Start
-- ===========================================================================

function MeleeSchool.start()
	local Damage = MawCore.Damage
	Damage.pipe:addStage("melee-school", "after", "weapon-recompute")
	Damage.pipe:on("melee-school", "MeleeSchool", stage_melee)
	Damage.playerPipe:addStage("melee-exposed", "before", "legendaries-and-shields")
	Damage.playerPipe:on("melee-exposed", "MeleeSchool", pstage_exposed)

	-- ahead of every other handler: buff, CC and class handlers key on the spell id
	events.AddFirst("PlayerCastSpell", castSpell)

	function events.PlaySound(t)
		playSound(t)
	end

	function events.LoadMap()
		applyCaps()
		exposed, pending, tagged, silent = {}, {}, {}, {}
		quiet = false
		restoreAll()
	end

	function events.Action(t)
		spellbook(t)
	end

	function events.CanLearnSpell(t)
		canLearnSpell(t)
	end

	-- monster info: the game writes a monster's spell names from the spell texts, which show
	-- the selected character's abilities in the slots; put the spells' own names back
	function events.BuildMonsterInformationBox(t)
		local mon = t.Monster
		if not applied or not mon then
			return
		end
		for field, id in pairs{SpellFirst = mon.Spell, SpellSecond = mon.Spell2} do
			local line = t[field]
			local saved = id and id > 0 and applied.spells[id]
			if saved and line and line.Text then
				local i, j = line.Text:find(Game.SpellsTxt[id].Name, 1, true)
				if i then
					line.Text = line.Text:sub(1, i - 1) .. saved.text.Name .. line.Text:sub(j + 1)
				end
			end
		end
	end

	-- presentation rides on the two places that rewrite spell texts and costs
	-- for the selected character; both are globals/fields read at call time
	function events.GameInitialized2()
		local present = MawCore.Classes.present
		MawCore.Classes.present = function(id)
			MeleeSchool.reset()
			present(id)
			if austerity() then
				MeleeSchool.apply(id)
			end
		end
		local ascend = ascension
		ascension = function(customIndex, only)
			MeleeSchool.reset()
			ascend(customIndex, only)
			if austerity() then
				MeleeSchool.apply(customIndex or Game.CurrentPlayer)
			end
		end
	end
end
