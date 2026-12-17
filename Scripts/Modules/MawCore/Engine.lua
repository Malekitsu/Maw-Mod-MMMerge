-- Engine.lua -- the Tier-4 boundary (GREENFIELD.md par.7).
--
-- THE ONLY FILE IN MawCore ALLOWED TO TOUCH mem.*, raw addresses or struct
-- offsets. If another module needs something from the engine, it gets a named
-- function here. Keeping this file small is what would make any future
-- platform move a port instead of a rewrite.
--
-- Binary facts (GREENFIELD.md par.6 -- hard-won, do not re-derive):
--   * mm8.exe is the binary the game runs. MM8-Rel.exe is NOT -- its
--     addresses do not match. MM8.ICD is encrypted.
--   * Validate any new binary analysis against a known-good landmark before
--     trusting it. The check that works: the legacy mod hooks 0x42A171
--     inside SharedLife (spell 54); a correct derivation must reproduce that.

local Engine = {}
MawCore.Engine = Engine

-- Named addresses in mm8.exe. Every raw address used anywhere in MawCore
-- must be listed here, with how it was validated.
Engine.Addr = {
	-- spell dispatch (validated by the Sunray patch, commit 342f34ed):
	-- slot = byte[SpellSlotIndex + spellId - 1]
	-- handler = dword[SpellSlotTable + slot*4]
	SpellSlotIndex     = 0x42D679,
	SpellSlotTable     = 0x42D525,
	SpellCastSucceeded = 0x42C200,	-- shared continuation; d:push() it from a hook

	-- world state
	IndoorOrOutdoor    = 0x6F39A0,	-- 1 = indoor, 2 = outdoor (= Game.Map.IndoorOrOutdoor)

	-- paper-doll item glow countdown, i4 (Modules/PaperDoll.lua ~507 names
	-- the same address EffectTime): decremented by Game.TimeDelta per doll
	-- draw, and at 0 that code clears the item's Condition 0xF0 nibble
	ItemEffectTime     = 0x51E100,

	-- party-hits-monster resolution: (attackerID, monIndex, speed, action).
	-- Statically confirmed as a real routine: 0x42DA44 in the player-attack
	-- path is a direct "call 0x436E26". The calling convention is still
	-- INFERRED from the Core/events.lua hookfunction registration; verify
	-- with the Cleave spike before relying on it.
	HitMonsterResolution = 0x436E26,

	-- MAW_Fixes.dll patch sites (see Fixes.lua):
	SkillHintRowFormat = 0x4F3BF8,	-- .data format string "%s\12%05u\t110%d\12..."

	-- Skillz.dll port sites (see Skills.lua). The buffed-skill function at
	-- GetSkillFunction is wrapped by MMExtension's GetSkill event
	-- (Core/events.lua ~1901, hookfunction), whose dispatcher manages the
	-- stack around the body -- which is why patches INSIDE the body may exit
	-- with a plain retn, exactly as Skillz.dll has always done.
	GetSkillFunction    = 0x48EF4F,	-- entry: push ebx / push esi / mov esi,[esp+0xC]
	GetSkillBodyHook    = 0x48EF55,	-- 8 bytes: xor ebx,ebx / cmp esi,0x19 / push edi / mov edi,ecx
	SkillBonusClampHook = 0x48F056,	-- 8 bytes: movzx eax, word [edi+esi*2+0x378]
	PlayerBase          = 0xB2187C,	-- roster player 0 (from Skillz.dll, production-proven)
	PlayerStride        = 0x1D28,	-- sizeof(Player)
	PlayerSkillsOffset  = 0x378,	-- word array of 39 base skills inside Player
	SkillNamePtrArray   = 0xBB3060,	-- char* [39], base skill names
	-- char* [39] per description part (1=base text, 2..5 = N/E/M/G lines)
	SkillDescPtrArrays  = {0x5E4CB0, 0x5E4C10, 0x5E4B70, 0x5E4AD0, 0x5E4A30},

	-- shop item filter (see SpecialItems.lua). Validated against the merge,
	-- which jumps out of exactly these four sites in RemoveItemsLimits.lua
	-- to refuse items with Value 0 or Material 3.
	-- "does this shop take the item" (ecx = item, edx = house); one routine
	-- for repair, identify and sell, told apart by its three callers
	ShopItemCheck       = 0x4BB612,
	ShopRepairCall      = 0x4BB7ED,	-- call ShopItemCheck, dialog 5 (repair price, broken bit)
	ShopIdentifyCall    = 0x4BB913,	-- call ShopItemCheck, dialog 4 (identify price, identified bit)
	ShopSellCall        = 0x4BBA13,	-- call ShopItemCheck, dialog 3
	ShopCheckSites      = {0x4BB632, 0x4BB642},	-- item-number range tests; esi = number
	ShopCheckPass       = 0x4BB65A,
	ShopCheckRefuse     = 0x4BB6B6,	-- xor eax, eax: refused
	-- merchant sentence (ebx = item, [ebp+0x14] = action 3 sell / 4 identify /
	-- 5 repair); returns the MerchantTxt row, 5 = "Unnecessary"
	MerchantRowSites    = {0x49003C, 0x49004C},
	MerchantRowPass     = 0x490068,
	MerchantRowReturn   = 0x490096,	-- pop eax / return: jump here after a push

	-- free item record search (see Fixes.lua): thiscall on a player, returns
	-- the 0-based index of the first record with Number 0 among the first
	-- 126 of Items[138], or -1. Callers: pick up, evt.Add Items, shops,
	-- chests (0x46638E, 0x490EF6, 0x49102A, 0x4911B7 and others).
	FindFreeItemRecord  = 0x490ED3,
	PlayerItemsOffset   = 0x4A8,	-- Items[138] inside Player
	ItemSize            = 0x24,
	ItemBodyLocation    = 0x18,	-- i1: 0 = backpack, 1..16 = equipped slot
	PlayerItemRecords   = 138,

	-- backpack placement on one player, both thiscall (disassembled 2026-11-17;
	-- the engine's AddItem 0x491138 is exactly these two scanning column by
	-- column, after InitSpecial 0x4545E8, which rewrites Bonus/Bonus2/
	-- BonusStrength of material-3 items -- so AddItem itself is not used).
	-- BackpackCellFits(cell, itemNumber): 1 when the icon-sized rectangle at
	-- cell is inside the 14x9 grid and empty. BackpackPutAt(cell, itemPtr):
	-- record via FindFreeItemRecord, grid cells, 0x24-byte copy; returns
	-- record+1, or 0 with nothing written.
	BackpackCellFits    = 0x490E11,
	BackpackPutAt       = 0x4911AE,

	-- arena monster draw, sub_4BA21D (see Engine.setArenaPoolFallback).
	-- Validated against the merge, which patches the loop end at 0x4BA561
	-- and hooks 0x4BA5A1 / 0x4BA624 of the same routine
	-- (Structs/After/RemoveMonstersAndPlacemonLimits.lua).
	ArenaPoolDone       = 0x4BA569,	-- 5 bytes after the candidate loop: mov eax,[ebp-0x10] / push 6
	ArenaPoolCount      = -0x10,	-- ebp offset, i4: candidates found
	ArenaPoolList       = -0x138,	-- ebp offset, u2[140]: their MonstersTxt ids
	ArenaPoolMaxLevel   = -0x8,	-- ebp offset, i4: top of the level range; esi = bottom

	-- monster info box, last block 0x41E928..0x41E982 (disassembled from
	-- mm8.exe): when dword [0xB2176C]:[0xB21768] = Party.SpellBuffs[DetectLife]
	-- .ExpireTime is set, draws "%s: %d" with GlobalTxt[650] and word
	-- [monster + 0x28] (the 16-bit proxy HP). The merge's final draw hook
	-- (Structs/extraEditableDescriptions.lua) relocates only the 6-byte cmp at
	-- 0x41E928 -- autohook refuses short jumps -- so the branch stays in place.
	DetectLifeBranch    = 0x41E92E,	-- 7C 53: jl 0x41E983, the buff-off skip
	MonsterInfoFont     = 0x5DB938,	-- font pointer of the line; byte +5 = line height
	DrawTextCentered    = 0x44AAE3,	-- fastcall(dlg, font, x, y, color, text, 3): the merge draws the box title with it
	DetectLifeLabel     = 650,	-- GlobalTxt index, pointer at 0x601E70

	MonsterStunApply    = 0x40337E,
	MonsterStunSkip     = 0x4033EA,

	ItemsTxtSize        = 0x30,
	EquipMainTwoHanded  = 0x467465,
	EquipMouseItemType  = 0x467479,
	EquipMouseSpearDone = 0x4674B8,
	EquipMainSpear      = 0x4674DB,
	EquipWearCheck      = 0x4674EC,
	EquipOffhandTest    = 0x46771E,
	EquipToOffhand      = 0x467753,
	EquipToMainHand     = 0x46781A,
	EquipTwoHandedSlot  = -0xC,
	EquipMouseType      = -0x8,
	EquipPlacedRecord   = -0x10,
	DollOffhandSkill    = 0x43B7CC,
	DollOffhandSkillDone = 0x43B7D3,
	PlayerOffhandItem   = 0x1C04,
	DollBackGrip        = 0x43A91F,
	DollBackNoGrip      = 0x43A961,
	DollFrontGrip       = 0x43BA35,
	DollFrontNoGrip     = 0x43BA76,
	ExplosionRadius     = 512,
	EventDamageAllCall  = 0x444CE7,	-- evt DamagePlayer "All": call Player:DoDamage in the party loop (single targets: 0x444D17), disassembled 2026-12-11
	HazardTimer         = 0xB2159C,	-- i4, low dword of Game.Time for the next drowning/lava hit, disassembled 2026-12-13
	GameTimeLow         = 0xB20EBC,
	DrowningTimerCheck  = 0x492670,
	DrowningTimerSkip   = 0x49274D,
	LavaTimerCheck      = 0x49276D,
	LavaTimerSkip       = 0x492806,
	OutdoorCameraX      = 0x519438,	-- outdoor camera: set each frame by 0x47978A, read by the sprite projection 0x47A948-0x47ABE3; view rect = clip bounds of 0x4239DC; disassembled 2026-12-14
	OutdoorCameraY      = 0x51943C,
	OutdoorCameraZ      = 0x519440,
	OutdoorCameraPitch  = 0x51944C,
	OutdoorViewMul      = 0x6F300C,
	OutdoorSinYaw       = 0x6F3014,
	OutdoorCosYaw       = 0x6F3018,
	OutdoorSinPitch     = 0x6F301C,
	OutdoorCosPitch     = 0x6F3020,
	ViewRect            = 0xFFDE9C,
	ViewCenterX         = 0xFFDEB4,
	ViewCenterY         = 0xFFDEB8,
	DepthScale          = 0x4E8898,
	D3DDevice           = 0x38,
	DirectDraw4         = 0x20,	-- engine texture creation 0x49BA2F: CreateSurface on [renderer+0x20], then QueryInterface with the IID at 0x4EB9C0 (bytes = IID_IDirect3DTexture2), disassembled 2026-12-14
	D3DTexture2IID      = 0x4EB9C0,
	StunSpellHitFlag    = 0x4370FB,	-- HitMonsterResolution, Stun branch: mov [ebp-0x20], ebx / jmp 0x437253; [ebp-0x20] ~= 0 skips the to-hit roll at 0x43726B, disassembled 2026-12-17
	StunSpellContinue   = 0x437253,
}

-- Ledger of every binary patch MawCore applies. Nothing in the core may
-- modify the exe without going through Engine.patch, so this list IS the
-- answer to "what have we changed in the binary".
Engine.Patches = {}

function Engine.patch(name, why, apply)
	table.insert(Engine.Patches, {name = name, why = why})
	apply()
end

-- Ledgered wrapper over mem.asmpatch: replaces `size` bytes at addr with a
-- jump to `code` (FASM), auto-returning to addr+size unless every path rets.
function Engine.asmpatch(name, why, addr, code, size)
	table.insert(Engine.Patches, {name = name, why = why})
	return mem.asmpatch(addr, code, size)
end

-- Standalone FASM routine in allocated memory; returns its address.
function Engine.asmproc(code)
	return mem.asmproc(code)
end

-- One melee hit from a player on a monster, through the engine's own
-- party-hits-monster routine (HitMonsterResolution): to-hit roll, damage,
-- kill and experience as a normal swing. No knockback (zero velocity).
-- Used by the melee school's Whirlwind; the calling convention is the one
-- Core/events.lua hooks this routine with (fastcall + 1 stack argument).
local hitVelocity
function Engine.hitMonsterFromPlayer(pl, monIndex)
	hitVelocity = hitVelocity or Engine.alloc(12)
	mem.call(Engine.Addr.HitMonsterResolution, 2, pl:GetIndex()*8 + 4, monIndex, hitVelocity)
end

-- CastSpellDirect writes its target into the spell queue's player-target field
-- (slot 0, +4) even for a monster, and nothing resets it afterwards; a later
-- spell without a target (Shared Life) would then read a monster index as a
-- party slot. Put it back to party slot 0 if it still holds that stale value.
function Engine.clearDirectCastTarget(staleValue)
	if mem.u2[0x51d824] == staleValue then
		mem.u2[0x51d824] = 0
	end
end

-- Permanently allocated zeroed-by-us buffer (mem.StaticAlloc).
function Engine.alloc(size)
	local p = mem.StaticAlloc(size)
	for i = 0, size - 4, 4 do
		mem.u4[p + i] = 0
	end
	return p
end

-- Single protected dword write (for pointer slots in engine data tables).
function Engine.writePtr(addr, value)
	mem.IgnoreProtection(true)
	mem.u4[addr] = value
	mem.IgnoreProtection(false)
end

-- Starts the paper-doll glow on an item. `sprite` is Condition's 0xF0 nibble
-- (0x10 sptext01, 0x20 sp28a, 0x40 sp30a, 0x80 sp91a); PaperDoll.lua clears
-- it when the timer runs out, so callers never have to undo this.
function Engine.showItemEffect(it, sprite, time)
	mem.u4[Engine.Addr.ItemEffectTime] = time or 0x100
	it.Condition = it.Condition:Or(sprite or 0x10)
end

-- Replaces the merge's shop item test (refuse Value 0 or Material 3, i.e.
-- every "special" item for every service) with refuses(item, action, forText):
-- action 3 = sell, 4 = identify, 5 = repair; true refuses. forText is set when
-- the merchant's sentence is being chosen, which happens separately from the
-- click and must agree with it. The rest of the engine's test (stolen items,
-- shop type) still runs after a pass. onSold(item), if given, runs when the
-- whole test passed for a sale -- the engine then sells unconditionally
-- (ShopSellCall is followed by the sale itself), with the item still in place.
function Engine.setShopItemFilter(refuses, onSold)
	local A = Engine.Addr
	local action = Engine.alloc(4)	-- set by each caller of ShopItemCheck
	local function luaProc(f)
		local p = Engine.asmproc([[
			nop
			nop
			nop
			nop
			nop
			retn]])
		mem.hook(p, function(d)
			local ok, err = pcall(f, d)
			if not ok then
				print("shop item filter: " .. tostring(err))
				d.eax = 1
			end
		end)
		return p
	end
	local check = luaProc(function(d)
		d.eax = refuses(structs.Item:new(d.eax), d.edx, d.ecx ~= 0) and 1 or 0
	end)
	local sold = luaProc(function(d)
		if onSold then
			onSold(structs.Item:new(d.eax))
		end
	end)

	local callers = {[4] = A.ShopIdentifyCall, [5] = A.ShopRepairCall}
	for act, addr in pairs(callers) do
		local wrap = Engine.asmproc(string.format([[
			mov dword [0x%X], %d
			jmp absolute 0x%X]], action, act, A.ShopItemCheck))
		Engine.asmpatch("ShopItemCheckCaller" .. act, "shop filter: tell the check which service asks",
			addr, string.format("call absolute 0x%X", wrap), 5)
	end
	-- the sell caller also reports a passed test (eax kept for the caller)
	local wrap = Engine.asmproc(string.format([[
		mov dword [0x%X], 3
		push ecx
		call absolute 0x%X
		pop ecx
		test eax, eax
		jz sw_done
		push eax
		mov eax, ecx
		call absolute 0x%X
		pop eax
	sw_done:
		retn]], action, A.ShopItemCheck, sold))
	Engine.asmpatch("ShopItemCheckCaller3", "shop filter: sell test, and report the sale",
		A.ShopSellCall, string.format("call absolute 0x%X", wrap), 5)

	for i, addr in ipairs(A.ShopCheckSites) do
		Engine.asmpatch("ShopItemCheck" .. i, "shop filter: repair/identify/sell test",
			addr, string.format([[
			push eax
			push ecx
			push edx
			mov eax, ecx
			mov edx, [0x%X]
			xor ecx, ecx
			call absolute 0x%X
			test eax, eax
			pop edx
			pop ecx
			pop eax
			jnz absolute 0x%X
			jmp absolute 0x%X]], action, check, A.ShopCheckRefuse, A.ShopCheckPass), 5)
	end

	for i, addr in ipairs(A.MerchantRowSites) do
		Engine.asmpatch("MerchantRow" .. i, "shop filter: merchant sentence agrees with the click",
			addr, string.format([[
			push eax
			push ecx
			push edx
			mov eax, ebx
			mov edx, [ebp + 0x14]
			mov ecx, 1
			call absolute 0x%X
			test eax, eax
			pop edx
			pop ecx
			pop eax
			jz mr_pass
			push 5
			jmp absolute 0x%X
		mr_pass:
			jmp absolute 0x%X]], check, A.MerchantRowReturn, A.MerchantRowPass), 5)
	end
end

-- Lets the free item record search use all of a player's records, while
-- fewer than backpackCap(player) records hold backpack items (BodyLocation 0).
-- backpackCap gets the roster player; a pointer outside the roster gets
-- `fallback`.
function Engine.setBackpackItemCap(backpackCap, fallback)
	local A = Engine.Addr
	Engine.backpackItemCap = backpackCap
	table.insert(Engine.Patches, {name = "FreeItemRecord",
		why = ("free item record search: all %d records, backpack items capped per player"):format(
			A.PlayerItemRecords)})
	mem.hookfunction(A.FindFreeItemRecord, 1, 0, function(d, def, pl)
		local index, cap = (pl - A.PlayerBase) / A.PlayerStride, fallback
		if index % 1 == 0 and index >= 0 and index < Party.PlayersArray.count then
			cap = backpackCap(Party.PlayersArray[index])
		end
		local free, inBackpack = -1, 0
		for i = 0, A.PlayerItemRecords - 1 do
			local p = pl + A.PlayerItemsOffset + i*A.ItemSize
			if mem.i4[p] == 0 then
				if free < 0 then
					free = i
				end
			elseif mem.u1[p + A.ItemBodyLocation] == 0 then
				inBackpack = inBackpack + 1
			end
		end
		if inBackpack >= cap then
			return -1
		end
		return free
	end)
end

local backpackItemFields = {"Number", "Bonus", "Bonus2", "BonusStrength", "Charges",
	"Condition", "MaxCharges", "Owner", "BonusExpireTime", "Identified", "Broken",
	"TemporaryBonus", "Stolen", "Hardened", "Refundable"}
local backpackItem

function Engine.putInBackpack(pl, fields)
	local A = Engine.Addr
	backpackItem = backpackItem or structs.Item:new(Engine.alloc(A.ItemSize))
	local it = backpackItem
	it:Clear()
	for _, k in ipairs(backpackItemFields) do
		if fields[k] ~= nil then
			it[k] = fields[k]
		end
	end
	local ptr, inv = pl["?ptr"], pl.Inventory
	for x = 0, 13 do
		for y = 0, 8 do
			local cell = x + 14*y
			if inv[cell] == 0 and mem.call(A.BackpackCellFits, 1, ptr, cell, it.Number) ~= 0 then
				return mem.call(A.BackpackPutAt, 1, ptr, cell, it["?ptr"]) ~= 0
			end
		end
	end
	return false
end

-- Arena (Page..Lord) monster draw. The engine collects the monster types
-- whose Level byte lies in a range from the arena tier and the party's highest
-- level (Lord: L..2L, both clamped to 2..100), draws up to 6 of them and then
-- divides Rand() by how many it drew (0x4BA615) -- with no candidate at all,
-- a division by zero. When the engine found none, pick(min, max, list) is
-- called with every type that passes the engine's other tests (record byte
-- 0x10 ~= 1, not of kind NoArena) as {id = MonstersTxt index, level = Level},
-- and the ids it returns become the candidates. A non-empty draw is untouched.
function Engine.setArenaPoolFallback(pick)
	local A = Engine.Addr
	local u1, u2, i4 = mem.u1, mem.u2, mem.i4
	local MAX = 140	-- the engine's buffer ends at [ebp-0x1E]
	Engine.patch("ArenaPoolFallback", "arena: no monster in the level range divided by zero", function()
		mem.autohook(A.ArenaPoolDone, function(d)
			if i4[d.ebp + A.ArenaPoolCount] ~= 0 then
				return
			end
			local list = {}
			for i = 1, Game.MonstersTxt.count - 1 do
				local p = Game.MonstersTxt[i]["?ptr"]
				if u1[p + 0x10] ~= 1 and Game.IsMonsterOfKind(i, const.MonsterKind.NoArena) == 0 then
					list[#list + 1] = {id = i, level = u1[p + 8]}
				end
			end
			local ids = pick(d.esi, i4[d.ebp + A.ArenaPoolMaxLevel], list)
			local n = math.min(#ids, MAX)
			for k = 1, n do
				u2[d.ebp + A.ArenaPoolList + 2*(k - 1)] = ids[k]
			end
			i4[d.ebp + A.ArenaPoolCount] = n
		end, 5)
	end)
end

-- The Detect Life line at the bottom of the monster info box, taken over from
-- the engine: skipEngineDetectLife() stops the engine's own line for good,
-- drawDetectLifeLine(dlg, value) draws "<label>: value" where the engine did.
function Engine.skipEngineDetectLife()
	local A = Engine.Addr
	Engine.patch("DetectLifeLine", "monster info: the Detect Life line is drawn by Maw (real HP)", function()
		if mem.u1[A.DetectLifeBranch] ~= 0x7C then
			print("DetectLifeLine: unexpected code at the Detect Life branch, engine line kept")
			return
		end
		mem.IgnoreProtection(true)
		mem.u1[A.DetectLifeBranch] = 0xEB
		mem.IgnoreProtection(false)
	end)
end

function Engine.drawDetectLifeLine(dlg, value)
	local A = Engine.Addr
	local font = mem.u4[A.MonsterInfoFont]
	local text = Game.GlobalTxt[A.DetectLifeLabel] .. ": " .. value
	mem.call(A.DrawTextCentered, 2, dlg["?ptr"], font, 0, dlg.Height - mem.u1[font + 5] - 12, 0, text, 3)
end

function Engine.setMonsterStunFilter(allow)
	local A = Engine.Addr
	Engine.patch("MonsterStunFilter", "monster hitstun: Maw decides whether a hit stuns", function()
		if mem.string(A.MonsterStunApply, 5, true) ~= "\139\85\252\139\207" then
			print("MonsterStunFilter: unexpected code at the stun site, engine hitstun kept")
			return
		end
		mem.autohook(A.MonsterStunApply, function(d)
			local ok, allowed = pcall(allow, d.edi)
			if not ok then
				print("monster stun filter: " .. tostring(allowed))
			elseif not allowed then
				d:push(A.MonsterStunSkip)
				return true
			end
		end, 5)
	end)
end

local eventDamageAll = false

function Engine.trackEventDamageAll()
	local A = Engine.Addr
	Engine.patch("EventDamageAll", "damage: recognise evt DamagePlayer hits on the whole party", function()
		if mem.string(A.EventDamageAllCall, 5, true) ~= "\232\140\131\4\0" then
			print("EventDamageAll: unexpected code at the evt DamagePlayer loop, not tracked")
			return
		end
		mem.hookcall(A.EventDamageAllCall, 1, 2, function(d, def, pl, damage, kind)
			eventDamageAll = true
			damage = def(pl, damage, kind)
			eventDamageAll = false
			return damage
		end)
	end)
end

function Engine.isEventDamageAll()
	return eventDamageAll
end

local function rosterPlayer(ptr)
	local A = Engine.Addr
	local index = (ptr - A.PlayerBase)/A.PlayerStride
	if index % 1 == 0 and index >= 0 and index < Party.PlayersArray.count then
		return Party.PlayersArray[index]
	end
end

local function ask(rule, ptr, itemNumber)
	local pl = rosterPlayer(ptr)
	if not pl then
		return
	end
	local ok, result = pcall(rule, pl, itemNumber)
	if not ok then
		print("equip rule: " .. tostring(result))
		return
	end
	return result
end

local ANY = -1

local function codeIs(addr, bytes)
	for i, b in ipairs(bytes) do
		if b ~= ANY and mem.u1[addr + i - 1] ~= b then
			return false
		end
	end
	return true
end

function Engine.setEquipRules(oneHanded, canOffhand)
	local A = Engine.Addr
	local sites = {
		[A.EquipMainTwoHanded] = {0x8B, 0x0D, 0x64, 0xCA, 0xB7, 0x00},
		[A.EquipMouseItemType] = {0x0F, 0xB6, 0xB0, ANY, ANY, ANY, ANY, 0x89, 0x75, 0xF8, 0x0F, 0xB6, 0xB0},
		[A.EquipMainSpear] = {0x80, 0xB8, ANY, ANY, ANY, ANY, 0x04},
		[A.EquipOffhandTest] = {0x83, 0x65, 0xF0, 0x00, 0x83, 0xFE, 0x02},
	}
	Engine.patch("EquipRules", "equip: Maw decides which weapons are one-handed and which go in the off-hand", function()
		for addr, bytes in pairs(sites) do
			if not codeIs(addr, bytes) then
				print(("EquipRules: unexpected code at 0x%X, engine equip rules kept"):format(addr))
				return
			end
		end
		mem.autohook(A.EquipMainTwoHanded, function(d)
			local slot = mem.i4[d.ebp + A.EquipTwoHandedSlot]
			if slot ~= 0 and ask(oneHanded, d.ebx, mem.i4[d.ebx + A.PlayerItemsOffset + (slot - 1)*A.ItemSize]) then
				mem.i4[d.ebp + A.EquipTwoHandedSlot] = 0
			end
		end, 6)
		mem.autohook2(A.EquipMouseItemType, function(d)
			if not ask(oneHanded, d.ebx, Mouse.Item.Number) then
				return
			end
			if mem.i4[d.ebp + A.EquipMouseType] == 1 then
				mem.i4[d.ebp + A.EquipMouseType] = 0
			end
			if d.esi == const.Skills.Spear then
				d:push(A.EquipMouseSpearDone)
				return true
			end
		end, 17)
		mem.autohook(A.EquipMainSpear, function(d)
			if ask(oneHanded, d.ebx, d.eax/A.ItemsTxtSize) then
				d:push(A.EquipWearCheck)
				return true
			end
		end, 7)
		mem.autohook(A.EquipOffhandTest, function(d)
			local allowed = ask(canOffhand, d.ebx, Mouse.Item.Number)
			if allowed == nil then
				return
			end
			mem.i4[d.ebp + A.EquipPlacedRecord] = 0
			d:push(allowed and A.EquipToOffhand or A.EquipToMainHand)
			return true
		end, 7)
	end)
end

function Engine.setDollOffhandWeapon(isWeapon)
	local A = Engine.Addr
	Engine.patch("DollOffhandWeapon", "paper doll: Maw decides which off-hand items are drawn held like a dagger", function()
		if not codeIs(A.DollOffhandSkill, {0x0F, 0xB6, 0x80, ANY, ANY, ANY, ANY, 0x83, 0xF8, 0x02}) then
			print("DollOffhandWeapon: unexpected code at the off-hand picture, engine rule kept")
			return
		end
		mem.autohook(A.DollOffhandSkill, function(d)
			local itemNumber = d.eax/A.ItemsTxtSize
			local skill = Game.ItemsTxt[itemNumber].Skill
			if skill ~= const.Skills.Sword and skill ~= const.Skills.Dagger then
				local ok, weapon = pcall(isWeapon, itemNumber)
				if not ok then
					print("doll off-hand rule: " .. tostring(weapon))
				elseif weapon then
					skill = const.Skills.Dagger
				end
			end
			d.eax = skill
			d:push(A.DollOffhandSkillDone)
			return true
		end, 7)
	end)
end

function Engine.setDollTwoHandedGrip(oneHanded)
	local A = Engine.Addr
	local sites = {
		{at = A.DollBackGrip, skip = A.DollBackNoGrip, player = "edi", item = "edx", bytes = {0x80, 0xBA, ANY, ANY, ANY, ANY, 0x01}},
		{at = A.DollFrontGrip, skip = A.DollFrontNoGrip, player = "ebp", item = "edi", bytes = {0x80, 0xBF, ANY, ANY, ANY, ANY, 0x01}},
	}
	Engine.patch("DollTwoHandedGrip", "paper doll: no two-handed grip on a weapon wielded one-handed next to an off-hand item", function()
		for _, site in ipairs(sites) do
			if not codeIs(site.at, site.bytes) then
				print(("DollTwoHandedGrip: unexpected code at 0x%X, engine grip kept"):format(site.at))
				return
			end
		end
		for _, site in ipairs(sites) do
			mem.autohook(site.at, function(d)
				local ptr = d[site.player]
				if mem.i4[ptr + A.PlayerOffhandItem] ~= 0 and ask(oneHanded, ptr, d[site.item]/A.ItemsTxtSize) then
					d:push(site.skip)
					return true
				end
			end, 7)
		end
	end)
end

function Engine.fixHazardTimer()
	local A = Engine.Addr
	local sites = {
		{name = "DrowningTimer", at = A.DrowningTimerCheck, skip = A.DrowningTimerSkip, interval = 0x40,
			bytes = {0xA1, 0x9C, 0x15, 0xB2, 0x00, 0x99, 0x3B, 0x15, 0xC0, 0x0E, 0xB2, 0x00, 0x0F, 0x8F, 0xCB, 0x00, 0x00, 0x00,
				0x8B, 0x0D, 0xBC, 0x0E, 0xB2, 0x00, 0x7C, 0x08, 0x3B, 0xC1, 0x0F, 0x83, 0xBB, 0x00, 0x00, 0x00}},
		{name = "LavaTimer", at = A.LavaTimerCheck, skip = A.LavaTimerSkip, interval = 0x80,
			bytes = {0xA1, 0x9C, 0x15, 0xB2, 0x00, 0x99, 0x3B, 0x15, 0xC0, 0x0E, 0xB2, 0x00, 0x0F, 0x8F, 0x87, 0x00, 0x00, 0x00,
				0x8B, 0x0D, 0xBC, 0x0E, 0xB2, 0x00, 0x7C, 0x04, 0x3B, 0xC1, 0x73, 0x7B}},
	}
	for _, site in ipairs(sites) do
		if codeIs(site.at, site.bytes) then
			Engine.asmpatch(site.name, "drowning/lava: one hit per interval also after Game.Time 2^31", site.at, ([[
				mov ecx, dword ptr [0x%X]
				mov eax, dword ptr [0x%X]
				sub eax, ecx
				dec eax
				cmp eax, 0x%X
				ja @f
				jmp absolute 0x%X
			@@:
			]]):format(A.GameTimeLow, A.HazardTimer, site.interval - 1, site.skip), #site.bytes)
		else
			print(("%s: unexpected code at 0x%X, engine timer kept"):format(site.name, site.at))
		end
	end
end

function Engine.stunSpellAlwaysHits()
	local A = Engine.Addr
	if not codeIs(A.StunSpellHitFlag, {0x89, 0x5D, 0xE0, 0xE9, 0x50, 0x01, 0x00, 0x00}) then
		print("StunSpellAlwaysHits: unexpected code at the Stun branch, engine to-hit roll kept")
		return
	end
	Engine.asmpatch("StunSpellAlwaysHits", "Stun spell: no to-hit roll, like every other spell", A.StunSpellHitFlag, ([[
		mov dword ptr [ebp-0x20], 1
		jmp absolute 0x%X
	]]):format(A.StunSpellContinue), 8)
end

local clientRect, cursorPoint

function Engine.windowClientSize()
	clientRect = clientRect or Engine.alloc(16)
	mem.dll.user32.GetClientRect(Game.WindowHandle, clientRect)
	return mem.i4[clientRect + 8], mem.i4[clientRect + 12]
end

function Engine.moveCursorBy(dx, dy)
	cursorPoint = cursorPoint or Engine.alloc(8)
	mem.dll.user32.GetCursorPos(cursorPoint)
	mem.dll.user32.SetCursorPos(mem.i4[cursorPoint] + dx, mem.i4[cursorPoint + 4] + dy)
end

function Engine.snapshotPlayerBuffs()
	local snapshot = {}
	for _, pl in Party do
		local buffs = pl.SpellBuffs
		snapshot[pl:GetIndex()] = mem.string(buffs["?ptr"], buffs["?size"], true)
	end
	return snapshot
end

function Engine.restorePlayerBuffs(snapshot)
	for _, pl in Party do
		local saved = snapshot[pl:GetIndex()]
		if saved then
			mem.copy(pl.SpellBuffs["?ptr"], saved)
		end
	end
end

function Engine.readOutdoorView(view)
	local A, i4 = Engine.Addr, mem.i4
	view.camX, view.camY, view.camZ = i4[A.OutdoorCameraX], i4[A.OutdoorCameraY], i4[A.OutdoorCameraZ]
	view.sinYaw, view.cosYaw = i4[A.OutdoorSinYaw]/0x10000, i4[A.OutdoorCosYaw]/0x10000
	if i4[A.OutdoorCameraPitch] == 0 then
		view.sinPitch, view.cosPitch = 0, 1
	else
		view.sinPitch, view.cosPitch = i4[A.OutdoorSinPitch]/0x10000, i4[A.OutdoorCosPitch]/0x10000
	end
	view.viewMul = i4[A.OutdoorViewMul]
	view.centerX, view.centerY = i4[A.ViewCenterX], i4[A.ViewCenterY]
	view.depthScale = mem.r4[A.DepthScale]
	local po = Game.PatchOptions
	if po.Present"RenderRectLeft" then
		view.left, view.top, view.right, view.bottom = po.RenderRectLeft, po.RenderRectTop, po.RenderRectRight, po.RenderRectBottom
	else
		local r = A.ViewRect
		view.left, view.top, view.right, view.bottom = i4[r], i4[r + 4], i4[r + 8], i4[r + 12]
	end
	return view
end

local ffi = require("ffi")
pcall(ffi.cdef, "typedef struct { float x, y, z, rhw; uint32_t color, specular; float u, v; } MawTLVertex;")
pcall(ffi.cdef, [[typedef struct {
	uint32_t size, flags, height, width;
	int32_t pitch;
	uint32_t backBufferCount, mipMapCount, alphaBitDepth, reserved, surface;
	uint32_t colorKeys[8];
	uint32_t pfSize, pfFlags, pfFourCC, pfBitCount, pfRMask, pfGMask, pfBMask, pfAMask;
	uint32_t caps, caps2, caps3, caps4, textureStage;
} MawDDSurfaceDesc2;]])

function Engine.newTLVertices(count)
	return ffi.new("MawTLVertex[?]", count)
end

local COM = {QueryInterface = 0x00, Release = 0x08}
local D3DMethod = {GetRenderState = 0x54, SetRenderState = 0x58, DrawPrimitive = 0x70,
	GetTexture = 0x94, SetTexture = 0x98, GetTextureStageState = 0x9C, SetTextureStageState = 0xA0}
local DDMethod = {CreateSurface = 0x18}
local SurfaceMethod = {Lock = 0x64, Unlock = 0x80}
local RS = {ZEnable = 7, ShadeMode = 9, ZWriteEnable = 14, AlphaTestEnable = 15, SrcBlend = 19, DestBlend = 20,
	CullMode = 22, ZFunc = 23, AlphaBlendEnable = 27, FogEnable = 28, ColorKeyEnable = 41}
local TSS = {ColorOp = 1, ColorArg1 = 2, ColorArg2 = 3, AlphaOp = 4, AlphaArg1 = 5,
	AddressU = 13, AddressV = 14, MagFilter = 16, MinFilter = 17}
local GOURAUD, CULL_NONE, CMP_LESSEQUAL = 2, 1, 4
local BLEND_ONE, BLEND_SRCALPHA, BLEND_INVSRCALPHA = 2, 5, 6
local OP_SELECTARG1, OP_MODULATE, ARG_DIFFUSE, ARG_TEXTURE = 2, 4, 0, 2
local ADDRESS_CLAMP, FILTER_LINEAR = 3, 2
local TRIANGLE_LIST, TL_VERTEX_FVF, DRAW_CLIPPED_UNLIT = 4, 0x1C4, 0x18
local MAX_PRIMITIVE_VERTICES = 0xFFFF
local DDSD_TEXTURE, DDPF_RGB, DDSCAPS_TEXTURE, DDSCAPS2_TEXTUREMANAGE, DDLOCK_WAIT = 0x1007, 0x40, 0x1000, 0x10, 0x1

local function renderStates(srcBlend, destBlend)
	return {
		{RS.ZEnable, 1}, {RS.ZWriteEnable, 0}, {RS.ZFunc, CMP_LESSEQUAL}, {RS.AlphaTestEnable, 0},
		{RS.AlphaBlendEnable, 1}, {RS.SrcBlend, srcBlend}, {RS.DestBlend, destBlend},
		{RS.ShadeMode, GOURAUD}, {RS.CullMode, CULL_NONE}, {RS.FogEnable, 0}, {RS.ColorKeyEnable, 0},
	}
end
local blendedRenderStates = renderStates(BLEND_SRCALPHA, BLEND_INVSRCALPHA)
local additiveRenderStates = renderStates(BLEND_ONE, BLEND_ONE)
local untexturedStageStates = {
	{TSS.ColorOp, OP_SELECTARG1}, {TSS.ColorArg1, ARG_DIFFUSE}, {TSS.AlphaOp, OP_SELECTARG1}, {TSS.AlphaArg1, ARG_DIFFUSE},
}
local texturedStageStates = {
	{TSS.ColorOp, OP_MODULATE}, {TSS.ColorArg1, ARG_TEXTURE}, {TSS.ColorArg2, ARG_DIFFUSE},
	{TSS.AlphaOp, OP_SELECTARG1}, {TSS.AlphaArg1, ARG_DIFFUSE},
	{TSS.AddressU, ADDRESS_CLAMP}, {TSS.AddressV, ADDRESS_CLAMP}, {TSS.MagFilter, FILTER_LINEAR}, {TSS.MinFilter, FILTER_LINEAR},
}
local outValue = ffi.new("uint32_t[1]")
local outPtr = tonumber(ffi.cast("uintptr_t", outValue))
local savedRenderStates, savedStageStates = {}, {}

local function comCall(object, method, ...)
	return mem.call(mem.u4[mem.u4[object] + method], 0, object, ...)
end

local function d3dObjects()
	local renderer = Game.RendererD3D
	if not renderer or renderer == 0 then
		return
	end
	return renderer, mem.u4[renderer + Engine.Addr.D3DDevice], mem.u4[renderer + Engine.Addr.DirectDraw4]
end

function Engine.createGrayTexture(width, height, fill)
	local renderer, device, ddraw = d3dObjects()
	if not renderer or device == 0 or ddraw == 0 then
		return
	end
	local descSize = ffi.sizeof("MawDDSurfaceDesc2")
	local descs = ffi.new("MawDDSurfaceDesc2[2]")
	local desc, lock = descs[0], descs[1]
	desc.size, desc.flags, desc.width, desc.height = descSize, DDSD_TEXTURE, width, height
	desc.pfSize, desc.pfFlags, desc.pfBitCount = 32, DDPF_RGB, 16
	desc.pfRMask, desc.pfGMask, desc.pfBMask = 0xF800, 0x7E0, 0x1F
	desc.caps, desc.caps2 = DDSCAPS_TEXTURE, DDSCAPS2_TEXTUREMANAGE
	local descPtr = tonumber(ffi.cast("uintptr_t", descs))
	if comCall(ddraw, DDMethod.CreateSurface, descPtr, outPtr, 0) ~= 0 then
		return
	end
	local surface = outValue[0]
	lock.size = descSize
	if comCall(surface, SurfaceMethod.Lock, 0, descPtr + descSize, DDLOCK_WAIT, 0) ~= 0 then
		comCall(surface, COM.Release)
		return
	end
	for y = 0, height - 1 do
		local row = ffi.cast("uint16_t*", lock.surface + y*lock.pitch)
		for x = 0, width - 1 do
			local level = math.floor(math.min(math.max(fill(x, y), 0), 1)*31 + 0.5)
			row[x] = level*0x800 + (level*2 + math.floor(level/31))*0x20 + level
		end
	end
	comCall(surface, SurfaceMethod.Unlock, 0)
	if comCall(surface, COM.QueryInterface, Engine.Addr.D3DTexture2IID, outPtr) ~= 0 then
		comCall(surface, COM.Release)
		return
	end
	return {texture = outValue[0], surface = surface, renderer = renderer, device = device}
end

function Engine.textureAlive(handle)
	if not handle then
		return false
	end
	local renderer, device = d3dObjects()
	return renderer == handle.renderer and device == handle.device
end

local function drawTriangles(vertices, vertexCount, renderList, stageList, texture)
	local renderer, device = d3dObjects()
	if vertexCount < 3 or not renderer or device == 0 then
		return 0
	end
	for i, s in ipairs(renderList) do
		comCall(device, D3DMethod.GetRenderState, s[1], outPtr)
		savedRenderStates[i] = outValue[0]
		comCall(device, D3DMethod.SetRenderState, s[1], s[2])
	end
	for i, s in ipairs(stageList) do
		comCall(device, D3DMethod.GetTextureStageState, 0, s[1], outPtr)
		savedStageStates[i] = outValue[0]
		comCall(device, D3DMethod.SetTextureStageState, 0, s[1], s[2])
	end
	local savedTexture
	if texture then
		comCall(device, D3DMethod.GetTexture, 0, outPtr)
		savedTexture = outValue[0]
		comCall(device, D3DMethod.SetTexture, 0, texture.texture)
	end
	local result = 0
	local base, stride = tonumber(ffi.cast("uintptr_t", vertices)), ffi.sizeof("MawTLVertex")
	for first = 0, vertexCount - 1, MAX_PRIMITIVE_VERTICES do
		local hr = comCall(device, D3DMethod.DrawPrimitive, TRIANGLE_LIST, TL_VERTEX_FVF,
			base + first*stride, math.min(vertexCount - first, MAX_PRIMITIVE_VERTICES), DRAW_CLIPPED_UNLIT)
		if hr ~= 0 then
			result = hr
		end
	end
	if texture then
		comCall(device, D3DMethod.SetTexture, 0, savedTexture)
		if savedTexture ~= 0 then
			comCall(savedTexture, COM.Release)
		end
	end
	for i, s in ipairs(stageList) do
		comCall(device, D3DMethod.SetTextureStageState, 0, s[1], savedStageStates[i])
	end
	for i, s in ipairs(renderList) do
		comCall(device, D3DMethod.SetRenderState, s[1], savedRenderStates[i])
	end
	return result
end

function Engine.drawBlendedTLTriangles(vertices, vertexCount)
	return drawTriangles(vertices, vertexCount, blendedRenderStates, untexturedStageStates)
end

function Engine.drawAdditiveTLTriangles(vertices, vertexCount, texture)
	return drawTriangles(vertices, vertexCount, additiveRenderStates, texturedStageStates, texture)
end

function Engine.describe()
	local out = {"engine patches applied:"}
	for i, p in ipairs(Engine.Patches) do
		out[#out+1] = ("  %d. %s -- %s"):format(i, p.name, p.why)
	end
	if #Engine.Patches == 0 then
		out[#out+1] = "  (none)"
	end
	return table.concat(out, "\n")
end
