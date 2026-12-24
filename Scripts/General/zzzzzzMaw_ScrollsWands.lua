-- zzzzzzMaw_ScrollsWands.lua -- Austerity: scrolls and wands.
--
-- Scrolls cast at the reader's level as their rank (at most 1023, the most a rank can hold),
-- at Grandmaster. With the Buff Rework on, a buff scroll gives the buff at that rank and the
-- reader's level, under the usual buff caps (getCasterBuffSkill in zzMaw-Spells).
-- A scroll's buff lasts SCROLL_BUFF_TIME (2 game hours, about 4 real minutes of walking;
-- resting and travel use it up), wherever you go: with the Buff Rework on it is kept across
-- maps until then (MAW otherwise drops pedestal and scroll buffs on entering another outdoor
-- map) and ended when the time is up. Buffs the Buff Rework doesn't keep (Fly, Invisibility),
-- and every scroll buff with the Buff Rework off, have the timed buffs the scroll set cut to
-- that time. Recasting the buff yourself, or a pedestal, takes it over. Pedestal and temple
-- buffs are unchanged.
--
-- Wands
--   * never run out: a shot at 1 charge leaves it at 1 charge;
--   * a shot fired while the wand holds more than 2 charges deals 33% more damage (the spell
--     and its enchant damage; spellstrike's weapon part is added later and doesn't get it);
--   * the shot casts at the user's own rank and mastery in the spell's school and costs the
--     spell's mana for that mastery, less the regen an average character of the user's level
--     gets during the spell's recovery: their own Meditation mastery, their class's mana per
--     level (Game.Classes.SPFactor) and MAW's estimated Meditation rank for the level
--     (getPlayerEstimatedManaFor, Formulas.spRegenPerSec), never below 0;
--   * a user with no rank in the school, or without the mana, fires it as before: rank 8,
--     Novice, free.
-- Shops sell neither: a restock or a renew (R) leaves a wand's or a spell scroll's slot empty.
-- Other modes keep the game's scrolls and wands.

local SCROLL_MASTERY = 4
local SCROLL_BUFF_TIME = 2*const.Hour
local MAX_RANK = 1023				-- Merge keeps a rank in the low 10 bits of a skill word
local WAND_SKILL, WAND_MASTERY = 8, 1		-- what the game queues a wand shot with (mm8.exe 0x42DAE5)
local WAND_BONUS_ABOVE = 2			-- more charges than this before the shot: more damage
local WAND_BONUS_MULT = 1.33
-- item kinds shops don't sell, as MAW's vars.shopType keeps them (EquipStat + 1)
local NOT_SOLD = {[13] = true, [16] = true}	-- wands, spell scrolls
local SEC_PER_RECOVERY = 2.1333/128		-- seconds per recovery unit
local NEW_OBJECT_AGE = 32			-- a projectile younger than this belongs to the cast just made

-- mm8.exe 0x42DB03: "dec dword [eax]" (eax = the wand's Charges) right after a wand shot is
-- queued, then "mov eax, [esi+0x1C08]" (esi = the player); at 0 charges the game deletes the wand
local WAND_CHARGE_DEC = 0x42DB03
local WAND_CHARGE_DEC_BYTES = "\255\8\139\134\8\28\0\0"

local function active()
	return MawCore.Formulas.austerity()
end

local pendingWand = {}	-- [roster index] = {charges = before the shot}, from the charge hook to the cast
local pendingTag	-- the boosted wand cast being made: {owner, spell, mult}
local wandShots = {}	-- [map object index] = {owner, spell, x, y, z, mult}

---------------------------------------------------------------------------------------------
-- wand charges
---------------------------------------------------------------------------------------------

function events.GameInitialized2()
	if mem.string(WAND_CHARGE_DEC, #WAND_CHARGE_DEC_BYTES, true) ~= WAND_CHARGE_DEC_BYTES then
		print("zzzzzzMaw_ScrollsWands: unexpected code at the wand charge update, wands left as they are")
		return
	end
	mem.autohook(WAND_CHARGE_DEC, function(d)
		if not active() then
			return
		end
		local charges = mem.i4[d.eax]
		local index = (d.esi - Party.PlayersArray["?ptr"])/Party.PlayersArray[0]["?size"]
		pendingWand[index] = {charges = charges}
		if charges <= 1 then
			mem.i4[d.eax] = charges + 1	-- the game takes one off again: it stays at 1
		end
	end)
end

---------------------------------------------------------------------------------------------
-- wand casts at the user's skill
---------------------------------------------------------------------------------------------

-- Meditation regen per second of an average character of this level, with this character's
-- Meditation mastery and class mana per level
local function averageRegen(pl)
	local _, mm = SplitSkill(pl:GetSkill(const.Skills.Meditation))
	local perLevel = Game.Classes.SPFactor[pl.Class] or 0
	if mm < 1 or perLevel <= 0 then
		return 0
	end
	local level = pl.LevelBase
	local pool = getPlayerEstimatedManaFor(level, perLevel)
	return MawCore.Formulas.spRegenPerSec(pool, estimateCasterSkill(level), mm)
end

local function wandCast(t, charges)
	if charges > WAND_BONUS_ABOVE then
		pendingTag = {owner = t.PlayerIndex*8 + 4, spell = t.SpellId, mult = WAND_BONUS_MULT}
		RunNextTick(function()
			local p = pendingTag
			pendingTag = nil
			if not p then
				return
			end
			for i = 0, Map.Objects.High do
				local obj = Map.Objects[i]
				if obj.Type ~= 0 and obj.Owner == p.owner and obj.Spell == p.spell and obj.Age < NEW_OBJECT_AGE then
					wandShots[i] = {owner = p.owner, spell = p.spell, x = obj.StartX, y = obj.StartY, z = obj.StartZ, mult = p.mult}
				end
			end
		end)
	end

	local pl = t.Player
	if t.SpellId < 1 or t.SpellId > 99 then
		return
	end
	local s, m = SplitSkill(pl:GetSkill(11 + math.ceil(t.SpellId/11)))
	if s < 1 or m < 1 then
		return	-- no rank in the school: the old wand shot
	end
	local cost = Game.Spells[t.SpellId].SpellPoints[m] or 0
	local regen = averageRegen(pl)*getSpellDelay(pl, t.SpellId)*SEC_PER_RECOVERY
	local net = math.max(0, math.ceil(cost - regen))
	if pl.SP < net then
		return	-- can't pay: the old wand shot
	end
	pl.SP = pl.SP - net
	t.Skill, t.Mastery = s, m
end

---------------------------------------------------------------------------------------------
-- a scroll's buff lasts SCROLL_BUFF_TIME
---------------------------------------------------------------------------------------------

local function buffRework()
	return vars.MAWSETTINGS ~= nil and vars.MAWSETTINGS.buffRework == "ON"
end

-- every buff's expiry now, keyed "p:<party buff>" and "c:<roster index>:<buff>"
local function buffTimes()
	local t = {}
	for i, b in Party.SpellBuffs do
		t["p:" .. i] = b.ExpireTime
	end
	for _, pl in Party do
		local id = pl:GetIndex()
		for i, b in pl.SpellBuffs do
			t["c:" .. id .. ":" .. i] = b.ExpireTime
		end
	end
	return t
end

local function buffAt(key)
	local i = key:match("^p:(%d+)$")
	if i then
		return Party.SpellBuffs[tonumber(i)]
	end
	local id, b = key:match("^c:(%d+):(%d+)$")
	if id then
		return Party.PlayersArray[tonumber(id)].SpellBuffs[tonumber(b)]
	end
end

-- Buff Rework off: the buffs a scroll just set are the ones whose expiry moved when it was
-- read (looked for over the next few frames, the cast lands after this event); they are cut
-- to end at `ends`
local function cutScrollBuffs(before, ends, tries)
	local found = false
	for key, expire in pairs(buffTimes()) do
		if expire ~= before[key] and expire > Game.Time then
			local ok, b = pcall(buffAt, key)
			if ok and b and b.ExpireTime > ends then
				b.ExpireTime = ends
			end
			found = true
		end
	end
	if not found and tries > 0 then
		RunNextTick(function()
			cutScrollBuffs(before, ends, tries - 1)
		end)
	end
end

local function watchScrollBuffs(ends)
	local before = buffTimes()
	RunNextTick(function()
		cutScrollBuffs(before, ends, 10)
	end)
end

-- Buff Rework on: the scroll's buffs are vars.mawbuff entries holding a map name (zzMaw-Spells);
-- vars.scrollBuffEnds[spell] is when each one ends
local function forget(spell)
	if vars.scrollBuffSkill then
		vars.scrollBuffSkill[spell] = nil
	end
	vars.scrollBuffEnds[spell] = nil
end

local function checkScrollBuffs(retag)
	if not (active() and vars.scrollBuffEnds and vars.mawbuff) then
		return
	end
	local changed = false
	for spell, ends in pairs(vars.scrollBuffEnds) do
		local where = vars.mawbuff[spell]
		if type(where) == "number" or type(where) == "table" or where == "Temple" then
			forget(spell)	-- recast by a character or at a temple: not the scroll's any more
		elseif Game.Time >= ends or not buffRework() then
			if type(where) == "string" then
				vars.mawbuff[spell] = false
				changed = true
			end
			forget(spell)
		elseif retag and where ~= Map.Name then
			--MAW drops pedestal and scroll buffs on entering another outdoor map (LoadMap in
			--zzMaw-Spells, which runs before this file): a scroll's buff is kept until it ends
			vars.mawbuff[spell] = Map.Name
			changed = true
		end
	end
	if changed and buffRework() and mawBuffApply then
		mawBuffApply()
	end
end

function events.LoadMap()
	checkScrollBuffs(true)
end

function events.GameInitialized2()
	MawCore.Scheduler.every("scrolls/buffEnds", 2000, function()
		checkScrollBuffs(false)
	end)
end

---------------------------------------------------------------------------------------------
-- scrolls and wands at cast time
---------------------------------------------------------------------------------------------

function events.PlayerCastSpell(t)
	if not active() or t.RemoteData then
		return
	end
	if t.IsSpellScroll then
		local level = t.Player.LevelBase
		t.Skill, t.Mastery = math.min(level, MAX_RANK), SCROLL_MASTERY
		vars.scrollBuffSkill = vars.scrollBuffSkill or {}
		vars.scrollBuffSkill[t.SpellId] = {t.Skill, SCROLL_MASTERY, level}
		local ends = Game.Time + SCROLL_BUFF_TIME
		local id = t.SpellId
		-- the buffs the Buff Rework keeps in vars.mawbuff (zzMaw-Spells)
		if buffRework() and (buffSpell and buffSpell[id] or utilitySpell and utilitySpell[id]) then
			vars.scrollBuffEnds = vars.scrollBuffEnds or {}
			vars.scrollBuffEnds[t.SpellId] = ends
		else
			watchScrollBuffs(ends)
		end
		return
	end
	-- a pedestal's buff takes the slot a scroll's buff had (both are kept by map name)
	if t.TargetKind == 4 then
		if vars.scrollBuffSkill then
			vars.scrollBuffSkill[t.SpellId] = nil
		end
		if vars.scrollBuffEnds then
			vars.scrollBuffEnds[t.SpellId] = nil
		end
	end
	local p = pendingWand[t.PlayerIndex]
	pendingWand[t.PlayerIndex] = nil
	if p and t.Skill == WAND_SKILL and t.Mastery == WAND_MASTERY then
		wandCast(t, p.charges)
	end
end

---------------------------------------------------------------------------------------------
-- +33% damage for shots from a wand with more than 2 charges
---------------------------------------------------------------------------------------------

local function shotMult(data)
	local obj = data.Object
	if obj then
		local tag = data.ObjectIndex and wandShots[data.ObjectIndex]
		if tag and tag.owner == obj.Owner and tag.spell == obj.Spell
				and tag.x == obj.StartX and tag.y == obj.StartY and tag.z == obj.StartZ then
			return tag.mult
		end
		-- hit in the same frame it was cast, before the tick that tags it
		local p = pendingTag
		if p and obj.Owner == p.owner and obj.Spell == p.spell and obj.Age < NEW_OBJECT_AGE then
			return p.mult
		end
	elseif pendingTag and data.Player and data.PlayerIndex and data.PlayerIndex*8 + 4 == pendingTag.owner
			and data.Spell == pendingTag.spell then
		return pendingTag.mult	-- a spell without a projectile, resolved during the cast
	end
end

function events.CalcSpellDamage(t)
	if not active() then
		return
	end
	local data = WhoHitMonster()
	local mult = data and shotMult(data)
	if mult then
		t.Result = t.Result*mult
	end
end

function events.LoadMap()
	pendingWand, pendingTag, wandShots = {}, nil, {}
end

---------------------------------------------------------------------------------------------
-- no wands or spell scrolls in shops
---------------------------------------------------------------------------------------------

-- the shop's index in Game.ShopItems, as zzMaw-Items' mawStoreShop / refreshItems work it out
local function shopIndex()
	local id = Game:GetCurrentHouse()
	if not id or id > 133 then
		return
	end
	if isRedone then
		if id > 35 then
			id = id + 2
		end
		if id > 75 then
			id = id + 2
		end
	end
	return id
end

local function removeUnsold()
	local id = shopIndex()
	if not id then
		return
	end
	for _, stock in ipairs{Game.ShopItems[id], Game.ShopSpecialItems[id]} do
		for i = 0, 11 do
			local it = stock[i]
			if it.Number > 0 and NOT_SOLD[it:T().EquipStat + 1] then
				it.Number = 0
			end
		end
	end
	-- the renew picks new items from the kinds the shop stocked: none of these among them
	local kinds = vars.shopType and vars.shopType[id]
	if kinds then
		for i = #kinds, 1, -1 do
			if NOT_SOLD[kinds[i]] then
				table.remove(kinds, i)
			end
		end
	end
end

-- after zzMaw-Items' handler, which records the shop's kinds in vars.shopType
function events.ShopItemsGenerated(t)
	if active() then
		removeUnsold()
	end
end

function events.GameInitialized2()
	local renew = refreshItems
	if type(renew) ~= "function" then
		return
	end
	function refreshItems(...)
		renew(...)
		if active() then
			removeUnsold()
		end
	end
end
