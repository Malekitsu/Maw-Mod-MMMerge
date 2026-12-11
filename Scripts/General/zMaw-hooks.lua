
do
	-- Hook registers come back as SIGNED i4 (RSMem: i4 returns n-0x100000000
	-- for n >= 0x80000000) while ["?ptr"] is an unsigned address. Subtracting
	-- them mixes the two conventions, so any pointer past 2GB makes the
	-- difference wrap by 2^32 and the index lands wildly out of bounds.
	local function asPointer(v)
		if v < 0 then
			return v + 0x100000000
		end
		return v
	end

	local function getSFTItem(p)
		local i = (asPointer(p) - Game.SFTBin.Frames["?ptr"]) / Game.SFTBin.Frames[0]["?size"]
		return Game.SFTBin.Frames[i]
	end

	-- cosmetic change: some monsters (mainly bosses) can be larger
	local scaleHook = function(indoor)
		return function(d)
			local t = {Scale = d.eax, Frame = getSFTItem(d.ebx)}
			t.MonsterIndex, t.Monster = internal.GetMonster(asPointer(indoor and d.edi or (d.edi - 0x9A)))
			events.call("MonsterSpriteScale", t)
			d.eax = t.Scale
		end
	end

	-- outdoor
	mem.autohook2(0x47AC26, scaleHook())
	mem.autohook2(0x47AC46, scaleHook())

	-- indoor
	mem.autohook2(0x43D02E, scaleHook(true))
	mem.autohook2(0x43D04D, scaleHook(true))
end


-- make strafe speed always half of forward speed
--   currently strafe speed is always half of forward walking speed
--   this doubles running strafe speed
--   this quadruples flying running strafe speed
do
	local hooks = HookManager()
	do
		local function asmpatch(p, code, size)
			-- workaround for the fact that mem.asmpatch doesn't currently handle
			-- the case when GetInstructionSize(p) < GetHookSize(p) correctly
			local size1 = mem.GetInstructionSize(p)
			local size2 = size or mem.GetHookSize(p)
			if size1 < size2 then
				mem.nop(p, size1)
			end
			return mem.asmhook(p, code, size2)
		end
		local function patch(p, code)
			return hooks.AddEx(true, asmpatch, p, code)
		end



		local code = [[
			test byte ptr [0xb21730], 0x2
			jnz @f
			sar eax, 0x1
		@@:
		]]

		patch(0x471a15, code)
		patch(0x471a45, code)
		patch(0x471a84, code)
		patch(0x471ab4, code)

		code = [[
			test byte ptr [0xb21730], 0x2
			jnz @running
			sar eax, 0x1
			jmp @f
		@running:
			cmp dword ptr [0xb215a4], 0x0
			jz @f
			shl eax, 0x1
		@@:
		]]

		patch(0x472cea, code)
		patch(0x472d18, code)
		patch(0x472d59, code)
		patch(0x472d87, code)
	end

	function events.GameInitialized1()
		hooks.Switch(fasterStrafing)
	end
end


-- make moving backwards always the same speed as moving forwards
--   this was aready the case when walking and flying, so this only adjusts running while on the ground
if false then
	local hooks = HookManager()
	do
		local code = [[
			shl eax, 0x1
		]]
		hooks.asmhook(0x471c2f, code)
		hooks.asmhook(0x471c64, code)

		code = [[
			cmp dword ptr [ebp - 0x38], 0x0
			jz @shift
			cmp dword ptr [ebp - 0x60], 0x0
			jz @f
		@shift:
			shl eax, 0x1
		@@:
		]]
		hooks.asmhook(0x473044, code)
		hooks.asmhook(0x473078, code)
	end

	function events.GameInitialized1()
		hooks.Switch(fasterBackpedaling)
	end
end

do
	local hooks = HookManager()
	do
		local code = [[
			sar eax, 0x1
		]]
		hooks.asmhook(0x471b51, code)
		hooks.asmhook(0x471b86, code)

		hooks.asmhook(0x472e1f, code)
		hooks.asmhook(0x472e53, code)

		code = [[
			cmp dword ptr [ebp - 0x38], 0x0
			jz @f
			cmp dword ptr [ebp - 0x60], 0x0
			jnz @f
			sar eax, 0x1
		@@:
		]]

		hooks.asmhook(0x473044, code)
		hooks.asmhook(0x473078, code)

		-- handle flying
		hooks.AddMem(0x472ffa, 1)
		hooks.AddMem(0x473031, 1)
		mem.IgnoreProtection(true)
		mem.u1[0x472ffa] = 0x1
		mem.u1[0x473031] = 0x1
		mem.IgnoreProtection(false)
	end

	function events.GameInitialized1()
		hooks.Switch(slowerBackpedaling)
	end
end

local function safeGet(get, p)
	if type(p) ~= "number" or p == 0 then
		return nil, nil
	end
	local ok, index, obj = pcall(get, p)
	if ok then
		return index, obj
	end
	return nil, nil
end

mem.hookfunction(0x4256DB, 0, 4, function(d, def, this, mon, range, bonus)
	local t = {
		Range = range,
		Bonus = bonus,
		Result = def(this, mon, range, bonus) ~= 0,
	}
	t.PlayerIndex, t.Player = safeGet(internal.GetPlayer, this)
	t.MonsterIndex, t.Monster = safeGet(internal.GetMonster, mon)
	local engineResult = t.Result
	--your own formula gets first refusal; returning nil keeps the engine roll
	local customChance
	if t.Player and t.Monster and MawCore and MawCore.Formulas
			and MawCore.Formulas.mawPlayerHitChance then
		customChance = MawCore.Formulas.mawPlayerHitChance(t.Player, t.Monster, range, bonus)
		if customChance then
			t.Result = customChance >= math.random()
		end
	end
	--event handlers still have the final say
	events.cocalls("PlayerHitOrMiss", t)
	return t.Result and 1 or 0
end)

-- temple main screen: the engine splits the free space by the number of
-- visible topics with no zero check (idiv edi at 0x4b5d85)
mem.asmhook(0x4b5d84, [[
test edi, edi
jnz @ok
inc edi
@ok:
]])

-- UI message loop (0x43318b): ebx, esi and edi are constants for the whole
-- function. Something run while handling a message can hand them back
-- changed and the next message then reads Party through garbage (crash at
-- 0x4026F8). Put them back at every loop head and log the message that did it.
MawRegisterGuardHits = 0
local GUARD_LOG_LIMIT = 20
mem.autohook(0x4331aa, function(d)
	if d.edi == 0xB20E90 and d.esi == 0xFEB360 and d.ebx == 0 then
		return
	end
	MawRegisterGuardHits = MawRegisterGuardHits + 1
	if MawRegisterGuardHits <= GUARD_LOG_LIMIT then
		local f = io.open("MawRegisterGuard.log", "a")
		if f then
			f:write(string.format("%s action %s: ebx=%s esi=%s edi=%s map=%s\n",
				os.date("%Y-%m-%d %H:%M:%S"), tostring(mem.i4[d.esp + 0x1c]),
				tostring(d.ebx), tostring(d.esi), tostring(d.edi), tostring(Map and Map.Name)))
			f:close()
		end
	end
	d.edi, d.esi, d.ebx = 0xB20E90, 0xFEB360, 0
end)

local lastPlayer
local selectionLoading = true

local function selectionWritten()
	local selected = Game.CurrentPlayer
	if selected == lastPlayer then
		return
	end
	local old = lastPlayer
	lastPlayer = selected
	if not selectionLoading then
		events.call("SelectedPlayerChanged", {Player = selected, Old = old})
	end
end

for _, p in ipairs{
	0x40494F, 0x40495A, 0x4068D5, 0x4068DC, 0x406BFE, 0x406C05, 0x406CF3, 0x406CFA, 0x4071FF,
	0x42FF9F, 0x42FFAF, 0x430147, 0x43044E, 0x430AE4, 0x432423, 0x432433, 0x432595, 0x432AD5, 0x432B3A,
	0x45CCCD, 0x461697, 0x48DFDE, 0x48E03D, 0x49061F, 0x492B2F,
} do
	mem.autohook2(p, selectionWritten)
end

local patchBase = Game.Dll["?ptr"]
if patchBase then
	for rva, code in pairs{
		[0x411D5] = "\xC7\x00\x01\x00\x00\x00",
		[0x42941] = "\xC7\x05\x50\x93\x51\x00\x01\x00\x00\x00",
		[0x4419D] = "\xB8\xDC\x7A\x58\x00",
		[0x46193] = "\xC7\x00\x01\x00\x00\x00",
		[0x461E6] = "\xC7\x00\x01\x00\x00\x00",
	} do
		if mem.string(patchBase + rva, #code, true) == code then
			mem.autohook2(patchBase + rva, selectionWritten)
		end
	end
end

do
	local gameMeta = getmetatable(Game)
	local setGameField = gameMeta.__newindex
	gameMeta.__newindex = function(t, k, v)
		setGameField(t, k, v)
		if k == "CurrentPlayer" then
			selectionWritten()
		end
	end
end

local function watchSelection()
	if selectionLoading then
		return
	end
	if lastPlayer ~= Game.CurrentPlayer then
		debug.Message(string.format("Selection changed without a hook: %d -> %d (screen %d, turn-based %s)",
			lastPlayer, Game.CurrentPlayer, Game.CurrentScreen, tostring(Game.TurnBased)))
		lastPlayer = Game.CurrentPlayer
	end
end

function events.GameInitialized2()
	MawCore.Scheduler.every("hooks/selection-watch", 0, watchSelection)
	function events.AfterLoadMap()
		selectionLoading = false
		lastPlayer = Game.CurrentPlayer
		events.call("SelectedPlayerChanged", {Player = lastPlayer})
	end
end

function events.LeaveGame()
	selectionLoading = true
end

function events.BeforeLoadMap()
	selectionLoading = true
end

mem.autohook(0x4AFC5A, function(d)
	local spell = mem.u4[d.ecx] - 0x18F
	if spell >= 1 and spell <= Game.SpellsTxt.High then
		events.call("ShowSpellInfo", {SpellId = spell})
	end
end)

mem.autohook(0x411F3A, function(d)
	local index = Game.CurrentPlayer
	if index < 0 or index > Party.High then
		return
	end
	local spell = Party[index].SpellBookPage*11 + mem.i4[d.esp + 4] + 1
	if spell >= 1 and spell <= Game.SpellsTxt.High then
		events.call("ShowSpellInfo", {SpellId = spell})
	end
end)
