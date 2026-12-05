-- MeleeSchool.lua -- Austerity: a "Melee" school for every class line.
--
-- Each class line gets whichever of Water, Spirit and Dark Magic none of its
-- promotions can learn (in that order of preference) and sees it as "Melee"
-- while that character is selected, the way the Death Knight sees Frost /
-- Blood / Unholy. Instead of spells the school teaches weapon abilities,
-- unlocked by mastery (no spell books). They cost no mana: recovery is the
-- price. Each rank adds 1% to every ability's damage multiplier.
--
--   Novice       Hamstring  next weapon hit: 50% damage, slows the target,
--                           twice the recovery
--   Expert       Lunge      next weapon hit: 250% damage, twice the recovery,
--                           and double damage taken until that recovery ends
--   Master       Multishot  a fan of arrows from the bow (1/3/5/7 by Bow
--                           mastery), 40% of a bow shot each, normal recovery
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
MeleeSchool.NAMES = {[HAMSTRING] = "Hamstring", [LUNGE] = "Lunge", [MULTISHOT] = "Multishot", [WHIRLWIND] = "Whirlwind"}
local REACH = 400			-- Whirlwind: edge distance, as Spellstrike's melee range
local SHOT_RANGE = 8000		-- Multishot: farthest monster it aims at
local SPRAY = const.Spells.PoisonSpray	-- Multishot borrows Poison Spray's fan...
local ARROW_OBJ = 545					-- ...with arrows (ObjList "Arrow") instead of poison
local SHOOT, SHOOT_FIRE = 133, 134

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
		return string.format("Your next weapon hit deals %s%% damage and slows the target to half speed (a quarter with a Grandmaster weapon). That hit takes twice the normal recovery.\n\nThe slow lasts %ss with a Novice weapon up to %ss with a Grandmaster one, x1.015 per 3 ranks of the weapon (the bow for a bow hit), the way Ascension lengthens the Slow spell. Physical resistance shortens it.\n\nCast it again to cancel.", pct(m), secs(1), secs(4))
	elseif ability == LUNGE then
		return string.format("Your next weapon hit deals %s%% damage and takes twice the normal recovery. Until that recovery ends you take double damage. It does not stack.\n\nCast it again to cancel.", pct(m))
	elseif ability == MULTISHOT then
		return string.format("Fires a fan of arrows at the nearest monster: 1, 3, 5 or 7 arrows at Bow Novice, Expert, Master or Grandmaster, each dealing %s%% of a bow shot as physical damage. No double arrow and no Grandmaster fire arrows. Normal bow recovery. Needs a bow.", pct(m))
	elseif ability == WHIRLWIND then
		return string.format("Strikes every monster within reach with a melee hit dealing %s%% damage each. Takes twice the normal recovery.", pct(m))
	end
	return ""
end

local function schoolText(pl)
	return string.format("Melee is the art of fighting with weapons. Instead of spells it teaches combat abilities that use your weapon's damage, one at each mastery. They cost no mana: their price is recovery time, and the school cannot learn spells from books.\n\nEach rank adds %s%% to the damage of every ability (now +%s%%). The school's mastery goes as high as your class's best weapon mastery.\n",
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
-- reads "Melee" and its four slots show the abilities at no mana. reset()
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
	Skillz.setName(host, "Melee")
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
		Game.ShowStatusText("Melee abilities come with mastery, not from books")
	end
end

-- ===========================================================================
-- Abilities
-- ===========================================================================

local armed = {}	-- [player index] = HAMSTRING / LUNGE, waiting for the next weapon hit
local exposed = {}	-- [player index] = true while a Lunge's recovery runs
local whirl			-- {id =, mult =} while Whirlwind's hits resolve
local shotPending = {}	-- [player index] = true from Multishot to its direct cast
local shotArrows = {}	-- [object index] = {id =, mult =, time =} for Multishot's arrows
local sprayBackup		-- Poison Spray's projectile and costs while Multishot borrows it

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

-- recovery: the ability's own, overriding whatever the engine set
local function setRecovery(pl, delay)
	RunNextTick(function()
		pl:SetRecoveryDelay(delay)
	end)
end

-- the next weapon hit's recovery counts twice
local function doubleRecovery(pl, bow)
	local delay = pl:GetAttackDelay(bow)
	RunNextTick(function()
		if Game.TurnBased then
			pl:SetRecoveryDelay(2*delay)
			return
		end
		local left = pl.RecoveryDelay
		pl:SetRecoveryDelay(delay)
		pl.RecoveryDelay = pl.RecoveryDelay + left
	end)
end

local function whirlwind(pl)
	local id = pl:GetIndex()
	local mult = MeleeSchool.mult(pl, WHIRLWIND)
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
	whirl = {id = id, mult = mult}
	for _, i in ipairs(targets) do
		local ok, err = pcall(MawCore.Engine.hitMonsterFromPlayer, pl, i)
		if not ok then
			whirl = nil
			error(err)
		end
	end
	whirl = nil
	setRecovery(pl, 2*delay)
end

-- Multishot borrows Poison Spray: arrows for projectiles and no mana cost,
-- for exactly the one direct cast; sprayRestore() puts both back
local function sprayBorrow()
	if sprayBackup then
		return
	end
	local sp = Game.Spells[SPRAY]
	sprayBackup = {obj = Game.SpellObjId[SPRAY], cost = {}}
	for i = 1, 4 do
		sprayBackup.cost[i] = sp["SpellPoints" .. masteryName[i]]
		sp["SpellPoints" .. masteryName[i]] = 0
	end
	Game.SpellObjId[SPRAY] = ARROW_OBJ
end

local function sprayRestore()
	if not sprayBackup then
		return
	end
	local sp = Game.Spells[SPRAY]
	for i = 1, 4 do
		sp["SpellPoints" .. masteryName[i]] = sprayBackup.cost[i]
	end
	Game.SpellObjId[SPRAY] = sprayBackup.obj
	sprayBackup = nil
end

-- if the direct cast never comes through, give Poison Spray back anyway
local function sprayWatchdog(id, ticks)
	RunNextTick(function()
		if not shotPending[id] then
			return
		end
		if ticks <= 0 then
			shotPending[id] = nil
			sprayRestore()
		else
			sprayWatchdog(id, ticks - 1)
		end
	end)
end

local function multishot(pl)
	local bow = pl:GetActiveItem(2)
	local s, m = SplitSkill(pl:GetSkill(S.Bow))
	if not bow or GetWeaponSkillFor(pl, bow) ~= S.Bow or s <= 0 then
		Game.ShowStatusText("Multishot needs a bow")
		return
	end
	local target, best = nil, SHOT_RANGE
	for i = 0, Map.Monsters.High do
		local mon = Map.Monsters[i]
		if hostileAlive(mon) then
			local d = edgeDistance(mon)
			if d < best then
				target, best = i, d
			end
		end
	end
	if not target then
		Game.ShowStatusText("No target")
		return
	end
	local id = pl:GetIndex()
	-- queued next tick: the spell slot being processed now is cleared after this event
	RunNextTick(function()
		shotPending[id] = true
		sprayBorrow()
		CastSpellDirect(SPRAY, s, math.max(m, 1), id, target, nil, 3)
		sprayWatchdog(id, 30)
	end)
end

local function toggleArm(pl, ability)
	local id = pl:GetIndex()
	if armed[id] == ability then
		armed[id] = nil
		Game.ShowStatusText(MeleeSchool.NAMES[ability] .. " cancelled")
	else
		armed[id] = ability
		Game.ShowStatusText(MeleeSchool.NAMES[ability] .. ": next weapon hit")
	end
end

local function perform(pl, ability)
	if ability == HAMSTRING or ability == LUNGE then
		toggleArm(pl, ability)
	elseif ability == MULTISHOT then
		multishot(pl)
	elseif ability == WHIRLWIND then
		whirlwind(pl)
	end
end

-- first PlayerCastSpell handler: ability casts end here (handled, so the
-- engine casts nothing); Multishot's own direct cast passes through. Both are
-- marked MeleeDirect so the elementalist and assassin handlers leave them alone
local function castSpell(t)
	if not austerity() then
		return
	end
	local pl, id = t.Player, t.PlayerIndex
	if shotPending[id] and t.SpellId == SPRAY then
		shotPending[id] = nil
		t.MeleeDirect = true
		BeginGrabObjects()
		local mult = MeleeSchool.mult(pl, MULTISHOT)
		local delay = pl:GetAttackDelay(true)
		RunNextTick(function()
			local base = Map.Objects[0]["?ptr"]
			for _, o in ipairs{GrabObjects()} do
				if o.Spell == SPRAY then
					shotArrows[(o["?ptr"] - base)/o["?size"]] = {id = id, mult = mult, time = Game.Time}
				end
			end
			sprayRestore()
			pl:SetRecoveryDelay(delay)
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

	-- Multishot's arrows: a bow shot each, physical, at the ability's multiplier
	if obj and data.ObjectIndex and data.Spell == SPRAY then
		local arrow = shotArrows[data.ObjectIndex]
		if arrow and arrow.id == id then
			shotArrows[data.ObjectIndex] = nil
			t.Result = arrowHit(pl, t.Monster)*arrow.mult
			t.DamageKind = const.Damage.Phys
			t.MeleeAbility, t.MeleeAbilityMulti = true, true
		end
		return
	end

	-- Whirlwind's hits: real melee hits at the ability's multiplier
	if whirl and whirl.id == id and obj == nil and t.DamageKind == const.Damage.Phys then
		t.Result = t.Result*whirl.mult
		t.MeleeAbility, t.MeleeAbilityMulti, t.MeleeAbilityMult = true, true, whirl.mult
		return
	end

	-- Hamstring / Lunge: the next weapon hit
	local ability = armed[id]
	if not ability then
		return
	end
	local bow
	if obj == nil and t.DamageKind == const.Damage.Phys then
		bow = false
	elseif obj and (data.Spell == SHOOT or data.Spell == SHOOT_FIRE) then
		bow = true
	else
		return
	end
	armed[id] = nil
	local mult = MeleeSchool.mult(pl, ability)
	t.Result = t.Result*mult
	t.MeleeAbility, t.MeleeAbilityMult = true, mult
	doubleRecovery(pl, bow)
	if ability == HAMSTRING then
		hamstring(t, pl, bow)
	else
		exposed[id] = true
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

	function events.LoadMap()
		applyCaps()
		armed, exposed, shotPending, shotArrows = {}, {}, {}, {}
		sprayRestore()
	end

	function events.Action(t)
		spellbook(t)
	end

	function events.CanLearnSpell(t)
		canLearnSpell(t)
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
		ascension = function(customIndex)
			MeleeSchool.reset()
			ascend(customIndex)
			if austerity() then
				MeleeSchool.apply(customIndex or Game.CurrentPlayer)
			end
		end
	end
end
