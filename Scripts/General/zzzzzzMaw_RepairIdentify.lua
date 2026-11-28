-- zzzzzzMaw_RepairIdentify.lua -- Austerity: repair and identify by skill, in the background.
-- Other modes keep MAW's auto-repair and click-to-identify; every handler here returns at once.
--
-- Every regeneration tick (5 game minutes, about 10 real seconds; resting and
-- travel run many ticks at once), for each broken or unidentified item a
-- character carries:
--   every party member who is up (not dead, eradicated, stoned, paralyzed,
--   unconscious or asleep) and has the skill rolls
--       chance = 2*ES / (2*ES + item level)
--   ES = skill x mastery of Repair or Identify Item, items included.
--   One success repairs / identifies the item.
-- When nobody succeeds (so the best character failed too), the item counts a
-- failed attempt. Failed attempts raise the item level used in the chance, and
-- nothing else: x1.25 per failed repair, x2 per failed identify. After 7 failed
-- repairs or 3 failed identifies the item stops rolling: a shop has to do it.
-- A repaired item starts again from 0 failed repairs.
--
-- Item level: an artifact's level is the party's total level, other items use the
-- level they dropped at (their power x5 for old loot without one, the total level
-- when neither is known).
-- The counters live in bits 25-29 of the item's rarity field (zMaw_ItemBits.lua:
-- repair 25-27, identify 28-29). Items without that field (artifacts, map
-- affix rewards, very old loot) keep rolling at their plain item level. Refining
-- an item in Pandora's Cube rewrites the field and clears its counters.
--
-- Artifacts are 100x their level for the identify chance (not for repair): about
-- one rest or a long session in the bag; shops still identify them.
--
-- Clicking an item in your bags no longer repairs or identifies it. Right-clicking
-- an unidentified item in an open chest or on the ground gives it ONE try, with the
-- same chance: if it fails, the item has a failed identify and gets no more tries
-- outside the bags (take it, and the background rolls go on, or leave it). Artifacts
-- carry no counter, so their one try is remembered for the session.
-- MAW's identify hireling identifies everything, now on the tick and on that
-- right-click. The Merge's own hireling professions (Global/NPCFollowersSkills.lua,
-- which loads after this file) still let their items be clicked.
-- In Austerity this replaces the auto-repair in zzMAW-Skills.lua, which skips Austerity.

MawRepairIdentify = MawRepairIdentify or {}
local R = MawRepairIdentify

R.REPAIR_GROWTH = 1.25
R.IDENTIFY_GROWTH = 2
R.REPAIR_MAX = 7		-- failed repairs before the item needs a shop (3 bits)
R.IDENTIFY_MAX = 3		-- failed identifies before the item needs a shop (2 bits)
R.ARTIFACT_IDENTIFY_MULT = 100	-- artifacts: item level x this for the identify chance

local MARKER = 0x40000000
local REPAIR_SHIFT, REPAIR_MASK = 25, 7
local IDENTIFY_SHIFT, IDENTIFY_MASK = 28, 3
local COUNTER_BITS = bit.lshift(0x1F, REPAIR_SHIFT)	-- bits 25-29
local IDENTIFY_PROFESSION = 4

-- failed repairs, failed identifies; nil when the item has no rarity field
function R.counters(it)
	local v = it.BonusExpireTime or 0
	if v <= 0 or v >= 0x80000000 or bit.band(v, MARKER) == 0 then
		return nil
	end
	return bit.band(bit.rshift(v, REPAIR_SHIFT), REPAIR_MASK), bit.band(bit.rshift(v, IDENTIFY_SHIFT), IDENTIFY_MASK)
end

function R.setCounters(it, repairs, identifies)
	local v = bit.band(it.BonusExpireTime, bit.bnot(COUNTER_BITS))
	it.BonusExpireTime = v + bit.lshift(math.min(repairs, REPAIR_MASK), REPAIR_SHIFT)
		+ bit.lshift(math.min(identifies, IDENTIFY_MASK), IDENTIFY_SHIFT)
end

function R.itemLevel(it)
	local total = math.max(getTotalLevel and getTotalLevel() or 1, 1)
	if IsArtifactItem and IsArtifactItem(it) then
		return total
	end
	local L = GetStoredDropLevel and GetStoredDropLevel(it) or 0
	if L <= 0 then
		L = (it.MaxCharges or 0)*5
	end
	if L <= 0 then
		L = total
	end
	return math.max(L, 1)
end

-- the level used for an identify roll
function R.identifyLevel(it, fails)
	local L = R.itemLevel(it)*R.IDENTIFY_GROWTH^(fails or 0)
	if IsArtifactItem and IsArtifactItem(it) then
		L = L*R.ARTIFACT_IDENTIFY_MULT
	end
	return L
end

function R.chance(es, level)
	return 2*es/(2*es + level)
end

local function isDown(pl)
	return pl.Dead ~= 0 or pl.Eradicated ~= 0 or pl.Stoned ~= 0 or pl.Paralyzed ~= 0
		or pl.Unconscious ~= 0 or pl.Asleep ~= 0
end

-- ES of every party member who is up and has the skill
local function rollers(skill)
	local list = {}
	for i = 0, Party.High do
		local pl = Party[i]
		if not isDown(pl) then
			local s, m = SplitSkill(pl:GetSkill(skill))
			if s*m > 0 then
				list[#list + 1] = s*m
			end
		end
	end
	return list
end

local function anySuccess(list, level)
	local hit = false
	for _, es in ipairs(list) do
		if math.random() < R.chance(es, level) then
			hit = true
		end
	end
	return hit
end

local function identifyHireling()
	for _, v in pairs(vars and vars.NPCFollowers or {}) do
		if Game.NPC[v] and Game.NPC[v].Profession == IDENTIFY_PROFESSION then
			return true
		end
	end
	return false
end

local function name(it)
	return it:T().Name
end

-- one item: repair and identify rolls; returns status texts
function R.tickItem(it, repairers, identifiers, hireling, out)
	local repairs, identifies = R.counters(it)
	local counted = repairs ~= nil
	repairs, identifies = repairs or 0, identifies or 0

	if it.Broken then
		if repairs < R.REPAIR_MAX and #repairers > 0 then
			local level = R.itemLevel(it)*R.REPAIR_GROWTH^repairs
			if anySuccess(repairers, level) then
				it.Broken = false
				repairs = 0
				out[#out + 1] = "Repaired " .. name(it)
			elseif counted then
				repairs = repairs + 1
				if repairs >= R.REPAIR_MAX then
					out[#out + 1] = name(it) .. " can't be repaired by your party: take it to a shop"
				end
			end
		end
	elseif repairs > 0 then
		repairs = 0	-- repaired some other way (a shop)
	end

	if not it.Identified then
		if hireling then
			it.Identified = true
			out[#out + 1] = "Identified " .. name(it)
		elseif identifies < R.IDENTIFY_MAX and #identifiers > 0 then
			local level = R.identifyLevel(it, identifies)
			if anySuccess(identifiers, level) then
				it.Identified = true
				out[#out + 1] = "Identified " .. name(it)
			elseif counted then
				identifies = identifies + 1
				if identifies >= R.IDENTIFY_MAX then
					out[#out + 1] = name(it) .. " can't be identified by your party: take it to a shop"
				end
			end
		end
	end

	if counted then
		local old_r, old_i = R.counters(it)
		if old_r ~= repairs or old_i ~= identifies then
			R.setCounters(it, repairs, identifies)
		end
	end
end

-- fires once per living character per tick: that character's items
function events.Regeneration(t)
	local pl = t.Player
	if not pl or not vars.AusterityMode then
		return
	end
	local repairers, identifiers, hireling
	local out = {}
	local items = pl.Items
	for k = 1, items.High do
		local it = items[k]
		if it.Number ~= 0 and (it.Broken or not it.Identified or (R.counters(it) or 0) > 0) then
			repairers = repairers or rollers(const.Skills.Repair)
			identifiers = identifiers or rollers(const.Skills.IdentifyItem)
			if hireling == nil then
				hireling = identifyHireling()
			end
			R.tickItem(it, repairers, identifiers, hireling, out)
		end
	end
	if #out > 0 then
		Game.ShowStatusText(out[#out])
	end
end

-- clicking no longer repairs or identifies (these run after MAW's own checks)
function events.CanRepairItem(t)
	if vars.AusterityMode then
		t.CanRepair = false
	end
end

-- is this item record in one of the party's inventories?
local function inPartyBags(it)
	local p = it["?ptr"]
	for i = 0, Party.High do
		local items = Party[i].Items
		for k = 1, items.High do
			if items[k]["?ptr"] == p then
				return true
			end
		end
	end
	return false
end

local triedThisSession = {}	-- items without a counter (artifacts): one try each

-- the one try outside the bags; true when the item ends up identified
function R.tryOutsideBags(it, key)
	local repairs, identifies = R.counters(it)
	if identifies ~= nil and identifies > 0 then
		return false
	end
	if identifies == nil and triedThisSession[key] then
		return false
	end
	if identifyHireling() then
		it.Identified = true
		Game.ShowStatusText("Identified " .. name(it))
		return true
	end
	local identifiers = rollers(const.Skills.IdentifyItem)
	if #identifiers == 0 then
		return false	-- nobody can try: nothing used up
	end
	if anySuccess(identifiers, R.identifyLevel(it, 0)) then
		it.Identified = true
		Game.ShowStatusText("Identified " .. name(it))
		return true
	end
	if identifies ~= nil then
		R.setCounters(it, repairs, 1)
	else
		triedThisSession[key] = true
	end
	Game.ShowStatusText("Couldn't identify " .. name(it) .. ": take it or leave it")
	return false
end

-- right-click: one try in an open chest or on the ground, never in the bags
function events.CanIdentifyItem(t)
	if not vars.AusterityMode then
		return
	end
	local it = t.Item
	t.CanIdentify = it ~= nil and it.Identified == true
	if not it or it.Number == 0 or it.Identified then
		return
	end
	local outside = t.Object ~= nil
		or (Game.CurrentScreen == const.Screens.Chest and not inPartyBags(it))
	if outside then
		local key = (t.ObjectIndex and ("object " .. t.ObjectIndex) or tostring(it["?ptr"]))
			.. " " .. tostring(Map and Map.Name) .. " " .. it.Number
		t.CanIdentify = R.tryOutsideBags(it, key)
	end
end

-- console check on the item in the mouse: print(MawRepairIdentify.report(Mouse.Item))
function R.report(it)
	local repairs, identifies = R.counters(it)
	local L = R.itemLevel(it)
	local function best(skill)
		local b = 0
		for _, es in ipairs(rollers(skill)) do b = math.max(b, es) end
		return b
	end
	local rep, idf = best(const.Skills.Repair), best(const.Skills.IdentifyItem)
	return string.format("item level %d, failed repairs %s, failed identifies %s | best repair ES %d: %.0f%% | best identify ES %d: %.0f%%",
		L, tostring(repairs), tostring(identifies),
		rep, 100*R.chance(rep, L*R.REPAIR_GROWTH^(repairs or 0)),
		idf, 100*R.chance(idf, R.identifyLevel(it, identifies)))
end
