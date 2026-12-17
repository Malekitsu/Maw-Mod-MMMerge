-- Fixes.lua -- port of MAW_Fixes.dll to Lua, so the DLL can be deleted.
--
-- Source: mm8_plugins repo, MAW_Fixes/dllmain.cpp. The DLL applied these at
-- process attach; both patched values are only read during gameplay, so
-- applying them at General/ load time is equivalent. Running with the DLL
-- still present is harmless -- both write the same bytes.
-- Fix 3 (backpack item limit) is not from the DLL.

local Fixes = {}
MawCore.Fixes = Fixes

function Fixes.start()
	local Engine = MawCore.Engine
	local A = Engine.Addr

	-- 1. Skill-hint row format string. Original data at 0x4F3BF8 is
	--    "%s\12%05u\t110%d\12..." (name, color code, number column); the fix
	--    truncates it to "%s\n" so the row shows the name only.
	Engine.patch("SkillHintRowFormat",
		"MAW_Fixes port: skill hint row shows name only", function()
		mem.IgnoreProtection(true)
		mem.u1[A.SkillHintRowFormat]     = 0x25	-- %
		mem.u1[A.SkillHintRowFormat + 1] = 0x73	-- s
		mem.u1[A.SkillHintRowFormat + 2] = 0x0A	-- \n
		mem.u1[A.SkillHintRowFormat + 3] = 0x00
		mem.IgnoreProtection(false)
	end)

	-- 2. Recovery-time floor. 0x42DA51 is "push 30" (6A 1E) -- the clamp the
	--    engine applies right after computing attack recovery; the turn-based
	--    charge has its own at 0x406BB9. Game.MinMeleeRecoveryTime rewrites
	--    both, set to 1 so recovery can go below 30.
	Engine.patch("RecoveryFloor",
		"MAW_Fixes port: minimum attack recovery 30 -> 1, also turn-based", function()
		Game.MinMeleeRecoveryTime = 1
	end)

	-- 3. Backpack item limit. Equipped items take item records too, and the
	--    engine looks for a free record only among the first 126 of 138, so
	--    e.g. 118 backpack items + 8 equipped leave free cells that refuse
	--    every item -- easy to reach once the sorter packs small items tight.
	--    All 138 may be used now, minus one per equipment slot the
	--    character's doll has: MultiBag lays a stored bag out over
	--    consecutive free records, and the bag must still fit after every
	--    free slot has been filled from another bag. Amulet, gauntlets and
	--    six rings are on every doll; the doll type adds the rest. A dragon
	--    (doll without any of them) keeps 130, so its whole grid; most dolls
	--    122. Every other engine loop over records goes through grid cells
	--    or over all 138.
	local records = A.PlayerItemRecords
	Engine.setBackpackItemCap(function(pl)
		local portrait = Game.CharacterPortraits[pl.Face]
		local doll = portrait and Game.CharacterDollTypes[portrait.DollType]
		if not doll then
			return records - 16
		end
		local slots = 8 + (doll.Weapon and 2 or 0)
		for _, k in ipairs{"Bow", "Armor", "Helm", "Belt", "Boots", "Cloak"} do
			if doll[k] then
				slots = slots + 1
			end
		end
		return records - slots
	end, records - 16)

	MawCore.Scheduler.every("fixes/mouse-item-body-location", 0, function()
		local it = Mouse.Item
		if it.Number ~= 0 and it.BodyLocation ~= 0 then
			it.BodyLocation = 0
		end
	end)

	-- 4. mm8.ini: force FixMonstersBlockingShots=1 (GrayFace patch option).
	--    Like the DLL, this edits the file, and the option is read at engine
	--    startup -- so a correction takes effect on the NEXT launch. Not an
	--    exe patch, hence not in the Engine ledger.
	local path = AppPath .. "mm8.ini"
	local f = io.open(path, "r")
	if f then
		local text = f:read("*a")
		f:close()
		if text:find("FixMonstersBlockingShots=0", 1, true) then
			text = text:gsub("FixMonstersBlockingShots=0",
				"FixMonstersBlockingShots=1", 1)
			f = io.open(path, "w")
			if f then
				f:write(text)
				f:close()
			end
		end
	end

	-- 5. Arena crash at Lord level. MAW rescales MonstersTxt levels, so with a
	--    strong party no monster type falls into the arena's level range and
	--    the engine divides by zero. Offer the 12 types nearest to the range
	--    instead; the engine draws its up-to-6 from those (the nearest alone
	--    would make the whole arena one kind of monster).
	Engine.setArenaPoolFallback(function(min, max, list)
		local function dist(m)
			return m.level < min and min - m.level or m.level > max and m.level - max or 0
		end
		for _, m in ipairs(list) do
			m.tie = math.random()
		end
		table.sort(list, function(a, b)
			local da, db = dist(a), dist(b)
			return da < db or da == db and a.tie < b.tie
		end)
		local ids = {}
		for k = 1, math.min(#list, 12) do
			ids[k] = list[k].id
		end
		return ids
	end)

	Engine.fixHazardTimer()
	Engine.stunSpellAlwaysHits()

	local DIALOG_EDGE_ROWS = 6
	function events.WindowMessage(t)
		if t.Msg ~= 0x200 or Game.CurrentScreen == 0 or not Game.PatchOptions.UILayoutActive() then
			return
		end
		local w, h = Engine.windowClientSize()
		local scale = math.min(w/640, h/480)
		local edge = math.floor((h + 480*scale)/2 - DIALOG_EDGE_ROWS*scale)
		local y = bit.arshift(t.LParam, 16)
		if y >= edge then
			Engine.moveCursorBy(0, edge - 1 - y)
			t.Handled = true
		end
	end

	function events.Action(t)
		if t.Action ~= 23 or not Game.TurnBased or Game.TurnBasedPhase ~= 2 then
			return
		end
		local queue = Game.TurnBasedQueue
		if queue.High < 0 then
			return
		end
		local head = queue[0]
		if head.Kind ~= 4 or head.Index ~= Game.CurrentPlayer or head.RecoveryDelay ~= 0 then
			t.Handled = true
		end
	end
end
