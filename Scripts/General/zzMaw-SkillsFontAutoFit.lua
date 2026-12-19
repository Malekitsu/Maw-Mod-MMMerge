-- zzMaw-SkillsFontAutoFit.lua
-- Dynamically switches the Character Skills screen to Game.Smallnum_fnt
-- whenever either skill column (Weapons+Magic or Armor+Misc) would overflow
-- the bottom of the Skills frame. Both the rendered text and the clickable
-- row hitboxes / section headers stay pixel-aligned.
--
-- MM8 / Merge addresses (verified against mm8.exe):
--   0x5DB918  Game.Arrus_fnt   (font ptr; byte +5 = pixel height, default 19)
--   0x5DB91C  Game.Lucida_fnt  (font ptr; byte +5 = pixel height, default 17)
--   0x5DB938  Game.Smallnum_fnt(font ptr; byte +5 = pixel height, default 14)
--   0x4F3D84  "lucida"         (cstr passed to GUIFont ctor at 0x418D0C)
--   0x50166C  "smallnumfont"   (cstr resolved to Smallnum_fnt in 0x4C42E1)
--   0x418C72..0x419BE8  SkillsWindow::Build (builds text buttons & hitboxes)
--   0x419C9E..0x419FA6  SkillsPaint         (draws title & 4 section headers)

if Game.Version ~= 8 then
	return
end

local MAX_BOTTOM_Y = 332          -- bottom inner edge of the Skills frame (640x480 UI)
local SHRINK_SECTION_HEADERS = true -- scale Weapons/Magic/Armor/Misc headers Arrus -> Lucida when shrunk

local ARRUS_FNT_ADDR    = 0x5DB918
local LUCIDA_FNT_ADDR   = 0x5DB91C
local SMALLNUM_FNT_ADDR = 0x5DB938

local LUCIDA_NAME_ADDR   = 0x4F3D84 -- "lucida"
local SMALLNUM_NAME_ADDR = 0x50166C -- "smallnumfont"

local PLAYERS_ARRAY_ADDR = 0xB2187C
local PLAYER_STRIDE      = 0x1D28

-- Mutable pointer slot read by our 0x418D0C patch when constructing [ebx + 0x2b0] (GUIFont).
local fontNameSlot = mem.StaticAlloc(4)
mem.u4[fontNameSlot] = LUCIDA_NAME_ADDR

local function getPlayerByIndex(idx)
	if idx and idx >= 0 and idx <= Party.PlayersArray.High then
		return Party.PlayersArray[idx]
	end
	if Game.CurrentPlayer >= 0 and Game.CurrentPlayer <= Party.High then
		return Party[Game.CurrentPlayer]
	end
	return nil
end

local function getPlayerByPtr(ptr)
	if ptr and ptr >= PLAYERS_ARRAY_ADDR then
		local delta = ptr - PLAYERS_ARRAY_ADDR
		if delta % PLAYER_STRIDE == 0 then
			local idx = math.floor(delta / PLAYER_STRIDE)
			if idx >= 0 and idx <= Party.PlayersArray.High then
				return Party.PlayersArray[idx]
			end
		end
	end
	for i = 0, Party.High do
		if Party[i]["?ptr"] == ptr then
			return Party[i]
		end
	end
	if Game.CurrentPlayer >= 0 and Game.CurrentPlayer <= Party.High then
		return Party[Game.CurrentPlayer]
	end
	return nil
end

local function hasLearnedSkill(pl, id)
	if Skillz and Skillz.get then
		local raw = Skillz.get(pl, id)
		if raw then
			local rank = SplitSkill(raw)
			return rank and rank > 0
		end
	end
	if id >= 0 and id < 39 then
		local rank = SplitSkill(pl.Skills[id])
		return rank and rank > 0
	end
	return false
end

local function arrCount(arr)
	local ok, n = pcall(function()
		return arr.Count
	end)
	if ok and type(n) == "number" then
		return n
	end
	ok, n = pcall(function()
		return #arr
	end)
	if ok and type(n) == "number" then
		return n
	end
	return 0
end

local function countVisibleRows(pl, arr)
	if not arr then
		return 1
	end
	local n = arrCount(arr)
	local learned = 0
	for i = 0, n - 1 do
		local id = arr[i]
		if id ~= nil and hasLearnedSkill(pl, id) then
			learned = learned + 1
		end
	end
	-- When a category has 0 learned skills, the engine renders a "None" row.
	return math.max(learned, 1)
end

-- Exact vertical layout formula from 0x418C72 / 0x419C9E:
--   y_top   = 2*H + 28
--   cat1    = n1 * (H - 3)
--   gap     = 2*H - 6
--   cat2    = n2 * (H - 3)
--   rowH    = H - 3
--   bottomY = 4*H + 22 + (n1 + n2 + 1) * (H - 3)
local function shouldShrinkForPlayer(pl, lucidaPtr)
	if not pl or not lucidaPtr or lucidaPtr == 0 then
		return false
	end
	local smallPtr = mem.u4[SMALLNUM_FNT_ADDR]
	if smallPtr == 0 or smallPtr == lucidaPtr then
		return false
	end
	local h = mem.u1[lucidaPtr + 5]
	if h <= 3 then
		return false
	end
	local dl = Game.DialogLogic
	if not dl then
		return false
	end
	local nLeft  = countVisibleRows(pl, dl.WeaponSkills) + countVisibleRows(pl, dl.MagicSkills)
	local nRight = countVisibleRows(pl, dl.ArmorSkills)  + countVisibleRows(pl, dl.MiscSkills)
	local maxRows = math.max(nLeft, nRight)
	local bottomY = 4 * h + 22 + (maxRows + 1) * (h - 3)
	return bottomY > MAX_BOTTOM_Y
end

------------------------------------------------------------------------
-- 1. SkillsWindow::Build (0x418C72 .. 0x419BE8)
--    Builds every skill row GUITextButton + clickable hitbox rectangle
--    and creates the window's GUIFont at [ebx + 0x2b0].
------------------------------------------------------------------------

-- Replace `push 0x4F3D84` (5B) with `push dword [ds:fontNameSlot]`.
mem.asmpatch(0x418D0C, string.format("push dword [ds:0x%X]", fontNameSlot), 5)

local buildSavedLucida = 0

-- Entry of SkillsWindow::Build (`mov eax, 0x4e6a36`, 5B). ecx = SkillsWindow*.
mem.autohook(0x418C72, function(d)
	buildSavedLucida = 0
	mem.u4[fontNameSlot] = LUCIDA_NAME_ADDR

	local ok, shrink = pcall(function()
		local playerIdx = mem.i4[d.ecx + 0x128]
		local pl = getPlayerByIndex(playerIdx)
		return shouldShrinkForPlayer(pl, mem.u4[LUCIDA_FNT_ADDR])
	end)
	if ok and shrink then
		local origLucida = mem.u4[LUCIDA_FNT_ADDR]
		local smallPtr   = mem.u4[SMALLNUM_FNT_ADDR]
		if origLucida ~= 0 and smallPtr ~= 0 then
			buildSavedLucida = origLucida
			mem.u4[LUCIDA_FNT_ADDR] = smallPtr
			mem.u4[fontNameSlot]    = SMALLNUM_NAME_ADDR
		end
	end
end, 5)

-- Sole exit path of SkillsWindow::Build (`mov ecx, [ebp-0xc]; pop edi; pop esi`, 5B).
mem.autohook(0x419BDA, function()
	if buildSavedLucida ~= 0 then
		mem.u4[LUCIDA_FNT_ADDR] = buildSavedLucida
		buildSavedLucida = 0
	end
	mem.u4[fontNameSlot] = LUCIDA_NAME_ADDR
end, 5)

------------------------------------------------------------------------
-- 2. SkillsPaint (0x419C9E .. 0x419FA6)
--    Draws the background, title bar ("Skills for X" / "Skill Points"),
--    and the 4 section headers ("Weapons", "Magic", "Armor", "Misc").
--    Hook starts at 0x419DFE (right AFTER the title bar is drawn) so the
--    title stays full-size Arrus while the 4 section headers align with
--    the shrunk Smallnum rows.
------------------------------------------------------------------------

local paintSavedLucida = 0
local paintSavedArrus  = 0

-- Right before "Weapons" header (`push dword ptr [0x601654]`, 6B). [esp+0x18] = Player*.
mem.autohook(0x419DFE, function(d)
	paintSavedLucida = 0
	paintSavedArrus  = 0

	local ok, shrink = pcall(function()
		local plPtr = mem.u4[d.esp + 0x18]
		local pl = getPlayerByPtr(plPtr)
		return shouldShrinkForPlayer(pl, mem.u4[LUCIDA_FNT_ADDR])
	end)
	if ok and shrink then
		local origLucida = mem.u4[LUCIDA_FNT_ADDR]
		local origArrus  = mem.u4[ARRUS_FNT_ADDR]
		local smallPtr   = mem.u4[SMALLNUM_FNT_ADDR]
		if origLucida ~= 0 and smallPtr ~= 0 then
			paintSavedLucida = origLucida
			mem.u4[LUCIDA_FNT_ADDR] = smallPtr
			if SHRINK_SECTION_HEADERS and origArrus ~= 0 then
				paintSavedArrus = origArrus
				mem.u4[ARRUS_FNT_ADDR] = origLucida
			end
		end
	end
end, 6)

-- Sole exit path after "Misc" header finishes (`mov [0x519334], eax`, 5B).
mem.autohook(0x419F9D, function()
	if paintSavedLucida ~= 0 then
		mem.u4[LUCIDA_FNT_ADDR] = paintSavedLucida
		paintSavedLucida = 0
	end
	if paintSavedArrus ~= 0 then
		mem.u4[ARRUS_FNT_ADDR] = paintSavedArrus
		paintSavedArrus = 0
	end
end, 5)
