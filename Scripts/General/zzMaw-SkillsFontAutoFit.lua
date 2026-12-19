-- zzMaw-SkillsFontAutoFit.lua
-- Dynamically switches the Character Skills screen to Game.Smallnum_fnt
-- whenever either skill column (Weapons+Magic or Armor+Misc) would overflow
-- the bottom of the Skills frame. Both the rendered text, clickable row
-- hitboxes, and all 4 section headers stay pixel-aligned.
--
-- MM8 / Merge addresses (verified against mm8.exe):
--   0x5DB918  Game.Arrus_fnt    (font ptr; byte +5 = pixel height, default 19)
--   0x5DB91C  Game.Lucida_fnt   (font ptr; byte +5 = pixel height, default 17)
--   0x5DB938  Game.Smallnum_fnt (font ptr; byte +5 = pixel height, default 14)
--   0x4F3D84  "lucida"          (cstr passed to GUIFont ctor at 0x418D0C)
--   0x50166C  "smallnumfont"    (cstr resolved to Smallnum_fnt in 0x4C42E1)
--   0x418C72..0x419BE8  SkillsWindow::Build (builds text buttons & hitboxes)
--   0x419109            SkillsWindow::Build right after Magic y-start (ecx)
--   0x419856            SkillsWindow::Build right after Misc  y-start (ecx)
--   0x419C9E..0x419FA6  SkillsPaint         (draws title & 4 section headers)

if Game.Version ~= 8 then
	return
end

local MAX_BOTTOM_Y = 332            -- bottom inner edge of the Skills frame (640x480 UI)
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

-- Per-player layout captured directly from SkillsWindow::Build so SkillsPaint
-- always places every section header at the exact pixel coordinates of the built rows.
local builtLayout = {}

local function getPlayerByIndex(idx)
	if idx and idx >= 0 and idx <= Party.PlayersArray.High then
		return Party.PlayersArray[idx]
	end
	if Game.CurrentPlayer >= 0 and Game.CurrentPlayer <= Party.High then
		return Party[Game.CurrentPlayer]
	end
	return nil
end

local function getPlayerIndexByPtr(ptr)
	if ptr and ptr >= PLAYERS_ARRAY_ADDR then
		local delta = ptr - PLAYERS_ARRAY_ADDR
		if delta % PLAYER_STRIDE == 0 then
			local idx = math.floor(delta / PLAYER_STRIDE)
			if idx >= 0 and idx <= Party.PlayersArray.High then
				return idx
			end
		end
	end
	for i = 0, Party.High do
		if Party[i]["?ptr"] == ptr then
			return Party[i]:GetIndex()
		end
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
	local seen = {}
	local learned = 0
	for i = 0, n - 1 do
		local id = arr[i]
		if id ~= nil and not seen[id] and hasLearnedSkill(pl, id) then
			seen[id] = true
			learned = learned + 1
		end
	end
	-- When a category has 0 learned skills, the engine renders a "None" row.
	return math.max(learned, 1)
end

-- Exact vertical layout formula from 0x418C72 / 0x419C9E:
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
--    Builds every skill row GUITextButton + clickable hitbox rectangle,
--    creates the window's GUIFont at [ebx + 0x2b0], and records the
--    exact Magic & Misc header Y directly from the engine's own ecx.
------------------------------------------------------------------------

-- Replace `push 0x4F3D84` (5B) with `push dword [ds:fontNameSlot]`.
mem.asmpatch(0x418D0C, string.format("push dword [ds:0x%X]", fontNameSlot), 5)

local buildSavedLucida = 0
local buildState       = nil

-- Entry of SkillsWindow::Build (`mov eax, 0x4e6a36`, 5B). ecx = SkillsWindow*.
mem.autohook(0x418C72, function(d)
	buildSavedLucida = 0
	buildState = nil
	mem.u4[fontNameSlot] = LUCIDA_NAME_ADDR

	local ok, playerIdx, shrink = pcall(function()
		local idx = mem.i4[d.ecx + 0x128]
		local pl = getPlayerByIndex(idx)
		return idx, shouldShrinkForPlayer(pl, mem.u4[LUCIDA_FNT_ADDR])
	end)
	if not ok then
		return
	end

	local origLucida = mem.u4[LUCIDA_FNT_ADDR]
	local smallPtr   = mem.u4[SMALLNUM_FNT_ADDR]
	local activeFont = origLucida
	local shrunk     = false

	if shrink and origLucida ~= 0 and smallPtr ~= 0 then
		buildSavedLucida = origLucida
		mem.u4[LUCIDA_FNT_ADDR] = smallPtr
		mem.u4[fontNameSlot]    = SMALLNUM_NAME_ADDR
		activeFont = smallPtr
		shrunk     = true
	end

	local yHdr1 = nil
	if shrunk and activeFont ~= 0 then
		local h = mem.u1[activeFont + 5]
		if h > 3 then
			-- Nudge top headers ("Weapons"/"Armor") up 4px so they have the same
			-- 15px clearance above row 1 as "Magic"/"Misc" under Smallnum_fnt.
			yHdr1 = 2 * h + 24
		end
	end

	buildState = {
		shrunk = shrunk,
		yHdr1  = yHdr1,
		yMagic = nil,
		yMisc  = nil,
	}
	if playerIdx ~= nil then
		builtLayout[playerIdx] = buildState
	end
end, 5)

-- Right after `lea ecx, [ecx + edx*2 - 6]` for Magic (0x419109: `lea edx, [ebx+edx*4+0x1f0]`, 7B).
-- SkillsBuild places Magic row 1 at (ecx + H - 3), so the header belongs at (ecx - 4).
mem.autohook(0x419109, function(d)
	if buildState then
		buildState.yMagic = d.ecx - 4
	end
end, 7)

-- Right after `lea ecx, [ecx + edx*2 - 6]` for Misc (0x419856: `lea edx, [ebx+edx*4+0x1f0]`, 7B).
-- SkillsBuild places Misc row 1 at (ecx + H - 3), so the header belongs at (ecx - 4).
mem.autohook(0x419856, function(d)
	if buildState then
		buildState.ecxMisc = d.ecx
		buildState.yMisc = d.ecx - 4
	end
end, 7)

-- First Misc row actual Y (0x41989B: `mov eax, [0xf01a4c]`, 5B, right after `mov [ebp-0x1c], eax`).
mem.autohook(0x41989B, function(d)
	if buildState and not buildState.firstMiscRowY then
		buildState.firstMiscRowY = d.eax
		if buildState.shrunk then
			buildState.yMisc = d.eax - 15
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
	buildState = nil
end, 5)

------------------------------------------------------------------------
-- 2. SkillsPaint (0x419C9E .. 0x419FA6)
--    Draws the background, title bar ("Skills for X" / "Skill Points"),
--    and the 4 section headers ("Weapons", "Magic", "Armor", "Misc").
--    Uses the exact Y coordinates captured from SkillsWindow::Build.
------------------------------------------------------------------------

local paintSavedLucida = 0
local paintSavedArrus  = 0
local activePaintState = nil

-- Right before "Weapons" header (`push dword ptr [0x601654]`, 6B). [esp+0x18] = Player*.
mem.autohook(0x419DFE, function(d)
	paintSavedLucida = 0
	paintSavedArrus  = 0
	activePaintState = nil

	local ok, state = pcall(function()
		local plPtr = mem.u4[d.esp + 0x18]
		local idx = getPlayerIndexByPtr(plPtr)
		return idx ~= nil and builtLayout[idx] or nil
	end)
	if not ok or not state then
		return
	end

	activePaintState = state
	if state.shrunk then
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

-- Patch Y arg on the 4 section header DrawText calls in SkillsPaint.
mem.autohook(0x419E39, function(d) -- "Weapons"
	if activePaintState and activePaintState.yHdr1 then
		mem.i4[d.esp + 4] = activePaintState.yHdr1
	end
end, 5)
mem.autohook(0x419EC2, function(d) -- "Magic"
	if activePaintState and activePaintState.yMagic then
		mem.i4[d.esp + 4] = activePaintState.yMagic
	end
end, 5)
mem.autohook(0x419F05, function(d) -- "Armor"
	if activePaintState and activePaintState.yHdr1 then
		mem.i4[d.esp + 4] = activePaintState.yHdr1
	end
end, 5)
-- Before `push ebx` for "Misc" (0x419F86: `push edi; push edi; push edi; push esi; push ebp`, 5B).
-- zzMAW-Skills.lua's mawTick_MiscSkillsUI() prepends leading '\n' bytes to
-- Game.GlobalTxt[143] ("Misc") to compensate for SkillsPaint ignoring Skillz
-- armor skills; strip those '\n' bytes here because yMisc already comes from
-- SkillsWindow::Build's exact row coordinate.
mem.autohook(0x419F86, function(d) -- "Misc"
	if activePaintState and activePaintState.yMisc then
		d.ebx = activePaintState.yMisc
		local p = d.esi
		local stripped = 0
		while stripped < 16 and mem.u1[p] == 10 do
			p = p + 1
			stripped = stripped + 1
		end
		d.esi = p
	end
end, 5)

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
	activePaintState = nil
end, 5)
