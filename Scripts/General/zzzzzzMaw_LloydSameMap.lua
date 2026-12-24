-- zzzzzzMaw_LloydSameMap.lua -- Austerity: Lloyd's Beacon can't recall to a beacon on the map the
-- party is on. Clicking such a beacon in recall mode does nothing (no mana, no recovery) and the
-- status line says why. Setting beacons is unchanged. Other modes unchanged (ALL_MODES below).
-- Delete this file to undo it.
--
-- How: mm8.exe's beacon-click handler (0x430DFC) has the clicked slot in esi and at 0x430E2A tests
-- whether it is empty; an empty slot in recall mode (byte 0x517B3C ~= 0) jumps back to the action
-- loop at 0x43036D, before any mana or recovery is spent. The hook sends a same-map beacon there too.

local ALL_MODES = false		-- true: every mode and difficulty, not just Austerity

local RECALL_MODE = 0x517B3C	-- byte: 1 = recall, 0 = set
local CONTINUE = 0x43036D		-- where the game goes for a click on an empty slot in recall mode

local function active()
	return ALL_MODES or (vars ~= nil and vars.AusterityMode == true)
end

-- the beacon slot at address p (player struct + 0x1C98 + slot x 0x1C)
local function slotAt(p)
	local arr = Party.PlayersArray
	local pl = arr[math.floor((p - arr["?ptr"])/arr[0]["?size"])]
	local beacons = pl.Beacons
	return beacons[math.floor((p - beacons["?ptr"])/beacons[0]["?size"])]
end

mem.autohook2(0x430E2A, function(d)
	if mem.u1[RECALL_MODE] == 0 or not active() then
		return
	end
	local ok, slot = pcall(slotAt, d.esi)
	if not ok or not slot or slot.ExpireTime == 0 then
		return
	end
	local name = slot.Map
	if type(name) == "string" and Map.Name and name:lower() == Map.Name:lower() then
		Game.ShowStatusText("This beacon is on this map: Lloyd's Beacon can't take you there")
		d:push(CONTINUE)
		return true
	end
end)
