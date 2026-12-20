-- zzzzzzMaw_ChestLock.lua -- Austerity: untrapped chests are locked.
--
-- Opening one, every party member who is up (not dead, eradicated, stoned, paralyzed,
-- unconscious or asleep) and has Disarm Traps rolls
--     chance = 2*ES / (2*ES + map level)
-- ES = Disarm Traps skill x mastery, items included; map level = the level of the map's
-- monsters after bolster (MawMapDropLevel, zzMaw-Monsters.lua). It is the repair / identify
-- roll (zzzzzzMaw_RepairIdentify.lua) with the map level in place of the item level.
-- There is no automatic success, not even at Grandmaster.
--
-- One success opens the chest and it stays open (mapvars.chestUnlocked). When everyone
-- fails, one random item in the chest is destroyed and the chest stays shut; every try
-- after that rolls again. Quest items are never destroyed (no price, a "special" item, or
-- quest-bound in MawCore.SpecialItems), so once only they are left a miss costs nothing.
--
-- Trapped chests are locked too. Their trap comes first, as in the game: a disarm removes
-- it for good, but a trap that goes off re-arms itself, so it explodes again on every try
-- until it is disarmed or the lock is picked. Chests in a map whose MapStats lock is 0 open
-- freely. Other modes are unchanged: Doom and Madness keep their skill threshold
-- (zzMaw-Items.lua, CanOpenChest).

local function austerity()
	return vars and vars.AusterityMode
end

local function isUp(pl)
	return pl.Dead == 0 and pl.Eradicated == 0 and pl.Stoned == 0 and pl.Paralyzed == 0
		and pl.Unconscious == 0 and pl.Asleep == 0
end

local function isQuestItem(n)
	if n <= 0 or n > Game.ItemsTxt.High then
		return false
	end
	local txt = Game.ItemsTxt[n]
	if txt.Value == 0 or txt.Material == 3 then
		return true
	end
	local special = MawCore and MawCore.SpecialItems
	return special ~= nil and special.QuestBound ~= nil and special.QuestBound[n] ~= nil
end

local function mapLevel()
	local level = MawMapDropLevel and MawMapDropLevel()
	return math.max(level or getPartyLevel and getPartyLevel() or 1, 1)
end

-- destroys one random non-quest item; returns its name, or nil when only quest items are left
local function destroyOne(chest)
	local candidates = {}
	for k = 1, chest.Items.High do
		local n = chest.Items[k].Number
		if n ~= 0 and not isQuestItem(n) then
			candidates[#candidates + 1] = k
		end
	end
	if #candidates == 0 then
		return nil
	end
	local it = chest.Items[candidates[math.random(#candidates)]]
	local n = it.Number
	local name = "an item"
	if n > 0 and n <= Game.ItemsTxt.High then
		local txt = Game.ItemsTxt[n]
		name = it.Identified and txt.Name or txt.NotIdentifiedName
	end
	it.Number = 0
	-- let the game lay the remaining items out again (as Multiplayer's chest sync does)
	chest.ItemsPlaced = false
	mem.fill(chest.Inventory['?ptr'], chest.Inventory['?size'], 0)
	return name
end

-- a trap that went off re-arms, unless the same try picked the lock (the lock roll comes
-- after the trap, so it has run by the next tick)
function events.ChestTrapTriggered(i)
	if not austerity() then
		return
	end
	RunNextTick(function()
		local chest = Map.Chests[i]
		local lockless = Game.MapStats[Map.MapStatsIndex].Lock == 0	--no lock to pick there
		if chest and not lockless and not (mapvars.chestUnlocked and mapvars.chestUnlocked[i]) then
			chest.Trapped = true
		end
	end)
end

function events.CanOpenChest(t)
	if not austerity() or not t.CanOpen then
		return
	end
	local chest = Map.Chests[t.ChestId]
	if not chest or Game.MapStats[Map.MapStatsIndex].Lock == 0 then
		return
	end
	mapvars.chestUnlocked = mapvars.chestUnlocked or {}
	if mapvars.chestUnlocked[t.ChestId] then
		return
	end
	local level = mapLevel()
	for i = 0, Party.High do
		local pl = Party[i]
		if isUp(pl) then
			local s, m = SplitSkill(pl:GetSkill(const.Skills.DisarmTraps))
			local es = s*m
			if es > 0 and math.random() < 2*es/(2*es + level) then
				mapvars.chestUnlocked[t.ChestId] = true
				Game.ShowStatusText(pl.Name .. " picks the lock")
				return
			end
		end
	end
	t.CanOpen = false
	local id = Game.CurrentPlayer
	if id < 0 or id > Party.High then
		id = 0
	end
	evt.FaceAnimation(id, const.FaceAnimation.DoorLocked)
	local lost = destroyOne(chest)
	if lost then
		Game.ShowStatusText("The lock holds, and " .. lost .. " inside breaks")
	else
		Game.ShowStatusText("The lock holds")
	end
end
