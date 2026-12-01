-- zzzzzzMaw_PermanentBuffs.lua -- quality of life for games with Buff Rework
-- off: buffs your party casts with its own spells no longer run out. Their
-- strength and mana cost stay exactly as normal; you just don't have to
-- recast them. With Buff Rework on this file does nothing (the rework keeps
-- buffs on by itself). Delete the file to go back to normal durations.
--
-- How it tells your buffs from others: when a party member casts a spell
-- (not a scroll, not an online cast from someone else), it notes every party
-- and character buff that is new or refreshed within the next WINDOW ticks.
-- Only those are kept running. Temple, well, pedestal, potion and NPC buffs
-- are left alone. A kept buff stops being kept once it ends some other way
-- (dispelled, Invisibility broken by attacking, Fly cancelled, and so on).

local KEEP = const.Day*7	-- each check pushes a kept buff at least this far ahead (covers resting and travel)
local WINDOW = 60	-- ticks after a cast in which new or refreshed buffs count as that cast's

local function reworkOff()
	return vars.MAWSETTINGS ~= nil and vars.MAWSETTINGS.buffRework ~= "ON"
end

local function ids(tab)
	local list, seen = {}, {}
	for _, i in pairs(tab) do
		if type(i) == "number" and not seen[i] then
			seen[i] = true
			list[#list + 1] = i
		end
	end
	return list
end
local PARTY_BUFFS = ids(const.PartyBuff)
local PLAYER_BUFFS = ids(const.PlayerBuff)

local function kept()
	vars.permBuffs = vars.permBuffs or {party = {}, players = {}}
	return vars.permBuffs
end

local function snapshot()
	local s = {party = {}, players = {}}
	for _, i in ipairs(PARTY_BUFFS) do
		s.party[i] = Party.SpellBuffs[i].ExpireTime
	end
	for p = 0, Party.High do
		local pl = Party[p]
		local t = {}
		for _, j in ipairs(PLAYER_BUFFS) do
			t[j] = pl.SpellBuffs[j].ExpireTime
		end
		s.players[pl:GetIndex()] = t
	end
	return s
end

local pending = {}

function events.PlayerCastSpell(t)
	if not reworkOff() or t.IsSpellScroll or t.RemoteData then
		return
	end
	pending[#pending + 1] = {snap = snapshot(), ticks = WINDOW}
end

-- mark every buff that got a later expiry than it had when the spell was cast
local function markNew(snap)
	local k = kept()
	local now = Game.Time
	for _, i in ipairs(PARTY_BUFFS) do
		if Party.SpellBuffs[i].ExpireTime > math.max(snap.party[i], now) then
			k.party[i] = true
		end
	end
	for p = 0, Party.High do
		local pl = Party[p]
		local idx = pl:GetIndex()
		local before = snap.players[idx]
		if before then
			for _, j in ipairs(PLAYER_BUFFS) do
				if pl.SpellBuffs[j].ExpireTime > math.max(before[j], now) then
					k.players[idx] = k.players[idx] or {}
					k.players[idx][j] = true
				end
			end
		end
	end
end

function events.Tick()
	if #pending == 0 then
		return
	end
	for n = #pending, 1, -1 do
		local p = pending[n]
		markNew(p.snap)
		p.ticks = p.ticks - 1
		if p.ticks <= 0 then
			table.remove(pending, n)
		end
	end
end

local function keepBuff(buff, now)
	if buff.ExpireTime <= now then
		return false	-- ended some other way: stop keeping it
	end
	if buff.ExpireTime < now + KEEP then
		buff.ExpireTime = now + KEEP
	end
	return true
end

local function extendKept()
	if not reworkOff() or not vars.permBuffs then
		return
	end
	local k = vars.permBuffs
	local now = Game.Time
	for i in pairs(k.party) do
		if not keepBuff(Party.SpellBuffs[i], now) then
			k.party[i] = nil
		end
	end
	for p = 0, Party.High do
		local pl = Party[p]
		local mine = k.players[pl:GetIndex()]
		if mine then
			for j in pairs(mine) do
				if not keepBuff(pl.SpellBuffs[j], now) then
					mine[j] = nil
				end
			end
		end
	end
end

MawAddTimer("permanentBuffs", 1, extendKept)
