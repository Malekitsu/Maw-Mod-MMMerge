function events.GenerateItem(t)
	--get party average level
	Handled = true
	--[[calculate party experience
	if Map.MapStatsIndex==0 then return end
	local currentWorld=TownPortalControls.MapOfContinent(Map.MapStatsIndex) 
	if currentWorld==4 then
		return
	end
	local partyLevelItemGen=vars.MMLVL[currentWorld]

	--nerf items in shops is strong if low level
	if Game.freeProgression then
		if (Game.HouseScreen==2 or Game.HouseScreen==95) then
			if partyLevelItemGen<(t.Strength-3)*18 and t.Strength<7 then
				t.Strength=t.Strength-1
			end
			if (t.Strength-2)*18>partyLevelItemGen and t.Strength>2 and t.Strength<7 then
				roll=math.random((t.Strength-3)*18,(t.Strength-2)*18)
				if roll>partyLevelItemGen then
					t.Strength=t.Strength-1
				end
			end
		end
	end
	]]
	if t.Strength==7 then
		t.Strength=6
	end
end

-- Function to get and advance monster type seed (global for use across scripts)
function getMonsterSeed(monsterId)
	-- Initialize global seed if needed
	if not vars.seed then
		vars.seed = os.time()
	end
	
	-- Initialize monster counters if needed
	vars.monsterCounters = vars.monsterCounters or {}
	vars.monsterSeeds = vars.monsterSeeds or {}
	
	-- Initialize this monster type if first encounter
	if not vars.monsterCounters[monsterId] then
		vars.monsterCounters[monsterId] = 0
		-- Create initial seed for this monster type based on global seed + monster ID
		vars.monsterSeeds[monsterId] = vars.seed + (monsterId * 1009)
	end
	
	-- Get current seed for this monster type
	local currentSeed = vars.monsterSeeds[monsterId]
	
	-- Advance counter and generate next seed deterministically
	vars.monsterCounters[monsterId] = vars.monsterCounters[monsterId] + 1
	
	-- Generate next seed using linear congruential generator formula
	-- Using constants from Numerical Recipes: a=1664525, c=1013904223, m=2^32
	vars.monsterSeeds[monsterId] = (vars.monsterSeeds[monsterId] * 1664525 + 1013904223) % 4294967296
	
	return currentSeed
end

-- Function to get boss loot seed based on global seed, map, and boss spawn count
local function getBossLootSeed(mon)
	-- Initialize global seed if needed
	if not vars.seed then
		vars.seed = os.time()
	end
	-- Create deterministic map hash
	local mapName = Map.Name or "default"
	local mapHash = 0
	for i = 1, #mapName do
		mapHash = mapHash + string.byte(mapName, i) * i * 31
	end
	
	-- Add map index if available
	if Map.MapStatsIndex then
		mapHash = mapHash + Map.MapStatsIndex * 97
	end
	local index=mon:GetIndex()
	mapvars.BossSeed = mapvars.BossSeed or {}
	mapvars.BossSeed[index] = mapvars.BossSeed[index] or 0
	-- Create boss seed based on: global seed + map hash + boss spawn count + monster ID
	local bossLootSeed = vars.seed + mapHash + (index * 1337) + (mon.Id * 2003) + mapvars.BossSeed[index]
	mapvars.BossSeed[index] = mapvars.BossSeed[index]+1
	
	-- Ensure seed is positive and within reasonable range
	bossLootSeed = math.abs(bossLootSeed) % 2147483647
	
	return bossLootSeed
end

--the three base equipment id bands: MM8 1-151, MM6 803-936, MM7 1603-1736.
--Artifacts and quest items sit outside them; 0 is an empty slot, not an item.
function IsBaseItemId(num)
	return (num >= 1 and num <= 151) or (num >= 803 and num <= 936) or (num >= 1603 and num <= 1736)
end

--artifact id bands, one per game. ancientWeapons sit outside these, inside
--the base bands, so tests that want them too must add them explicitly.
function IsArtifactId(num)
	return (num >= 500 and num <= 543) or (num >= 1302 and num <= 1354) or (num >= 2020 and num <= 2049)
end

--base equipment the loot/enchant system may roll on: ancientWeapons are
--artifacts that happen to fall inside the bands, so they are excluded.
--Crafting deliberately does NOT use this -- the alchemy and potion gates
--test IsBaseItemId, so ancient weapons stay craftable by hand while the
--loot roller never touches them.
function IsEnchantableItem(it)
	return IsBaseItemId(it.Number) and not table.find(ancientWeapons, it.Number)
end

------------------------------------------------------------------------
-- LootContext -- what a corpse hands to the item generator.
--
-- One producer (PickCorpse), one consumer (ItemGenerated), so this state
-- belongs to this file and not to a shared type. take() empties it: one corpse
-- feeds one drop, and anything a corpse leaves behind because it rolled
-- nothing dies here instead of leaking into the next chest.
--
-- restore() exists for one reason. A boss drop whose rolled item is not a base
-- item calls Item:Randomize, and Randomize calls 0x453ECC -- the exact engine
-- function the ItemGenerated hook sits on (structs.Item.Randomize). One drop
-- therefore runs the handler TWICE and the INNER call is the one that
-- generates, so the outer call hands the context back before recursing.
------------------------------------------------------------------------
local lootContext = {}
local LootContext = {}

--the corpse's contribution to the next drop
function LootContext.set(t)
	lootContext = {
		monsterLevel = t.monsterLevel,
		multiplier = t.multiplier,
		boss = t.boss,
		omnipotent = t.omnipotent,
	}
end

--chest artifacts are re-rolled through the boss path (AfterLoadMap)
function LootContext.markBoss()
	lootContext.boss = true
end

function LootContext.take()
	local c = lootContext
	lootContext = {}
	return {
		monsterLevel = c.monsterLevel,
		multiplier = c.multiplier or 1,
		boss = c.boss == true,
		omnipotent = c.omnipotent == true,
	}
end

function LootContext.restore(drop)
	lootContext = drop
end

function events.PickCorpse(t)
	--if Game.BolsterAmount~=300 then return end
	local monster = Map.Monsters[t.MonsterIndex]
	if monster then
		-- Check if this is a boss monster (NameId 220-299)
		local isBoss = monster.NameId >= 220 and monster.NameId < 300
		
		-- Apply deterministic seeding first
		if isBoss then
			-- Use boss loot seeding for all modes
			local seed = getBossLootSeed(monster)
			Game.RandSeed = seed
			math.randomseed(seed)
		elseif vars.insanityMode then
			-- Use new deterministic monster-type seeding for insanity mode
			local seed = getMonsterSeed(monster.Id)
			Game.RandSeed = seed
			math.randomseed(seed)
		else
			-- Use old position-based seeding for other modes
			-- Check if seed exists for this monster, if not create one
			if not mapvars.MonsterSeed or not mapvars.MonsterSeed[t.MonsterIndex] then
				-- Initialize mapvars.MonsterSeed if it doesn't exist
				mapvars.MonsterSeed = mapvars.MonsterSeed or {}
				
				-- Create deterministic seed for this monster
				local mapName = Map.Name or "default"
				local mapSeed = vars.seed
				for i = 1, #mapName do
					mapSeed = mapSeed + string.byte(mapName, i) * i * 13
				end
				
				-- Add map index if available
				if Map.MapStatsIndex then
					mapSeed = mapSeed + Map.MapStatsIndex * 47
				end
				
				-- Generate seed for this specific monster
				local monsterSeed = mapSeed + t.MonsterIndex * 97
				mapvars.MonsterSeed[t.MonsterIndex] = monsterSeed
			end
			
			Game.RandSeed = mapvars.MonsterSeed[t.MonsterIndex]
			math.randomseed(mapvars.MonsterSeed[t.MonsterIndex])
		end
		
		-- Now perform loot calculations (merged from zzMaw-Monsters.lua)
		local mon = monster
		
		-- Calculate gold
		local lvl = BLevel[mon.Id] or mon.Level
		local gold = mon.TreasureDiceCount * (mon.TreasureDiceSides + 1) / 2
		local newGold = (bolsterLevel2 + lvl) * 7.5
		local tier = 2
		
		if mon.Id % 3 == 1 then
			newGold = newGold / 2
			tier = 1
		elseif mon.Id % 3 == 0 then
			newGold = newGold * 2
			tier = 3
		end
		
		if gold > 0 and newGold > gold then
			local goldMult = (bolsterLevel2 + lvl)^1.5 / (lvl)^1.5
			mon.TreasureDiceCount = math.min(newGold^0.5, 255)
			mon.TreasureDiceSides = math.min(newGold^0.5, 255)
		end
		
		-- Calculate loot chances and quality
		if mon.Item == 0 and (mon.NameId < 220 or mon.NameId > 300) then
			local name = Game.MapStats[Map.MapStatsIndex].Name
			local lvlID = mon.Id
			if tier == 1 then
				lvlID = mon.Id + 1
			elseif tier == 3 then
				lvlID = mon.Id - 1
			end
			local lvl = math.max(basetable[lvlID].Level, mapLevels[name].Low)
			local originalValue = math.min(mon.TreasureItemPercent, 50)
			mon.TreasureItemPercent = math.ceil(mon.Level^0.5 * (1 + tier) * 0.5 + originalValue * 0.3)
			
			if vars.Mode == 2 then
				mon.TreasureItemPercent = round(mon.TreasureItemPercent * 0.5)
			elseif Game.BolsterAmount == 300 then
				mon.TreasureItemPercent = round(mon.TreasureItemPercent * 0.75)
			end
			
			local itemTier = (lvl + 10 * tier) / 20
			if itemTier % 1 > math.random() then
				itemTier = itemTier + 1
			end
			itemTier = math.floor(itemTier)
			mon.TreasureItemLevel = math.max(math.min(itemTier, 6), 1)
			if itemTier <= 0 then
				mon.TreasureItemPercent = round(mon.TreasureItemPercent * 2^(itemTier - 1))
			end
			if math.random() < 0.7 then
				mon.TreasureItemType = 0
			end
		end
		
		local dropIsBoss, dropIsOmnipotent=false, false
		-- Special handling for bosses and resurrected
		if mon.NameId > 300 then
			mon.TreasureItemPercent = round(mon.TreasureItemPercent / 4)
			mon.TreasureDiceSides = math.max(round(mon.TreasureDiceSides / 4), 1)
		elseif mon.NameId > 220 or mon.NameId == 160 then
			mon.TreasureItemPercent = 100
			local skill = string.match(Game.PlaceMonTxt[mon.NameId], "([^%s]+)")
			if skill == "Broodling" then
				if mon.Id % 3 == 0 then
					mon.TreasureItemPercent = 30
				elseif mon.Id % 3 == 2 then
					mon.TreasureItemPercent = 10
				elseif mon.Id % 3 == 1 then
					mon.TreasureItemPercent = 4
				end
			end
			
			-- Item tier for bosses
			local name = Game.MapStats[Map.MapStatsIndex].Name
			local lvl = math.max(basetable[mon.Id].Level, mapLevels[name].Low)
			local id = mon:GetIndex()
			if id and mapvars.uniqueMonsterLevel and mapvars.uniqueMonsterLevel[id] then
				lvl = mapvars.uniqueMonsterLevel[id]
			end
			local itemTier = lvl / 20 + 2
			if itemTier % 1 > math.random() then
				itemTier = itemTier + 1
			end
			itemTier = math.floor(itemTier)
			mon.TreasureItemLevel = math.max(math.min(itemTier, 6), 2)
			dropIsBoss = true
			local monsterSkill = string.match(Game.PlaceMonTxt[mon.NameId], "([^%s]+)")
			if monsterSkill == "Omnipotent" then
				dropIsOmnipotent = true
			end
		end
		
		-- Loot filter code
		goldBeforeLoot = Party.Gold
		lootFromMonster = true
		LootContext.set{
			monsterLevel=getMonsterLevel(mon),
			boss=dropIsBoss,
			omnipotent=dropIsOmnipotent,
		}
		local pickCorpseDefault=t.CallDefault
		t.CallDefault=function()
			local allowed=t.Allow
			pickCorpseDefault()
			if allowed then
				mon.TreasureGenerated=false
				mon.AIState=const.AIState.Removed
			end
		end
		-- Handle seed state after loot calculations
		RunNextTick(function()
			lootFromMonster = false
			-- Update seed for non-insanity mode if needed
			if not vars.insanityMode and not isBoss then
				mapvars.MonsterSeed[t.MonsterIndex] = Game.RandSeed
			end
		end)
	end
end

function events.CastTelepathy(t)
	--if Game.BolsterAmount~=300 then return end
	local monster = Map.Monsters[t.MonsterIndex]
	if monster then
		-- Check if this is a boss monster (NameId 220-299)
		local isBoss = monster.NameId >= 220 and monster.NameId < 300
		
		if isBoss then
			-- Use boss loot seeding for all modes
			local seed = getBossLootSeed(monster)
			Game.RandSeed = seed
			RunNextTick(function()
			end)
		elseif vars.insanityMode then
			-- Use new deterministic monster-type seeding for insanity mode
			local seed = getMonsterSeed(monster.Id)
			Game.RandSeed = seed
			RunNextTick(function()
			end)
		else
			-- Use old position-based seeding for other modes
			Game.RandSeed = mapvars.MonsterSeed[t.MonsterIndex]
			RunNextTick(function()
				mapvars.MonsterSeed[t.MonsterIndex] = Game.RandSeed
			end)
		end
	end
end
function events.LoadMap()
	--if Game.BolsterAmount~=300 then return end
	if not vars.insanityMode then
		-- Use old seeding system for non-insanity modes
		if not mapvars.MonsterSeed then
			-- Generate or use existing global seed
			if not vars.seed then
				vars.seed = os.time()
			end
			
			-- Create map-specific seed variation
			local mapName = Map.Name or "default"
			local mapSeed = vars.seed
			for i = 1, #mapName do
				mapSeed = mapSeed + string.byte(mapName, i) * i * 13
			end
			
			-- Add map index if available
			if Map.MapStatsIndex then
				mapSeed = mapSeed + Map.MapStatsIndex * 47
			end
			
			-- Set the combined seed
			Game.RandSeed = mapSeed
			math.randomseed(mapSeed)
			
			mapvars.MonsterSeed = {}
			for i = 0, Map.Monsters.High do
				local monster = Map.Monsters[i]
				if monster then
					-- Generate enough variation for each monster
					local monsterSeed = Game.RandSeed + i * 97
					Game.RandSeed = monsterSeed
					math.randomseed(monsterSeed)
					
					-- Additional randomization to ensure all combinations possible
					for j = 1, 50 + (i % 20) do
						Game.Rand()
						math.random()
					end
					
					mapvars.MonsterSeed[i] = Game.RandSeed
				end
			end
		end
	end
end
--create tables to calculate special enchant
function events.GameInitialized2()
	Game.ItemsTxt[67].NotIdentifiedName="Mace"
	Game.ItemsTxt[804].NotIdentifiedName="Longsword"
	--calculate totals by enchant type
	totBonus2={}
	for k=0,3 do
		totBonus2[k]={}
		for v=0, 11 do
			totBonus2[k][v]=0
			for i=0, Game.SpcItemsTxt.High do
				lvl=Game.SpcItemsTxt[i].Lvl
				if lvl==k then
					totBonus2[k][v]=totBonus2[k][v]+Game.SpcItemsTxt[i].ChanceForSlot[v]
				end
			end
		end
	end
	
	--calculate total of each item level per item type
	itemStrength={}	
	itemStrength[3]={}
	itemStrength[4]={}
	itemStrength[5]={}
	itemStrength[6]={}
	for v=0, 11 do	
		itemStrength[3][v]=totBonus2[0][v]+totBonus2[1][v]
		itemStrength[4][v]=totBonus2[0][v]+totBonus2[1][v]+totBonus2[2][v]
		itemStrength[5][v]=totBonus2[1][v]+totBonus2[2][v]+totBonus2[3][v]
		itemStrength[6][v]=totBonus2[3][v]
	end
	--list of possible enchants per item level
	enchants={}
	enchants[3]={0,1}
	enchants[4]={0,1,2}
	enchants[5]={1,2,3}
	enchants[6]={3}
end


function encStrUpNormal(tier)
	if tier<=12 then
		return 1+tier*2
	end
	return 25 + 175*math.min((tier-12)/(GetLootTier(MawCore.ItemLevel.LEVEL_CAP)-12), 1)
end

function encStrUpAusterity(tier)
	if tier<=30 then
		return tier+2
	end
	return 32+(tier-30)*2
end

encStrUp=encStrUpNormal


local function applyDifficulty(strength)
	return math.ceil(strength*GetDifficultyExtraPower())
end

local PRIMORDIAL_ENCHANT_MULT = 1.25
local function rollEnchantStrength(tier, rarity)
	local range=enchantStrengthRange[rarity]
	if range then
		return round(applyDifficulty(encStrUp(tier))
			*math.random(range.Min, range.Max)/ENCHANT_STRENGTH_DIV)
	end
	range=ENCHANT_STRENGTH_DEFAULT
	return applyDifficulty(round(encStrUp(tier)
		*math.random(range.Min, range.Max)/ENCHANT_STRENGTH_DIV))
end

function GetPrimordialMaxEnchantStrength()
	local range=enchantStrengthRange[const.Rarity.Primordial]
	return round(applyDifficulty(encStrUpNormal(math.huge))*range.Max/ENCHANT_STRENGTH_DIV)
end

LOOT_STRENGTH_MAX = 6

function GetLootStrength(level)
	return math.min(1 + (level or 0)/TIER_LEVELS, LOOT_STRENGTH_MAX)
end

function GetLootTier(level)
	return (level or 0)/TIER_LEVELS + GetLootStrength(level)
end

function GetMaxEnchantStrength(level)
	--NOTE: FOR ESTIMATOR ITEMS ARE EITHER PRIMORDIAL OR LEGENDARY, SO WE ACCOUNT AN AVERAGE OF STAT*1.1
	--this is false only for celestials, but it's ok.
	return encStrUp(GetLootTier(level))*GetDifficultyExtraPower()*((PRIMORDIAL_ENCHANT_MULT-1)*0.4+1)
end

local PRIMORDIAL_CHARGES_MULT = 1.2
local ANCIENT_MIN_CHARGES = 2
local PRIMORDIAL_MIN_CHARGES = 4

SHOP_LEVEL_SHARE = 0.75

function GetMaxItemCharges()
	return MawCore.ItemLevel.MaxPower()
end

function GetItemChargesCap(it)
	return MawCore.ItemLevel.MaxPower()
end

local function rollTierCharges(charges, rarity)
	local rolled
	if rarity==const.Rarity.Primordial or rarity==const.Rarity.Celestial then
		rolled = math.max(round(charges*PRIMORDIAL_CHARGES_MULT), charges+PRIMORDIAL_MIN_CHARGES)
	elseif rarity==const.Rarity.Ancient then
		rolled = math.max(round(charges*math.random(20,PRIMORDIAL_CHARGES_MULT*20)/20),
			charges+ANCIENT_MIN_CHARGES)
	elseif rarity==const.Rarity.Legendary then
		rolled = round(charges*math.random(16,20)/20)
	else
		rolled = round(charges*math.random(12,20)/20)
	end
	return math.min(rolled, GetMaxItemCharges())
end

function GetPrimordialCharges(level)
	return rollTierCharges(MawCore.ItemLevel.PowerFor(level), const.Rarity.Primordial)
end

function GetItemDropLevel(it)
	local stored=GetStoredDropLevel(it)
	if stored>0 then
		return stored
	end
	local charges=it.MaxCharges
	local tier=GetAncientTier(it)
	if tier==2 then
		charges=math.floor(math.min(charges/PRIMORDIAL_CHARGES_MULT,
			charges-PRIMORDIAL_MIN_CHARGES))
	elseif tier==1 then
		--ancient rolled a random 1.0..1.2x: undo the midpoint
		charges=math.floor(math.min(charges/((1+PRIMORDIAL_CHARGES_MULT)/2),
			charges-ANCIENT_MIN_CHARGES))
	end
	return charges*MawCore.ItemLevel.PerPower
end


--Bolster/insanity multiplier: it raises the tier cap AND multiplies every
--rolled enchant strength. Insanity overrides the bolster, as in the generator.
function GetDifficultyExtraPower()
	if vars.insanityMode then
		return 1.2
	elseif vars.Mode==2 then
		return 1.1
	elseif vars.trueNightmare then
		return 1.05
	end
	return 1
end

function GetEnchantTierBonus()
	local bonus=0
	if mapvars and mapvars.mapAffixes then
		bonus=bonus+math.floor(math.max((mapvars.mapAffixes.Power-30+2)/2,0))
	end
	if Map.Name=="d42.blv" then
		bonus=bonus+20
	end
	return bonus
end

const.Rarity={
	Common=1,
	Uncommon=2,
	Rare=3,
	Epic=4,
	Ancient=5,
	Primordial=6,
	Legendary=7,
	Celestial=8,
}

AUSTERITY_CELESTIAL_DROPS = false	--Austerity: let Celestial items drop too
AUSTERITY_LEGENDARY_LEVEL = 350	--Austerity: legendaries drop once the party is past this level

rarityUpgradeChance = {
	[const.Rarity.Celestial]  = 0.002,
	[const.Rarity.Legendary]  = 0.03,
	[const.Rarity.Primordial] = 0.04,
	[const.Rarity.Ancient]    = 0.12,
}

shopRarityRedirect = {
	[const.Rarity.Celestial]  = false,
	[const.Rarity.Legendary]  = false,
	[const.Rarity.Primordial] = false,
	[const.Rarity.Ancient]    = const.Rarity.Primordial,
}
--the AncientTier a Primordial carries, which is what a shop Ancient gets charged as
SHOP_ANCIENT_PRICE_TIER = 2

BOSS_ROLL_DIVISOR = 4	--band roll window: math.random()/BOSS_ROLL_DIVISOR
BOSS_RARITY_MULT = 2	--upgrade cascade multiplier

local rarityDifficultyMult = {
	[1] = 1,	--bolster 40
	[2] = 1,	--bolster 70
	[3] = 1,	--bolster 100, baseline
	[4] = 1.1,	--bolster 150
	[5] = 1.2,	--bolster 200
	[6] = 1.4,	--bolster 300
	[7] = 1.6,	--doom
	[8] = 1.8,	--road to insanity
	[9] = 2,	--beyond madness
}

local rarityPityField = {
	[const.Rarity.Celestial]  = "celestialPityCounter",
	[const.Rarity.Legendary]  = "legendaryPityCounter",
	[const.Rarity.Primordial] = "primordialPityCounter",
}

--rows must stay ordered: Epic <= Rare <= Uncommon <= Common, or the band in
--between collapses to nothing
enchantChances={
	[const.Rarity.Epic]    ={Base=5,   PerTier=0.75, Cap=20},
	[const.Rarity.Rare]    ={Base=20,   PerTier=2,   Cap=60},
	[const.Rarity.Uncommon]={Base=60,  PerTier=1,  Cap=80},
	[const.Rarity.Common]  ={Base=100, PerTier=0,   Cap=100},
}
--all three bands reach their Cap at tier 20
function GetEnchantChance(rarity, lootTier)
	local c=enchantChances[rarity]
	return math.min(c.Base + c.PerTier*lootTier, c.Cap)
end

function GetEnchantBands(lootTier, difficulty)
	local mult=rarityBandMult[difficulty or GetDifficulty()] or {}
	local widths, total, previous = {}, 0, 0
	for r=const.Rarity.Epic, const.Rarity.Common, -1 do
		local threshold=GetEnchantChance(r, lootTier)
		local w=math.max(threshold-previous, 0)*(mult[r] or 1)
		widths[r]=w
		total=total+w
		previous=threshold
	end
	if total<=0 then
		return {[const.Rarity.Common]=100}, 100
	end
	for r, w in pairs(widths) do
		widths[r]=w/total*100
	end
	return widths, 100
end

--Austerity shop renew: widen the Uncommon..Epic bands by mult (Common keeps its width)
function BoostEnchantBands(bands, mult)
	local out, total = {}, 0
	for r, w in pairs(bands) do
		if r>=const.Rarity.Uncommon then
			w=w*mult
		end
		out[r]=w
		total=total+w
	end
	return out, total
end

rarityBandMult={
	[1]={},	--bolster 40
	[2]={},	--bolster 70
	[3]={},	--bolster 100, baseline
	[4]={[const.Rarity.Epic]=1.5, [const.Rarity.Rare]=1.4, [const.Rarity.Uncommon]=1.4},	--bolster 150
	[5]={[const.Rarity.Epic]=2,   [const.Rarity.Rare]=1.8, [const.Rarity.Uncommon]=1.6},	--bolster 200
	[6]={[const.Rarity.Epic]=2.5, [const.Rarity.Rare]=2.2, [const.Rarity.Uncommon]=1.8},	--bolster 300
	[7]={[const.Rarity.Epic]=3,   [const.Rarity.Rare]=2.6, [const.Rarity.Uncommon]=2},	--doom
	[8]={[const.Rarity.Epic]=4,   [const.Rarity.Rare]=3, [const.Rarity.Uncommon]=2.2},	--road to insanity
	[9]={[const.Rarity.Epic]=5.5, [const.Rarity.Rare]=3.4, [const.Rarity.Uncommon]=2.4},	--beyond madness
}

enchantStrengthRange={
	[const.Rarity.Celestial] ={Min=25, Max=25},
	[const.Rarity.Primordial]={Min=25, Max=25},
	[const.Rarity.Ancient]   ={Min=20, Max=25},
	[const.Rarity.Legendary] ={Min=16, Max=20},
}
ENCHANT_STRENGTH_DEFAULT={Min=8, Max=20}	--Common..Epic
ENCHANT_STRENGTH_DIV=20

enchantCountByRarity={
	[const.Rarity.Common]=0,
	[const.Rarity.Uncommon]=1,
	[const.Rarity.Rare]=2,
	[const.Rarity.Epic]=3,
	[const.Rarity.Ancient]=3,
	[const.Rarity.Primordial]=3,
	[const.Rarity.Legendary]=3,
	[const.Rarity.Celestial]=3,
}

--The rarity an item IS, as opposed to the one it was rolled at. Nothing
--stores it: RollItemRarity only decides it while generating, so it has to be
--read back off the item -- the rarity bits for everything from ancient up,
--the enchant count (the same one enchantCountByRarity states) below that.
function MawItemRarity(it)
	if IsCelestialItem(it) then
		return const.Rarity.Celestial
	elseif HasLegendaryAffix(it) then
		return const.Rarity.Legendary
	end
	local tier=GetAncientTier(it)
	if tier==2 then
		return const.Rarity.Primordial
	elseif tier==1 then
		return const.Rarity.Ancient
	end
	local enchants=0
	if it.Bonus>0 then enchants=enchants+1 end
	if HasEnc2(it) then enchants=enchants+1 end
	if it.Bonus2>0 then enchants=enchants+1 end
	if enchants>=enchantCountByRarity[const.Rarity.Epic] then
		return const.Rarity.Epic
	elseif enchants>=enchantCountByRarity[const.Rarity.Rare] then
		return const.Rarity.Rare
	elseif enchants>=enchantCountByRarity[const.Rarity.Uncommon] then
		return const.Rarity.Uncommon
	end
	return const.Rarity.Common
end

cubeQualityStep={
	[const.Rarity.Common]=20,
	[const.Rarity.Uncommon]=20,
	[const.Rarity.Rare]=10,
	[const.Rarity.Epic]=7,
	[const.Rarity.Ancient]=5,
	[const.Rarity.Primordial]=4,
	[const.Rarity.Legendary]=4,
	[const.Rarity.Celestial]=1,
}
CUBE_QUALITY_STEP_ARTIFACT=1

function CanTakeCube(it)
	local txt=it:T()
	if txt.EquipStat<=2 and txt.Skill<const.Skills.Shield then
		return true
	end
	return (txt.Skill>=const.Skills.Shield and txt.Skill<=const.Skills.Plate)
		or (txt.Skill==40 and txt.EquipStat~=12)
end

function GetCubeQualityStep(it)
	if not CanTakeCube(it) then
		return 0
	end
	if IsArtifactItem(it) then
		return CUBE_QUALITY_STEP_ARTIFACT
	end
	return cubeQualityStep[MawItemRarity(it)] or 0
end

function MawQualityText(it)
	local quality=GetItemQuality(it)
	if quality<=0 then
		return ""
	end
	return StrColor(255, 190, 90, "\nQuality bonus: +" .. quality .. "%")
end
--============================= end RARITY =============================

function GetRarityBaseMultiplier(lootTier, lootMultiplier, difficulty)
	--how far the loot has ramped at this tier, from the same curve the roll uses
	local tierFactor=GetEnchantChance(const.Rarity.Uncommon, lootTier)
		/enchantChances[const.Rarity.Uncommon].Cap
	return (rarityDifficultyMult[difficulty or GetDifficulty()] or 1)
		*tierFactor*(lootMultiplier or 1)^0.5
end

function GetRarityMultiplier(lootTier, bossLoot, lootMultiplier)
	local mult=GetRarityBaseMultiplier(lootTier, lootMultiplier)
	if bossLoot then
		mult=mult*BOSS_RARITY_MULT
	end
	if mapvars and mapvars.mapAffixes then
		local nAff=0
		for i=1,4 do
			if mapvars.mapAffixes[i]>0 then
				nAff=nAff+1
			end
		end
		mult=mult*(1+(mapvars.mapAffixes.Power*nAff+nAff*20)/400)
	end
	return mult
end

function RollItemRarity(lootTier, bossLoot, noLegendary, lootMultiplier, isShop, noCelestial)
	local mult=GetRarityMultiplier(lootTier, bossLoot, lootMultiplier)
	if isShop and MawShopRenewBoost then	--Austerity shop renew (refreshItems)
		mult=mult*MawShopRenewBoost
	end
	local result=const.Rarity.Epic
	for rarity=const.Rarity.Celestial, const.Rarity.Ancient, -1 do
		local base=rarityUpgradeChance[rarity]
		if isShop then
			local borrow=shopRarityRedirect[rarity]
			base=borrow and rarityUpgradeChance[borrow] or 0
		elseif noLegendary and rarity>=const.Rarity.Legendary then
			base=0
		elseif noCelestial and rarity>=const.Rarity.Celestial then
			base=0
		end
		if base>0 then
			local field=rarityPityField[rarity]
			local chance=base
			if field then
				vars[field]=vars[field] or 0
				chance=pity_chance(base, vars[field])
			end
			chance=chance*mult
			if math.random()<chance then
				if field then
					vars[field]=0
				end
				result=rarity
				break
			end
		end
	end
	--a rarity this roll could never have produced does not charge its pity, which
	--is what the noLegendary case already did -- the shop just blocks more of them
	for rarity, field in pairs(rarityPityField) do
		local blocked=(isShop and not shopRarityRedirect[rarity])
			or (noLegendary and rarity>=const.Rarity.Legendary)
			or (noCelestial and rarity>=const.Rarity.Celestial)
		if rarity>result and not blocked then
			vars[field]=(vars[field] or 0)+mult
		end
	end
	return result
end

local function enchantStrengthMean(rarity)
	local range=enchantStrengthRange[rarity] or ENCHANT_STRENGTH_DEFAULT
	return (range.Min+range.Max)/2/ENCHANT_STRENGTH_DIV
end

--one drop's worth, as a fraction of that ceiling: how many enchant slots the
--rarity fills, times how hard they rolled
local function rarityItemFraction(rarity)
	local slots=enchantCountByRarity[const.Rarity.Celestial]
	local ceiling=enchantStrengthMean(const.Rarity.Primordial)
	return enchantCountByRarity[rarity]/slots*enchantStrengthMean(rarity)/ceiling
end

function GetRarityDistribution(lootTier, difficulty)
	local bands=GetEnchantBands(lootTier, difficulty)
	local dist={}
	for rarity=const.Rarity.Common, const.Rarity.Epic do
		dist[rarity]=(bands[rarity] or 0)/100
	end
	local epic=dist[const.Rarity.Epic]
	local mult=GetRarityBaseMultiplier(lootTier, nil, difficulty)
	local left=1
	for rarity=const.Rarity.Celestial, const.Rarity.Ancient, -1 do
		local chance=math.min(rarityUpgradeChance[rarity]*mult, 1)
		dist[rarity]=epic*left*chance
		left=left-left*chance
	end
	dist[const.Rarity.Epic]=epic*left
	return dist
end

local rarityByValue
local function getRarityByValue()
	if not rarityByValue then
		rarityByValue={}
		for rarity=const.Rarity.Common, const.Rarity.Celestial do
			rarityByValue[#rarityByValue+1]=rarity
		end
		table.sort(rarityByValue, function(a, b)
			return rarityItemFraction(a)<rarityItemFraction(b)
		end)
	end
	return rarityByValue
end

function GetExpectedEnchantFraction(lootTier, drops, difficulty)
	local dist=GetRarityDistribution(lootTier, difficulty)
	local n=math.max(drops or 1, 1)
	local expected, below=0, 0
	for _, rarity in ipairs(getRarityByValue()) do
		local cumulative=below+(dist[rarity] or 0)
		expected=expected+rarityItemFraction(rarity)*(cumulative^n-below^n)
		below=cumulative
	end
	return expected
end
--======================= end EXPECTED LOOT QUALITY =======================

local function baseEnchantRange(it)
	return GetItemEquipStat(it)==10 and 16 or 10
end

function RollEnchantType(it, exclude)
	local highest=baseEnchantRange(it)
	local id
	repeat
		id=math.random(1,highest)
	until id~=exclude
	return id
end

function CraftingDay()
	return math.floor(Game.Time/const.Day)
end

function GetItemSeed(it)
	return it.Number*10000+it.MaxCharges*1000+it.Bonus*100+it.BonusStrength*10+it.Charges+CraftingDay()
end

local function todaysPick(list)
	if #list>0 then
		return list[CraftingDay()%#list+1]
	end
end

function CraftBaseEnchantType(it, exclude)
	local list={}
	for id=1,baseEnchantRange(it) do
		if id~=exclude then
			list[#list+1]=id
		end
	end
	for id=17,24 do
		if id~=exclude then
			list[#list+1]=id
		end
	end
	return todaysPick(list)
end

function CraftBaseEnchantStrength(it, stat)
	local strength=math.min(it.BonusStrength,ENC2_MAX_STRENGTH)
	if stat>=17 and it.Bonus<17 then
		local mult=slotMult[GetItemEquipStat(it)] or 1
		strength=math.ceil(MawCore.Formulas.skillEnchantPower(strength/mult)*mult)
	end
	return strength
end

function CraftPotionEnchantType(it)
	local list={}
	for id=1,baseEnchantRange(it) do
		list[#list+1]=id
	end
	for id=17,24 do
		list[#list+1]=id
	end
	return todaysPick(list)
end

function CraftSpecialEnchant(it)
	local slot=Game.ItemsTxt[it.Number].EquipStat
	if slot>=12 then
		return
	end
	local power=6
	local list={}
	for i=0,Game.SpcItemsTxt.High do
		local spc=Game.SpcItemsTxt[i]
		if table.find(enchants[power], spc.Lvl) and spc.ChanceForSlot[slot]>0 then
			list[#list+1]=i+1
		end
	end
	return todaysPick(list)
end

TIER_LEVELS = 15

function GetTier(level)
	return math.floor((level or 0)/TIER_LEVELS)
end

function events.BeforeLoadMap()
	if vars.AusterityMode then
		encStrUp=encStrUpAusterity
	else
		encStrUp=encStrUpNormal
	end
end

local goldId={187,188,189,197,198,199,999,1000,1001,1799,1800,1801}
function events.AfterLoadMap()
	Sleep(1)
	if not mapvars.chestGoldFix then
		local name=Game.MapStats[Map.MapStatsIndex].Name
		local mapLevel=(mapLevels[name].Low+mapLevels[name].Mid+mapLevels[name].High)/3
		if vars.madnessMode and madnessMapLevels[name] then
			bolsterLevel=madnessMapLevels[name]
		end	
		if mapvars.mapAffixes then
			bolsterLevel=mapvars.mapAffixes.Power*10+20
		end
		for i=0,Map.Chests.High do
			for k=1,Map.Chests[i].Items.High do
				local it=Map.Chests[i].Items[k]
				if table.find(goldId,it.Number) then
					local goldType=(table.find(goldId,it.Number)-1)%3+1
					if goldType==3 then
						goldType=4
					end
					it.Bonus2=10*(mapLevel+bolsterLevel)*goldType*(0.66+math.random()*0.66)
				end
			end
		end
		mapvars.chestGoldFix=true
	end
	
	if not mapvars.lootFiltered then
		for i=0,Map.Chests.High do
			for k=1,Map.Chests[i].Items.High do
				local it=Map.Chests[i].Items[k]
				if IsBaseItemId(it.Number) then
					local itemPower=1
					if it.Bonus>0 then
						itemPower=itemPower+1
					end
					if it.Bonus2>0 then
						itemPower=itemPower+1
					end
					if HasEnc2(it) then
						itemPower=itemPower+1
					end
					if IsCelestialItem(it) then
						itemPower=8
					elseif HasLegendaryAffix(it) then
						itemPower=7
					elseif IsPrimordialItem(it) then
						itemPower=6
					elseif IsAncientItem(it) then
						itemPower=5
					end
					
					local filter=vars.MAWSETTINGS.lootFilter
					
					local tierList={"Common", "Uncom.", "Rare", "Epic", "Ancient", "Primordial", "Legendary", [0]="OFF"}
					local filterPower=table.find(tierList, filter)
					local itemID=it.Number
					if itemPower<=filterPower then
						local goldId={1799,999,187,1800,1000,188,1801,1001,189}
						local itemGold=getItemValue(it, true)
						it.Number=goldId[math.min((itemPower)*2-math.random(0,1),9)]
						it.Bonus2=itemGold
					end
				end
			end
		end
		mapvars.lootFiltered = true
	end
end

function events.ItemGenerated(t)
	if Game.CurrentScreen==16 or Game.CurrentScreen==21 then return end
	--one corpse feeds one drop: consume the whole context here
	local drop=LootContext.take()
	if IsArtifactId(t.Item.Number) then
		LootContext.restore(drop)
		t.Item:Randomize(t.Strength, 0)
		return
	end
	--boss items forced
	if drop.boss then
		if not IsEnchantableItem(t.Item) then
			--Randomize re-enters this handler; the inner call is the real
			--consumer, so give the context back to it
			LootContext.restore(drop)
			t.Item:Randomize(t.Strength, 0)
			return
		end
	end
	if vars then
		if vars.SeedList==nil then
			vars.SeedList={}
			for i=0,2500 do
				vars.SeedList[i]=i*1000000000+math.random(0,999999999)
			end
		end
		math.randomseed(vars.SeedList[t.Item.Number])
		vars.SeedList[t.Item.Number]=t.Item.Number*1000000000+math.random(0,999999999)
	end

	if Map.MapStatsIndex==0 then
		return 
	end
	
	if t.Strength==7 then
		return
	end

	-- Build combined artifact list and initialize pity counters
	if Game.HouseScreen~=2 and Game.HouseScreen~=95 and IsEnchantableItem(t.Item) then
		local artifactChance = 0.005 * drop.multiplier
		vars.artifactRollPity = vars.artifactRollPity or 0
		local chance = pity_chance(artifactChance, vars.artifactRollPity)
		if math.random() < chance then
			vars.artifactRollPity = 0
			local allArtifacts = {}
			for _, v in ipairs(mawArtifacts) do 
				allArtifacts[#allArtifacts + 1] = v 
			end
			vars.artPity = vars.artPity or {}
			for i = 1, #allArtifacts do
				vars.artPity[i] = vars.artPity[i] or 0
			end
			local rolledIndex = get_affix(vars.artPity)
			vars.artPity[rolledIndex] = vars.artPity[rolledIndex] + 1
			t.Item.Number = allArtifacts[rolledIndex]
			local level = round(getTotalLevel())
			t.Item.BonusExpireTime = math.min(math.max(level,1), 1000)
			t.Item.BonusStrength=0
			t.Item.Bonus2=0
			t.Item.Bonus=0
			t.Item.Charges=0
		else
			vars.artifactRollPity = vars.artifactRollPity + drop.multiplier
		end
	end	

	-- spawn crafting materials in misc shops, substituting recipes
	if (Game.HouseScreen == 2 or Game.HouseScreen == 95) and not vars.AusterityMode then
		local id = Game:GetCurrentHouse()
		local stat = t.Item:T().EquipStat

		if (stat >= 12 and math.random() < 0.3 or stat == 19) and id <= 110 then
			-- reset item
			t.Item.Bonus = 0
			t.Item.BonusStrength = 0
			t.Item.Bonus2 = 0
			t.Item.Charges = 0
			t.Item.MaxCharges = 0

			local lootTable = {
				{id = 1061, weight = 7},
				{id = 1062, weight = 7},
				{id = 1063, weight = 15},
				{id = 1064, weight = 2},
				{id = 1065, weight = 5},
				{id = 1066, weight = 7},
				{id = 1067, weight = 3},
				{id = 1070, weight = 15},
			}

			local gold = Party.Gold
			local successChance = math.min((gold / 20000000)^0.7, 1)
			if math.random() < successChance then
				-- SUCCESS: roll from loot table

				local totalWeight = 0
				for i = 1, #lootTable do
					totalWeight = totalWeight + lootTable[i].weight
				end

				local roll = math.random() * totalWeight
				local cumulative = 0

				for i = 1, #lootTable do
					cumulative = cumulative + lootTable[i].weight
					if roll <= cumulative then
						t.Item.Number = lootTable[i].id
						return
					end
				end
			end

			-- fallback: reagent
			local partyLevel = getPartyLevel(4)
			local extraTier = 0

			local r = math.random()
			if r < 0.05 then
				extraTier = 2
			elseif r < 0.30 then
				extraTier = 1
			end

			SetGemTier(t.Item, GemDropTier(partyLevel, function(l)
				return math.floor(l / 25) + extraTier + 1
			end))
			return
		end
	end
	
	if IsEnchantableItem(t.Item) or reagentList[t.Item.Number] then
		t.Handled=true
		local it=t.Item
		--reset enchants
		it.BonusExpireTime=0
		it.Bonus=0
		it.Bonus2=0
		it.BonusStrength=0
		it.Charges=0
		it.MaxCharges=0
		local isShop=Game.HouseScreen==2 or Game.HouseScreen==95
		local dropLevel
		if isShop then
			dropLevel=getTotalLevel()*SHOP_LEVEL_SHARE
			if MawShopRenewBoost then	--Austerity shop renew (refreshItems)
				dropLevel=dropLevel*MawShopRenewBoost
			end
		else
			dropLevel=drop.monsterLevel or MawMapDropLevel()
		end

		--modify reagents
		local itmod=3
		if vars.AusterityMode then
			itmod=8
		end
		if reagentList[it.Number] then
			it.Bonus=round(math.min(dropLevel, getTotalLevel())/itmod)
			return
		end

		--difficulty settings
		difficultyExtraPower=GetDifficultyExtraPower()
		SetStoredDropLevel(it, dropLevel)
		
		--enchant tier and charges both read dropLevel: one item, one level
		local partyLevel1=GetTier(dropLevel)+GetEnchantTierBonus()
		--adjust loot Strength
		local ps1=t.Strength

		local lootTier=ps1+partyLevel1
		if drop.boss then
			lootTier=lootTier+1
		end
		if drop.omnipotent then
			lootTier=lootTier+1
		end
		if dropLevel%TIER_LEVELS/TIER_LEVELS > math.random() then
			lootTier=lootTier+1
		end
		--one roll walks the normalised band widths, best first
		local bands, bandTotal=GetEnchantBands(lootTier)
		if isShop and MawShopRenewBoost then	--Austerity shop renew: Uncommon..Epic odds x boost
			bands, bandTotal=BoostEnchantBands(bands, MawShopRenewBoost)
		end
		local roll=math.random()
		if drop.boss then
			roll=roll/BOSS_ROLL_DIVISOR --this makes higher tier bosses to always drop an epic
		end
		roll=roll*bandTotal
		local rarity=const.Rarity.Common
		local cum=0
		for r=const.Rarity.Epic, const.Rarity.Common, -1 do
			cum=cum+(bands[r] or 0)
			if roll<cum then
				rarity=r
				break
			end
		end
		--Austerity drops legendaries too once the party (total level) is past
		--AUSTERITY_LEGENDARY_LEVEL; Celestial stays off there unless AUSTERITY_CELESTIAL_DROPS
		local noLegendary=isShop or (vars.AusterityMode and getTotalLevel()<=AUSTERITY_LEGENDARY_LEVEL)
		local noCelestial=vars.AusterityMode and not AUSTERITY_CELESTIAL_DROPS
		if rarity==const.Rarity.Epic then
			rarity=RollItemRarity(lootTier, drop.boss, noLegendary, drop.multiplier, isShop, noCelestial)
		end
		if drop.omnipotent then
			rarity=const.Rarity.Celestial
		end

		--charges: every drop rolls here, the rarity decides the range
		it.MaxCharges=rollTierCharges(MawCore.ItemLevel.PowerFor(dropLevel), rarity)

		if rarity>=const.Rarity.Uncommon then
			it.Bonus=RollEnchantType(it)
			it.BonusStrength=rollEnchantStrength(lootTier, rarity)
			if math.random(1,10)==10 then
				it.Bonus=math.random(17,24)
				local skill=it:T().Skill
				if (skill==10 or skill==11) and it.Bonus==23 then
					it.Bonus=22
				elseif (skill<=7 and skill>0) and it.Bonus==24 then
					it.Bonus=22
				end
			end
		end
		--apply enchant2
		if rarity>=const.Rarity.Rare then
			local enc2Strength=rollEnchantStrength(lootTier, rarity)
			--bonus type
			SetEnc2(it,RollEnchantType(it, it.Bonus),enc2Strength)
			--[[ no skill bonuses
			if math.random(1,10)==10 then
				it.Charges=math.random(17,24)*1000
				it.Charges=it.Charges+round(rollEnchantStrength(lootTier)^0.5)
			end
			]]
		end
		--make it standard bonus if no standard bonus
		if it.Bonus==0 then
			it.Bonus,it.BonusStrength=GetEnc2(it)
			it.Charges=0
		end
				
		if rarity==const.Rarity.Ancient then
			SetAncientTier(it,1)
		end
		--apply special enchant: only a boss drop reaches the top-tier-only band
		if rarity>=const.Rarity.Epic then
			local c=Game.ItemsTxt[it.Number].EquipStat
			if c<12 then
				local power=math.max(math.min(ps1, drop.boss and 6 or 5), 3)
				local totB2=itemStrength[power][c]
				local roll=math.random(1,totB2)
				local tot=0
				for i=0,Game.SpcItemsTxt.High do
					if table.find(enchants[power], Game.SpcItemsTxt[i].Lvl) then
						tot=tot+Game.SpcItemsTxt[i].ChanceForSlot[c]
						if roll<=tot then
							it.Bonus2=i+1
							goto continue
						end
					end
				end
			end			
		end
		
		::continue::
		
		
		--primordial item, and the celestial that carries its grade: the special
		--enchant is the one the epic roll above already gave them
		if rarity==const.Rarity.Primordial or rarity==const.Rarity.Celestial then
			SetAncientTier(it,2)
		end

		if rarity>=const.Rarity.Legendary then
			vars.legendaryAffixDropped=vars.legendaryAffixDropped or {}
			for i = 1, LEGENDARY_AFFIX_COUNT do
				vars.legendaryAffixDropped[i] = vars.legendaryAffixDropped[i] or 0
			end
			legendaryAffix=get_affix(vars.legendaryAffixDropped)
			vars.legendaryAffixDropped[legendaryAffix]=vars.legendaryAffixDropped[legendaryAffix]+1
			SetLegendaryAffix(it,legendaryAffix+LEGENDARY_AFFIX_BASE)
			--adjust bonus 2 if enchant damage legendary
			if GetLegendaryAffix(it)==19 then
				if it.Bonus2==40 then
					it.Bonus2=39
				elseif it.Bonus2==41 then
					it.Bonus2=46
				end
			end
		end
		--celestial
		if rarity==const.Rarity.Celestial then
			SetCelestialItem(it,true)
		end
		--nerf to skills
		if it.Bonus>=17 and it.Bonus<=24 then
			it.BonusStrength=MawCore.Formulas.skillEnchantPower(it.BonusStrength)
		end
		-- buff to 2h weapons enchants
		local mult=slotMult[it:T().EquipStat]
		if mult then
			it.BonusStrength=math.ceil(it.BonusStrength*mult)
			local enc2Type,enc2Power=GetEnc2(it)
			enc2Power=math.min(enc2Power*mult,ENC2_MAX_STRENGTH)
			SetEnc2(it,enc2Type,enc2Power)
		end
		--check if int/pers or might/accuracy item to change special enchant
		local melee=0
		local caster=0
		if it.Bonus2==39 or it.Bonus2==40 or it.Bonus2==41 or it.Bonus2==46 then
			if it.Bonus==1 or it.Bonus==5 then
				melee=melee+1
			elseif it.Bonus==2 or it.Bonus==3 then
				caster=caster+1
			end
			local bonus=GetEnc2Type(it)
			if bonus==1 or bonus==5 then
				melee=melee+1
			elseif bonus==2 or bonus==3 then
				caster=caster+1
			end
			if melee>caster then
				if it.Bonus2==39 then
					it.Bonus2=46
				elseif it.Bonus2==40 then
					it.Bonus2=41
				end
			elseif caster>melee then
				if it.Bonus2==46 then
					it.Bonus2=39
				elseif it.Bonus2==41 then
					it.Bonus2=40
				end
			end
		end
		local syncType,syncPower=GetEnc2(it)
		if math.abs(syncPower-it.BonusStrength)<=1 then
			SetEnc2(it,syncType,it.BonusStrength)
		end
		
		it.MaxCharges=math.min(GetItemChargesCap(it), it.MaxCharges)
		
		--reduce chances for resistances
		if GetItemEquipStat(it)~=10 and it.Bonus>=11 and it.Bonus<=16 then
			it.Bonus=math.random(1,10)
		end
		local resType=GetEnc2Type(it)
		if resType>=11 and resType<=16 then
			SetEnc2Type(it,math.random(1,10))
		end

		--can't roll same enchant
		local bonus2=GetEnc2Type(it)
		if it.Bonus>0 and it.Bonus<=16 and it.Bonus==bonus2 then
			local low,high=1,10
			if it.Bonus>=11 then
				low,high=11,16
			end
			repeat
				it.Bonus=math.random(low,high)
			until it.Bonus~=bonus2
		end
		
		local itemPower=1
		if it.Bonus>0 then
			itemPower=itemPower+1
		end
		if it.Bonus2>0 then
			itemPower=itemPower+1
		end
		if HasEnc2(it) then
			itemPower=itemPower+1
		end
		--rarest first, same order as the loot filter above
		if IsCelestialItem(it) then
			itemPower=8
		elseif HasLegendaryAffix(it) then
			itemPower=7
		elseif IsPrimordialItem(it) then
			itemPower=6
		elseif IsAncientItem(it) then
			itemPower=5
		end
		
		vars.MAWSETTINGS=vars.MAWSETTINGS or {}
		vars.MAWSETTINGS.lootFilter=vars.MAWSETTINGS.lootFilter or "OFF"
		
		local filter=vars.MAWSETTINGS.lootFilter

		local tierList={"Common", "Uncom.", "Rare", "Epic", "Ancient", "Primordial", "Legendary", [0]="OFF"}
		local filterPower=table.find(tierList, filter)
		local itemID=it.Number
		if itemPower<=filterPower then
			if lootFromMonster then
				lootFromMonster=false
				local itemGold=getItemValue(it, true)
				it.Number=0
				RunNextTick(function()
					goldGained=Party.Gold-goldBeforeLoot
					Party.Gold=Party.Gold+itemGold
					Game.ShowStatusText("You found " .. itemGold+goldGained .. " gold! (" .. tierList[itemPower] .. " " .. Game.ItemsTxt[itemID].NotIdentifiedName .. " filtered)")
				end)
			end
		end
		if IsCelestialItem(it) then
			return
		end
	end
end

-- Function to get an affix based on the pity system
function get_affix(counts)
    local v = {}
    local total = 0
	local N=#counts
    -- Calculate the weight for each affix
    for i = 1, N do
        v[i] = 1 / (N * (counts[i] + 1))
        total = total + v[i]
    end

    -- Compute cumulative probabilities
    local cumulative = {}
    local cum_sum = 0
    for i = 1, N do
        cum_sum = cum_sum + v[i] / total
        cumulative[i] = cum_sum
    end

    -- Generate a random number between 0 and 1
    local r = math.random()

    -- Find and return the affix corresponding to the random number
    for i = 1, N do
        if r <= cumulative[i] then
            return i
        end
    end

    -- Fallback in case of rounding errors
    return N
end

--items stats multiplier:
slotMult={2,1.25,1.5,1,1.25,1,1,1.25,1.25,0.75,1,[0]=1	}

----------------------
--weapon rework
----------------------
halberdItems={46,47,48,49,50,507,838,839,840,1638,1639,1640}

function events.GameInitialized2()
	--converts halberds
	for i=1,#halberdItems do
		Game.ItemsTxt[halberdItems[i]].EquipStat=1
	end
--Weapon upscaler 
    for i = 1, 2199 do
		if (i>=1 and i<=83) or (i>=803 and i<=865) or (i>=1603 and i<=1665) then
			
			local goalDamage=WEAPON_BASE_DICE_DAMAGE
			local flatDamage=weaponTierFlat(MawCore.ItemLevel.LadderTier(i))
			if not (Game.ItemsTxt[i].NotIdentifiedName == "Two-Handed Axe" or Game.ItemsTxt[i].NotIdentifiedName == "Two-Handed Sword" or Game.ItemsTxt[i].NotIdentifiedName == "Halberd" or Game.ItemsTxt[i].Skill==0) then
				goalDamage=goalDamage/2
				flatDamage=flatDamage/2
			end
			if Game.ItemsTxt[i].Mod1DiceCount>0 then
				Game.ItemsTxt[i].Mod1DiceSides=math.ceil(goalDamage*2/Game.ItemsTxt[i].Mod1DiceCount)
			end
			Game.ItemsTxt[i].Mod2=round(flatDamage)

		elseif Game.ItemsTxt[i].Skill==8 then
			--increase shield value
			Game.ItemsTxt[i].Mod2=Game.ItemsTxt[i].Mod2*2+Game.ItemsTxt[i].Mod1DiceCount  
		end
	end
end

--change tooltip
function events.GameInitialized2()
	--menu stats
	if ColouredStats==true then
		Game.GlobalTxt[144]=StrColor(255,0,0,Game.GlobalTxt[144])
		Game.GlobalTxt[116]=StrColor(255,128,0,Game.GlobalTxt[116])
		Game.GlobalTxt[163]=StrColor(0,127,255,Game.GlobalTxt[163])
		Game.GlobalTxt[75]=StrColor(0,255,0,Game.GlobalTxt[75])
		Game.GlobalTxt[1]=StrColor(255,255,0,Game.GlobalTxt[1])
		Game.GlobalTxt[211]=StrColor(127,0,255,Game.GlobalTxt[211])
		Game.GlobalTxt[136]=StrColor(255,255,255,Game.GlobalTxt[136])
		Game.GlobalTxt[108]=StrColor(0,255,0,Game.GlobalTxt[108])
		Game.GlobalTxt[212]=StrColor(0,100,255,Game.GlobalTxt[212])
		Game.GlobalTxt[12]=StrColor(230,204,128,Game.GlobalTxt[12])
	end
end

-----------------------------
---IMMUNITY REWORK
-----------------------------
function events.DoBadThingToPlayer(t)
    local protectionMessages = {
        [18] = { [9] = "disease", [10] = "disease", [11] = "disease", [1] = "curse" },
        [19] = { [5] = "insanity", [22] = "spell drain" },
        [20] = { [12] = "paralysis", [23] = "fear" },
        [21] = { [6] = "poison", [7] = "poison", [8] = "poison", [2] = "weakness" },
        [22] = { [3] = "sleep", [13] = "unconscious" },
        [23] = { [15] = "stone", [21] = "premature ageing" },
        [25] = { [14] = "death", [16] = "eradication" },
    }

    for it in t.Player:EnumActiveItems() do
        if protectionMessages[it.Bonus2] and protectionMessages[it.Bonus2][t.Thing] then
            t.Allow = false
            local protectionType = protectionMessages[it.Bonus2][t.Thing]
            Game.ShowStatusText(string.format("Enchantment protects %s from %s", t.Player.Name, protectionType))
        end
    end
end
function events.GameInitialized2()
--new tooltips
	Game.SpcItemsTxt[2].BonusStat="Explosive Impact!"
	Game.SpcItemsTxt[17].BonusStat="Disease and Curse Immunity"
	Game.SpcItemsTxt[18].BonusStat="Insanity and SP drain Immunity"
	Game.SpcItemsTxt[19].BonusStat="Paralysis and fear Immunity"
	Game.SpcItemsTxt[20].BonusStat="Poison and weakness Immunity"
	Game.SpcItemsTxt[21].BonusStat="Sleep and Unconscious Immunity"
	Game.SpcItemsTxt[22].BonusStat="Stone and premature ageing Immunity"
	Game.SpcItemsTxt[24].BonusStat="Death and Eradication Immunity"
	Game.SpcItemsTxt[35].BonusStat="Reduces Physical damage taken by 15%"
	Game.SpcItemsTxt[15].BonusStat="Leech 10% of physical and magical damage"
	Game.SpcItemsTxt[40].BonusStat="Leech 10% of physical damage, increases attack speed"
	Game.SpcItemsTxt[39].BonusStat="Leech 10% of magical damage, increases cast speed (does not stack)"
end
--------------------
--STATUS REWORK (needs to stay after status immunity)
--------------------

function events.LoadMap(wasInGame)
	function events.DoBadThingToPlayer(t)
		if (t.Thing==6 or t.Thing==7 or t.Thing==8) and t.Allow then
			if vars.poisonTime[t.PlayerIndex]==nil or vars.poisonTime[t.PlayerIndex]==0 then
				vars.poisonTime[t.PlayerIndex]=25
			else
				vars.poisonTime[t.PlayerIndex]=math.min(vars.poisonTime[t.PlayerIndex]+5,50)
			end
		end
	end
end
--carnage fix tooltip
function events.GameInitialized2()
	Game.SpcItemsTxt[2].BonusStat="Explosive Impact!"
end


function poisonTimer() 
	vars.poisonTime=vars.poisonTime or {}
	local mult=Game.BolsterAmount/100
	if vars.insanityMode then
		mult=mult*2
	end
	if Party.High==0 then
		mult=mult/2
	end
	for i = 0, Party.High do
		if Party[i].HP>=1 then
			if Party[i].Poison3>0 then
				if vars.poisonTime[i]==nil or vars.poisonTime[i]==0 then
					vars.poisonTime[i]=20
				end
				if vars.poisonTime[i]>0 then
					vars.poisonTime[i]=vars.poisonTime[i]-1
				end
				if vars.poisonTime[i]==0 then			
					Party[i].Poison3=0
					Game.ShowStatusText(string.format("%s's poison effect expired",Party[i].Name))
				else
					Party[i].HP=math.max(Party[i].HP-math.ceil(Party[i]:GetFullHP()*0.01)*mult,1)
				end 
			elseif Party[i].Poison2>0 then
				if vars.poisonTime[i]==nil or vars.poisonTime[i]==0 then
					vars.poisonTime[i]=20
				end
				if vars.poisonTime[i]>0 then
					vars.poisonTime[i]=vars.poisonTime[i]-1
				end
				if vars.poisonTime[i]==0 then			
					Party[i].Poison2=0
					Game.ShowStatusText(string.format("%s's poison effect expired",Party[i].Name))
				else
					Party[i].HP=math.max(Party[i].HP-math.ceil(Party[i]:GetFullHP()*0.005)*mult,1)
				end 
			elseif Party[i].Poison1>0 then
				if vars.poisonTime[i]==nil or vars.poisonTime[i]==0 then
					vars.poisonTime[i]=20
				end
				if vars.poisonTime[i]>0 then
					vars.poisonTime[i]=vars.poisonTime[i]-1
				end
				if vars.poisonTime[i]==0 then			
					Party[i].Poison1=0
					Game.ShowStatusText(string.format("%s's poison effect expired",Party[i].Name))
				else
					Party[i].HP=math.max(Party[i].HP-math.ceil(Party[i]:GetFullHP()*0.0025)*mult,1)
				end 
			else 
				vars.poisonTime[i]=0
			end
		end
	end
end
------------------------------------------
--TOOLTIPS--
------------------------------------------
legendaryEffects={
	[11]="Killing a monster with a single-target attack halves the recovery time",
	[12]="Might and accuracy enchantments give 40% bonus to intellect and personality. Intellect and personality enchantments give 40% bonus to might and accuracy",
	[13]="Immunity to all status effects from monsters",
	[14]="Crit chance increased by 10% and crit chance over 100% increases total damage",
	[15]="Divine protection (instead of dying you go back to 25% HP, once every 5 minutes)",
	
	[16]="Increase the effect of resistances base enchants by 50%",
	
	[17]="Your hits deal 2% of current monster HP as physical damage (1% for AoE, multi-hit spells and arrows).\nDamage is increased by weapon base attack speed or Ascensions for spells.",
	[18]="Reduce all damage taken by 10%",
	[19]="Increases damage from weapon enchants by 50%",
	[20]="Meditation restores 1% more mana for each 1% of your mana reserved by buffs",
	[21]="Increase melee damage by 5% for each enemy in the nearbies",
	[22]="Reduces damage by 3% for each enemy in the nearbies",
	[23]="Successfully covering an ally restores 3% of your HP",
	[24]="Killing a Monster Restores 10% of Health and 5% of Mana",
	[25]="Increases Ascension Skill level by 10",
	[26]="Your weapon enchants can deal critical damage",
	
	[27]="Leech overhealing heals the most injured party member instead",
	[28]="AC gained from armors is doubled",
	[29]="Each attack makes the monster take 1% more damage of any kind, stacking until it dies",
	[30]="Threshold HP to determine death/eradication depends on SP multiplied by mana shield efficiency instead, if higher",
	[31]="Leech also restores Mana, but its effect is halved",
	[32]="Buffs reserve Hit Points instead of Mana and Hit Point coefficient is used instead.\nEnlightenment bonus still apply.",
	[33]="Increase Melee weapon skill by 10",
	[34]="Overhealing refunds mana",
	[35]="Overhealing reduces recovery time equal to half overhealing amount",
	[36]="Your weapon enchants deal physical damage instead",
}

--Roll ids run 1..LEGENDARY_AFFIX_COUNT and store as id+LEGENDARY_AFFIX_BASE.
--Derived from the keys rather than `#legendaryEffects`: that table starts at
--11, so its length only answers correctly because Lua happens to give it an
--array part -- add or remove affixes and it can silently stop matching.
LEGENDARY_AFFIX_COUNT = 0
for id in pairs(legendaryEffects) do
	LEGENDARY_AFFIX_COUNT = math.max(LEGENDARY_AFFIX_COUNT, id - LEGENDARY_AFFIX_BASE)
end

function events.GameInitialized2()
	local F=MawCore.Formulas
	legendaryEffects[24]=string.format(
		"Killing a Monster restores %s%% of Health and %s%% of Mana, counted on the pool left after buffs reserve theirs",
		F.legendary24Health*100, F.legendary24Mana*100)
	legendaryEffects[29]=string.format(
		"Each attack makes the monster take %s%% more damage of any kind, stacking until it dies",
		F.legendary29DamageTaken)
end

function updateCelestialItem(it,pl)
	if IsCelestialItem(it) then
		if not pl then
			local id=Game.CurrentPlayer
			if id<0 or id>Party.High then
				id=0
			end
			pl=Party[id]
		end
		local equipStat=GetItemEquipStat(it)
		local slotMult=slotMult[equipStat] or 1
		local lvl=pl.LevelBase
		local lvl2=getTotalLevel()
		if lvl>lvl2*1.2 then
			lvl=lvl2*1.2
		end
		local tier=lvl/11+5
		if vars.madnessMode then
			tier=math.min(lvl,MawCore.ItemLevel.LEVEL_CAP)/11+5
		end
		local mult=1
		if IsPrimordialItem(it) then
			mult=PRIMORDIAL_ENCHANT_MULT
		end
		local strength=math.round(applyDifficulty(encStrUp(tier))*mult*slotMult)
		if it.Bonus>0 and it.BonusStrength>0 then
			it.BonusStrength=strength
			if it.Bonus>=17 then
				it.BonusStrength=math.round(it.BonusStrength/10)
			end
		end
		if HasEnc2(it) then
			local enc2Strength=math.min(strength,ENC2_MAX_STRENGTH)
			if GetEnc2Type(it)>=17 then
				enc2Strength=math.round(enc2Strength/10)
			end
			SetEnc2Strength(it,enc2Strength)
		end
		it.MaxCharges=GetPrimordialCharges(lvl)
	end
end

extraDescription=false
local altHeld=false
function UpdateExtraDescription()
	local settings=vars and vars.MAWSETTINGS
	local always=settings~=nil and settings.extraItemTooltip=="ON"
	extraDescription=altHeld~=always
end
function events.KeyDown(t)
	if t.Alt then
		altHeld=true
	end
end
function events.KeyUp(t)
	if t.Alt then
		altHeld=false
	end
end

--colours
function events.GameInitialized2()
	itemStatName = {}
	itemStatName[1] = StrColor(255, 0, 0, "Might")
	itemStatName[2] = StrColor(255, 128, 0, "Intellect")
	itemStatName[3] = StrColor(0, 127, 255, "Personality")
	itemStatName[4] = StrColor(0, 255, 0, "Endurance")
	itemStatName[5] = StrColor(255, 255, 0, "Accuracy")
	itemStatName[6] = StrColor(127, 0, 255, "Speed")
	itemStatName[7] = StrColor(255, 255, 255, "Luck")
	itemStatName[8] = StrColor(0, 255, 0, "Hit Points")
	itemStatName[9] = StrColor(0, 100, 255, "Spell Points")
	itemStatName[10] = StrColor(230, 204, 128, "Armor Class")
	itemStatName[11] = StrColor(255, 70, 70, "Fire Resistance")
	itemStatName[12] = StrColor(173, 216, 230, "Air Resistance")
	itemStatName[13] = StrColor(100, 180, 255, "Water Resistance")
	itemStatName[14] = StrColor(153, 76, 0, "Earth Resistance")
	itemStatName[15] = StrColor(200, 200, 255, "Mind Resistance")
	itemStatName[16] = StrColor(255, 192, 203, "Body Resistance")
	itemStatName[17] = StrColor(255,255,153, "Alchemy skill")
	itemStatName[18] = StrColor(255,255,153, "Repair skill")
	itemStatName[19] = StrColor(255,255,153, "Disarm skill")
	itemStatName[20] = StrColor(255,255,153, "ID Item skill")
	itemStatName[21] = StrColor(255,255,153, "ID Monster skill")
	itemStatName[22] = StrColor(255,255,153, "Armsmaster skill")
	itemStatName[23] = StrColor(255,255,153, "Armsmaster skill")
	itemStatName[24] = StrColor(255,255,153, "Unarmed skill")
	itemStatName[25] = StrColor(255,255,153, "Great might")
	
	baseStatName={
		[1]="Might",
		[2]="Intellect",
		[3]="Personality",
		[4]="Endurance",
		[5]="Accuracy",
		[6]="Speed",
		[7]="Luck",
		[8]="Hit Points",
		[9]="Spell Points",
		[10]="Armor Class",
		[11]="Fire Resistance",
		[12]="Air Resistance",
		[13]="Water Resistance",
		[14]="Earth Resistance",
		[15]="Mind Resistance",
		[16]="Body Resistance",
		[17]="Alchemy skill",
		[18]="Repair skill",
		[19]="Disarm skill",
		[20]="ID Item skill",
		[21]="ID Monster skill",
		[22]="Armsmaster skill",
		[23]="Armsmaster skill",
		[24]="Unarmed skill",
	}
	Game.StdItemsTxt[22].NameAdd=Game.StdItemsTxt[21].NameAdd

end

--fix to enchant2 not applying correctly if same bonus is on the item
--fix to special enchants
--VANILLA ENCHANTS, used to check if there is any difference to compute
bonusEffectsBase = {
    [1] = { bonusType = 1, bonusRange = {11, 16}, statModifier = 10 },
    [2] = { bonusType = 2, bonusRange = {1, 7}, statModifier = 10 },
    [39] = { bonusType = 39, bonusValues = {2, 3}, statModifier = 0 },
    [42] = { bonusType = 42, bonusRange = {1, 16}, statModifier = 1 },
    [43] = { bonusType = 43, bonusValues = {4, 8, 10}, statModifier = 10 },
    [44] = { bonusType = 44, bonusValues = {8}, statModifier = 10 },
    [45] = { bonusType = 45, bonusValues = {5, 6}, statModifier = 5 },
    [46] = { bonusType = 46, bonusValues = {1}, statModifier = 25 },
    [47] = { bonusType = 47, bonusValues = {9}, statModifier = 10 },
    [48] = { bonusType = 48, bonusValues = {4, 10}, statModifier = {15, 5} },
    [49] = { bonusType = 49, bonusValues = {2, 7}, statModifier = 10 },
    [50] = { bonusType = 50, bonusValues = {11}, statModifier = 30 },
    [51] = { bonusType = 51, bonusValues = {2, 6, 9}, statModifier = 10 },
    [52] = { bonusType = 52, bonusValues = {4, 5}, statModifier = 10 },
    [53] = { bonusType = 53, bonusValues = {1, 3}, statModifier = 10 },
    [54] = { bonusType = 54, bonusValues = {4}, statModifier = 15 },
    [55] = { bonusType = 55, bonusValues = {7}, statModifier = 15 },
    [56] = { bonusType = 56, bonusValues = {1, 4}, statModifier = 5 },
    [57] = { bonusType = 57, bonusValues = {2, 3}, statModifier = 5 },
    [74] = { bonusType = 53, bonusValues = {3, 5}, statModifier = 0 },
    [75] = { bonusType = 53, bonusValues = {1, 2}, statModifier = 0 },
    [76] = { bonusType = 53, bonusValues = {2, 5}, statModifier = 0 },
    [77] = { bonusType = 53, bonusValues = {1, 2, 3}, statModifier = 0 },
    [78] = { bonusType = 53, bonusRange = {11, 14}, statModifier = 0 },
    [79] = { bonusType = 53, bonusValues = {15, 16}, statModifier = 0 },
    [80] = { bonusType = 53, bonusRange = {1, 16}, statModifier = 0 },
}

--MODIFY THIS TO CHANGE ACTUAL VALUES
bonusEffects = {
    [1] = { bonusType = 1, bonusRange = {11, 16}, statModifier = 10 },
    [2] = { bonusType = 2, bonusRange = {1, 7}, statModifier = 8 },
    [39] = { bonusType = 39, bonusValues = {2, 3}, statModifier = 25 },
    [42] = { bonusType = 42, bonusRange = {1, 16}, statModifier = 3 },
    [43] = { bonusType = 43, bonusValues = {4, 8, 10}, statModifier = 10 },
    [44] = { bonusType = 44, bonusValues = {8}, statModifier = 10 },
    [45] = { bonusType = 45, bonusValues = {5, 6}, statModifier	 = 10 },
    [46] = { bonusType = 46, bonusValues = {1}, statModifier = 25 },
    [47] = { bonusType = 47, bonusValues = {9}, statModifier = 10 },
    [48] = { bonusType = 48, bonusValues = {4, 10}, statModifier = {15, 5} },
    [49] = { bonusType = 49, bonusValues = {2, 7}, statModifier = 10 },
    [50] = { bonusType = 50, bonusValues = {11}, statModifier = 30 },
    [51] = { bonusType = 51, bonusValues = {2, 6, 9}, statModifier = 10 },
    [52] = { bonusType = 52, bonusValues = {4, 5}, statModifier = 10 },
    [53] = { bonusType = 53, bonusValues = {1, 3}, statModifier = 20 },
    [54] = { bonusType = 54, bonusValues = {4}, statModifier = 15 },
    [55] = { bonusType = 55, bonusValues = {7}, statModifier = 15 },
    [56] = { bonusType = 56, bonusValues = {1, 4}, statModifier = 10 },
    [57] = { bonusType = 57, bonusValues = {2, 3}, statModifier = 15 },
    [74] = { bonusType = 53, bonusValues = {3, 5}, statModifier = 20 },
    [75] = { bonusType = 53, bonusValues = {1, 2}, statModifier = 20 },
    [76] = { bonusType = 53, bonusValues = {2, 5}, statModifier = 20 },
    [77] = { bonusType = 53, bonusValues = {1, 2, 3}, statModifier = 15 },
    [78] = { bonusType = 53, bonusRange = {11, 14}, statModifier = 20 },
    [79] = { bonusType = 53, bonusValues = {15, 16}, statModifier = 20 },
    [80] = { bonusType = 53, bonusRange = {1, 16}, statModifier = 5 },
}

function SpellEnchantShareText(pl)
	local spell=pl.AttackSpell==0 and pl.QuickSpell or pl.AttackSpell
	if MawCore.Formulas.austerity() or not (spellPowers[spell] and spellPowers[spell].coefBase) then
		return ""
	end
	return string.format(" (%g%% with %s)", round(GetSpellEnchantMult(spell, 0)*100), Game.SpellsTxt[spell].Name)
end

--create dictionary with description list
function checktext(MaxCharges,bonus2,it)
	--[[if MaxCharges <= 20 then
	if vars.insanityMode then
		MaxCharges=math.ceil(MaxCharges*4/3)
	end
	]]
	mult=MawCore.Formulas.chargesStatMult(MaxCharges)
	--else
	--	mult=2+2*(MaxCharges-20)/20
	--end
	--bow tooltip
	local weaponType="Melee"
	if it:T().EquipStat==2 then
		weaponType="Bow"
	end

	--damage enchants read the shared range (same numbers the damage roll uses)
	local plId=Game.CurrentPlayer
	if plId<0 or plId>Party.High then
		plId=0
	end
	local legDmgMult=GetLegendary19Mult(Party[plId])
	local function enchRangeText(id)
		local lo, hi=enchantDamageRange(it, id)
		lo, hi=lo*legDmgMult, hi*legDmgMult
		if math.floor(lo)==math.floor(hi) then
			return tostring(math.floor(lo))
		end
		return math.floor(lo) .. "-" .. math.floor(hi)
	end
	local spellShareText=SpellEnchantShareText(Party[plId])
	local function enchDmgText(id, kind)
		return "Adds " .. enchRangeText(id) .. " points of " .. kind .. " damage" .. spellShareText .. "."
	end

	bonus2txt={
		[1] =  " +" .. math.floor(bonusEffects[1].statModifier * mult) .. " to all Resistances.",
		[2] = " +" .. math.floor(bonusEffects[2].statModifier * mult) .. " to all Seven Statistics.",
		[3] = "Explosive Impact! (full damage to a single target, split among more targets, at least " .. string.format("%g", MawCore.Formulas.carnageDamageMult*GetDensityAoeMult()*100) .. "% each)",
		[4] = enchDmgText(4, "Cold"),
		[5] = enchDmgText(5, "Cold"),
		[6] = enchDmgText(6, "Cold"),
		[7] = enchDmgText(7, "Electrical"),
		[8] = enchDmgText(8, "Electrical"),
		[9] = enchDmgText(9, "Electrical"),
		[10] = enchDmgText(10, "Fire"),
		[11] = enchDmgText(11, "Fire"),
		[12] = enchDmgText(12, "Fire"),
		[13] = enchDmgText(13, "Body"),
		[14] = enchDmgText(14, "Body"),
		[15] = enchDmgText(15, "Body"),
		--spell enchants
		[26] = "Air Magic Skill +" .. MawCore.Formulas.chargesSchoolSkill(MaxCharges),
		[27] = "Body Magic Skill +" .. MawCore.Formulas.chargesSchoolSkill(MaxCharges),
		[28] = "Dark Magic Skill +" .. MawCore.Formulas.chargesSchoolSkill(MaxCharges),
		[29] = "Earth Magic Skill +" .. MawCore.Formulas.chargesSchoolSkill(MaxCharges),
		[30] = "Fire Magic Skill +" .. MawCore.Formulas.chargesSchoolSkill(MaxCharges),
		[31] = "Light Magic Skill +" .. MawCore.Formulas.chargesSchoolSkill(MaxCharges),
		[32] = "Mind Magic Skill +" .. MawCore.Formulas.chargesSchoolSkill(MaxCharges),
		[33] = "Spirit Magic Skill +" .. MawCore.Formulas.chargesSchoolSkill(MaxCharges),
		[34] = "Water Magic Skill +" .. MawCore.Formulas.chargesSchoolSkill(MaxCharges),
		--stats enchants
		[38] = "Meditation Skill +" .. MawCore.Formulas.chargesMeditationSkill(MaxCharges),
		[39] = "Adds " .. enchRangeText(39) .. " to spell damage" .. spellShareText .. " and +" .. math.floor(bonusEffects[46].statModifier * mult).. " Intellect and personality.",
		[40] = "Leech 10% of magical damage, increases cast speed (does not stack).",
		[42] = " +" .. math.floor(bonusEffects[42].statModifier * mult) .. " to Seven Stats, HP, SP, Armor, Resistances.",
		[43] = " +" .. math.floor(bonusEffects[43].statModifier * mult) .. " to Endurance, Armor, Hit points.",
		[44] = " +" .. math.floor(bonusEffects[44].statModifier * mult) .. " Hit points and Regenerate Hit points over time.",
		[45] = " +" .. math.floor(bonusEffects[45].statModifier * mult) .. " Speed and Accuracy.",
		[46] = "Adds " .. enchRangeText(46) .. " points of Fire damage to " .. weaponType .. " attacks and +" .. math.floor(bonusEffects[46].statModifier * mult).. " Might.",
		[47] = " +" .. math.floor(bonusEffects[47].statModifier * mult) .. " Spell points and Meditation Skill +" .. MawCore.Formulas.chargesMeditationSkill(MaxCharges),
		[48] = " +" .. math.floor(bonusEffects[48].statModifier[1] * mult) .. " Endurance and" .. " +" .. math.floor(bonusEffects[48].statModifier[2] * mult).. " Armor.",
		[49] = " +" .. math.floor(bonusEffects[49].statModifier * mult) .. " Intellect and Luck.",
		[50] = " +" .. math.floor(bonusEffects[50].statModifier * mult) .. " Fire Resistance and Regenerate Hit points over time.",
		[51] = " +" .. math.floor(bonusEffects[51].statModifier * mult) .. " Spell points, Speed, Intellect.",
		[52] = " +" .. math.floor(bonusEffects[52].statModifier * mult) .. " Endurance and Accuracy.",
		[53] = " +" .. math.floor(bonusEffects[53].statModifier * mult) .. " Might and Personality.",
		[54] = " +" .. math.floor(bonusEffects[54].statModifier * mult) .. " Endurance and Regenerate Hit points over time.",
		[55] = " +" .. math.floor(bonusEffects[55].statModifier * mult) .. " Luck and Meditation Skill +" .. MawCore.Formulas.chargesMeditationSkill(MaxCharges),
		[56] = " +" .. math.floor(bonusEffects[56].statModifier * mult) .. " Might and Endurance.",
		[57] = " +" .. math.floor(bonusEffects[57].statModifier * mult) .. " Intellect and Personality.",
		[66] = "Regenerates Hit Points and Meditation Skill +" .. MawCore.Formulas.chargesMeditationSkill(MaxCharges),
		--hybrids enchants 
		[74] = " +" .. math.floor(bonusEffects[74].statModifier * mult) .. " Personality and Accuracy.",
		[75] = " +" .. math.floor(bonusEffects[75].statModifier * mult) .. " Intellect and Might.",
		[76] = " +" .. math.floor(bonusEffects[76].statModifier * mult) .. " Intellect and Accuracy.",
		[77] = " +" .. math.floor(bonusEffects[77].statModifier * mult) .. " Might, Intellect and Personality.",
		[78] = " +" .. math.floor(bonusEffects[78].statModifier * mult) .. " Elemental Resistances.",
		[79] = " +" .. math.floor(bonusEffects[79].statModifier * mult
			* ((MawAusterityStats and MawAusterityStats.on()) and MawAusterityStats.MIND_BODY_MULT or 1)) .. " Body and mind Resistances.",
		[80] = " +" .. math.floor(bonusEffects[80].statModifier * mult) .. " to Seven Stats, HP, SP, Armor, Resistances.",
	}

	
	return bonus2txt[bonus2]
end

--calculate price
function events.CalcItemValue(t)
	if IsEnchantableItem(t.Item) then
		--base value
		basePrice=Game.ItemsTxt[t.Item.Number].Value
		if reagentList[t.Item.Number] then
			local bonus=round(reagentList[t.Item.Number] *((t.Item.Bonus*0.75)/20+1)+t.Item.Bonus*0.75)
			t.Enchantment="Power: " .. bonus
			t.Value=bonus*10
			return
		end
		t.Value=getItemValue(t.Item)
	end
	if t.Item.Number>=971 and t.Item.Number<=979 then
		t.Value=Game.ItemsTxt[t.Item.BonusStrength].Value
	end
	--add reagents price
	if Game.HouseScreen==2 or Game.HouseScreen==95 then
		if reagentPrices[t.Item.Number] then
			t.Value=reagentPrices[t.Item.Number]
		end
	end
end

function getItemValue(it, lootFilter)
	if IsEnchantableItem(it) then
		--base value
		basePrice=Game.ItemsTxt[it.Number].Value
		--add enchant price
		bonus1=it.BonusStrength*100
		if it.Bonus==8 or it.Bonus==9 then
			bonus1=5*((2*it.BonusStrength+100)^0.5-10)*100
		elseif it.Bonus==10 then
			bonus1=bonus1*2
		elseif it.Bonus>16 and it.Bonus<=24 then
			bonus1=(bonus1/100)^2*100
		end
		
		local enc2Strength
		bonus2Type,enc2Strength=GetEnc2(it)
		bonus2=enc2Strength*100
		if bonus2Type==8 or bonus2Type==9 then
			bonus2=5*((2*bonus2+100)^0.5-10)
		elseif bonus2Type==10 then
			bonus2=bonus2*2
		end
		
		MaxCharges=it.MaxCharges
		
		mult=MaxCharges/20
		
		basePriceBonus=basePrice*mult
		--the expiry test only means something when the field IS a timer: on a
		--rarity item it holds the marker, which is far bigger than Game.Time
		if it.Bonus2>0 and it.Bonus2<=Game.SpcItemsTxt.high
				and (HasRarityData(it) or it.BonusExpireTime<Game.Time) then
			special=Game.SpcItemsTxt[it.Bonus2-1].Value
			if bonusEffects[it.Bonus2]~=nil then
				special=special*mult
			end
			if special<11 then
				basePriceBonus=basePriceBonus*special
				if special==10 then
					basePriceBonus=basePriceBonus*2.5
				end
			else
				basePriceBonus=basePriceBonus+special
			end
		end
		local value=basePrice+(basePriceBonus+bonus1+bonus2)
		if HasLegendaryAffix(it) then
			value=value*2.5
		end
		--Austerity prices buying from the item's normal value (zzzzzzMaw_ShopPrices.lua)
		if (Game.HouseScreen==2 or Game.HouseScreen==95) and not vars.AusterityMode then
			count=0
			if it.Bonus>0 then
				count=count+1
			end
			if HasEnc2(it) then
				count=count+1
			end
			if it.Bonus2>0 then
				count=count+1
			end
			--an Ancient is priced as a Primordial here, same reason it rolls at the
			--Primordial's odds: on a shelf it IS the top rarity
			if GetAncientTier(it)>0 then
				count=count+math.max(GetAncientTier(it), SHOP_ANCIENT_PRICE_TIER)
			end
			if count>0 then
				value=value^(1+count*0.08)
			end
		else
			value=value*0.4
			--Austerity: the loot filter pays what a shop pays with no Merchant
			if lootFilter and vars.AusterityMode then
				value=value^(MawShopPrices and MawShopPrices.SELL_POWER or 0.85)
			end
		end	
		if value>200000  then
			value=round(value/1000)*1000
		elseif value>50000  then
			value=round(value/500)*500	
		elseif value>1000  then
			value=round(value/100)*100
		elseif value>100 then
			value=round(value/10)*10
		end
		return value
	end
	--add reagents price
	if Game.HouseScreen==2 or Game.HouseScreen==95 then
		if reagentPrices[it.Number] then
			value=reagentPrices[it.Number]
			return value
		end
	end
end

reagentPrices={
	[1041] = 1000,
	[1042] = 2000,
	[1043] = 4000,
	[1044] = 7000,
	[1045] = 12000,
	[1046] = 20000,
	[1047] = 30000,
	[1048] = 40000,
	[1049] = 50000,
	[1050] = 60000,
	[1051] = 80000,
	[1052] = 100000,
	[1053] = 120000,
	[1054] = 140000,
	[1055] = 160000,
	[1056] = 180000,
	[1057] = 200000,
	[1058] = 230000,
	[1059] = 260000,
	[1060] = 300000,
	[1061] = 1250000,
	[1062] = 750000,
	[1063] = 325000,
	[1064] = 6668999,
	[1065] = 2000000,
	[1066] = 1000000,
	[1067] = 3000000,
	[1070] = 250000,
}
--modify weapon enchant damage

--ENCHANTS HERE
--MELEE bonuses
--{min,max} set only the roll's shape; Coeff = share of the undamped
--item-level weapon damage dealt on average (see enchantDamageRange);
--39 (spells) takes that share of GetSpellLevelDamage outside Austerity
enchantbonusdamage = {}
enchantbonusdamage[4] = {3,4,["Type"]=2,["Coeff"]=0.2}
enchantbonusdamage[5] = {9,12,["Type"]=2,["Coeff"]=0.3}
enchantbonusdamage[6] = {18,24,["Type"]=2,["Coeff"]=0.4}
enchantbonusdamage[7] = {2,5,["Type"]=1,["Coeff"]=0.2}
enchantbonusdamage[8] = {6,15,["Type"]=1,["Coeff"]=0.3}
enchantbonusdamage[9] = {12,30,["Type"]=1,["Coeff"]=0.4}
enchantbonusdamage[10] = {1,6,["Type"]=0,["Coeff"]=0.2}
enchantbonusdamage[11] = {3,18,["Type"]=0,["Coeff"]=0.3}
enchantbonusdamage[12] = {6,36,["Type"]=0,["Coeff"]=0.4}
enchantbonusdamage[13] = {5,5,["Type"]=8,["Coeff"]=0.25}
enchantbonusdamage[14] = {12,12,["Type"]=8,["Coeff"]=0.35}
enchantbonusdamage[15] = {24,24,["Type"]=8,["Coeff"]=0.45}
enchantbonusdamage[39] = {20,40,["Type"]=0,["Coeff"]=0.5}
enchantbonusdamage[46] = {20,40,["Type"]=0,["Coeff"]=0.5}

ENCHANT_DAMAGE_MULT = 1
ENCHANT_FLOOR_SHARE = 0.5

--min/max roll of a damage enchant: average = Coeff * undamped item-level
function enchantDamageRange(it, id, itemLevel)
	local ench=enchantbonusdamage[id]
	local levelDamage
	if id==39 and not MawCore.Formulas.austerity() then
		levelDamage=GetSpellLevelDamage(it, itemLevel)
	elseif itemLevel then
		levelDamage=getWeaponLevelDamage(itemLevel, IsTwoHandedWeapon(it), GetWeaponFlatDamage(it))
	else
		levelDamage=GetWeaponLevelDamage(it)
	end
	local avg=levelDamage*ench.Coeff*ENCHANT_DAMAGE_MULT
	local mean=(ench[1]+ench[2])/2
	--{min,max} are also a guaranteed floor, so a low item level still deals
	local floorMult=(IsTwoHandedWeapon(it) and 2 or 1)*ENCHANT_FLOOR_SHARE
	local lo=math.max(avg*ench[1]/mean, ench[1]*floorMult)
	local hi=math.max(avg*ench[2]/mean, ench[2]*floorMult)
	return lo, hi, (lo+hi)/2
end

--enchant 40: faster spell casting from any weapon slot (main, offhand or
--bow), ONE instance only -- it does not stack across items. getSpellDelay
--applies it and the haste displays print it, so both must read this.
SPELL_HASTE_ENCHANT_MULT = 1.1
function HasSpellHasteEnchant(pl)
	for i=0,2 do
		local it=pl:GetActiveItem(i)
		if it and it.Bonus2==40 then
			return true
		end
	end
	return false
end

LEGENDARY19_ENCHANT_MULT = 1.5
function GetLegendary19Mult(pl)
	local id=pl:GetIndex()
	if vars.legendaries and vars.legendaries[id] and table.find(vars.legendaries[id], 19) then
		return LEGENDARY19_ENCHANT_MULT
	end
	return 1
end

function GetPlayerBaseRecovery(pl, it)
	if it and it:T().EquipStat==2 then
		return getItemRecovery(it, 0)
	end
	local total, count=0, 0
	for i=0,1 do
		local held=pl:GetActiveItem(i)
		if held and held:T().Skill<8 then
			total=total+getItemRecovery(held, 0, GetWeaponSkillFor(pl, held))
			count=count+1
		end
	end
	if count==0 then
		return 100
	end
	return total/count
end

--calculate enchant damage
function calcEnchantDamage(pl, it, resistance, rand, isSpell, calcType, hitCritMult)
	local ench=enchantbonusdamage[it.Bonus2]
	if not ench or (it.Bonus2==39 and not isSpell) or (it.Bonus2==46 and isSpell) then
		return 0
	end
	local lo, hi, avg=enchantDamageRange(it, it.Bonus2)
	local damage=avg
	if rand then
		damage=math.random(round(lo), round(hi))
	end
	local id=pl:GetIndex()
	local mult=GetLegendary19Mult(pl)
	if calcType~="tooltip" and vars.legendaries and vars.legendaries[id] and table.find(vars.legendaries[id], 26) then
		if calcType=="damage" then
			mult=mult*(hitCritMult or 1)
		elseif calcType=="power" then
			if isSpell then
				critChance, critMult, success=getCritInfo(pl,"spell")
			else
				critChance, critMult, success=getCritInfo(pl)
			end
			mult=mult*(1+math.min(critChance,1)*(critMult-1))
		end
	end
	damage=damage*mult

	damage=damage*GetPlayerBaseRecovery(pl, it)/100
	damage = damage/2^(resistance%1000/100)
	return damage
end

--weaponenchants and ring enchants checker
enchantList={
	[3] = true ,
	[4] = true ,
	[5] = true ,
	[6] = true ,
	[7] = true ,
	[8] = true ,
	[9] = true ,
	[10] = true ,
	[11] = true ,
	[12] = true ,
	[13] = true ,
	[14] = true ,
	[15] = true ,
	[26] = true ,
	[27] = true ,
	[28] = true ,
	[29] = true ,
	[30] = true ,
	[31] = true ,
	[32] = true ,
	[33] = true ,
	[34] = true ,
	[38] = true ,
	[46] = true ,
	[66] = true ,
	[74] = true ,
	[75] = true ,
	[76] = true ,
	[77] = true ,
	[78] = true ,
	[79] = true ,
	[80] = true ,
}

--BOOK COST

local modifiedBookValues =
{
	[0] = 100,
	[1] = 200,
	[2] = 300,
	[3] = 500,
	[4] = 1000,
	[5] = 2000,
	[6] = 4000,
	[7] = 6000,
	[8] = 8000,
	[9] = 10000,
	[10] = 15000,
}

local modifiedBookValuesMM6 =
{
	[0] = 100,
	[1] = 200,
	[2] = 300,
	[3] = 300,
	[4] = 500,
	[5] = 500,
	[6] = 1000,
	[7] = 2000,
	[8] = 4000,
	[9] = 6000,
	[10] = 8000,
	[11] = 10000,
	[12] = 15000,
}


function events.GameInitialized2()
	--greater heal book 
	Game.ItemsTxt[473].Name="Greater Heal"
	Game.ItemsTxt[1275].Name="Greater Heal"
	Game.ItemsTxt[1989].Name="Greater Heal"
	--add crafting material price
	for i=1,20 do
		Game.ItemsTxt[1040+i].Value=i*1000
	end
	Game.ItemsTxt[1061].Value=30000
	Game.ItemsTxt[1062].Value=20000
	Game.ItemsTxt[1063].Value=15000
	Game.ItemsTxt[1064].Value=100000
	Game.ItemsTxt[1065].Value=60000
	Game.ItemsTxt[1066].Value=25000
	Game.ItemsTxt[1067].Value=80000
	Game.ItemsTxt[1068].Value=200000
	
	for i=0,8 do
		for j=1,11 do
			Game.ItemsTxt[399+11*i+j].Value=modifiedBookValues[j-1]
			Game.ItemsTxt[1201+11*i+j].Value=modifiedBookValues[j-1]
		end
	end
	--MM6
	for i=0,8 do
		for j=1,13 do
			Game.ItemsTxt[1901+13*i+j].Value=modifiedBookValuesMM6[j-1]
		end
	end
	
	for i=1,22 do
		Game.ItemsTxt[476+i].Value=Game.ItemsTxt[476+i].Value*2
	end
	--single books cost increased
	local id={399,1201}
	for i=1,#id do
		Game.ItemsTxt[9+id[i]].Value= 40000
		Game.ItemsTxt[21+id[i]].Value= 40000
		Game.ItemsTxt[22+id[i]].Value= 40000
		Game.ItemsTxt[31+id[i]].Value= 20000
		Game.ItemsTxt[33+id[i]].Value= 60000
		Game.ItemsTxt[55+id[i]].Value= 60000
		Game.ItemsTxt[83+id[i]].Value= 20000
		Game.ItemsTxt[85+id[i]].Value= 40000
		Game.ItemsTxt[86+id[i]].Value= 60000
		Game.ItemsTxt[99+id[i]].Value= 100000
	end
	--MM6
	local id=1901
	Game.ItemsTxt[11+id].Value= 40000
	Game.ItemsTxt[25+id].Value= 40000
	Game.ItemsTxt[26+id].Value= 40000
	Game.ItemsTxt[37+id].Value= 20000
	Game.ItemsTxt[39+id].Value= 60000
	Game.ItemsTxt[65+id].Value= 60000
	Game.ItemsTxt[99+id].Value= 20000
	Game.ItemsTxt[101+id].Value= 40000
	Game.ItemsTxt[102+id].Value= 60000
	Game.ItemsTxt[117+id].Value= 100000
	
end
function getBookTier(id)
	if id>=400 and id<=498 then
		local tier=(id-400)%11+1
		return tier		
	elseif id>=1202 and id<=1300 then
		local tier=(id-1202)%11+1
		return tier
	elseif id>=1902 and id<=2018 then
		local tier=(id-1902)%13+1
		if tier>5 then
			tier=tier-2
		elseif tier>3 then
			tier=tier-1
		end
		return tier
	end
end
function events.CalcItemValue(t)
	if vars.insanityMode then
		local it=t.Item
		if it:T().EquipStat==16 then
			local tier=getBookTier(it.Number)
			if Game.HouseScreen==2 or Game.HouseScreen==95 or (Game.HouseScreen>=110 and Game.HouseScreen<=118) then --shops
				local mult=1
				if tier==11 then
					mult=20
				elseif tier>=8 then
					mult=10
				elseif tier>=5 then
					mult=5
				end
				local price=Game.ItemsTxt[it.Number].Value*mult
				t.Value=price
			end
		end
	end
end
--------------------------------------
--ARTIFACTS REWORK
--------------------------------------
--Increase Base Stats of weapons (handled in line 210)
artWeap1h={500,501,502,503,504,506,507,508,509,510,512,523,524,526,527,528,529,538,539,542,1302,1303,1304,1305,1308,1310,1311,1312,1316,1319,1328,1329,1330,1333,1340,1342,1343,1344,1345,1353,1354,2020,2021,2023,2025,2035,2036,2037,2038,2040,2118,1666,866}
artWeap2h={505,511,525,530,540,541,1309,1320,1351,2022,2024,2039,1667,867}
artArmors={513,514,515,516,517,518,520,522,533,534,1306,1307,1313,1314,1318,1321,1322,1323,1324,1326,1327,1331,1332,1334,1335,1336,1337,1346,1349,1350,1352,2026,2027,2028,2030,2031,2041,2042,2043,2045,2046}

function events.GameInitialized2()
--Artifact upscaler 
	for j=1,#artWeap1h do
		i=artWeap1h[j]
		Game.ItemsTxt[i].Mod1DiceSides = ((Game.ItemsTxt[i].Mod1DiceSides+1)*2)-1
		Game.ItemsTxt[i].Mod2=Game.ItemsTxt[i].Mod2*2
	end
	for j=1,#artWeap2h do
		i=artWeap2h[j]
		Game.ItemsTxt[i].Mod1DiceSides = ((Game.ItemsTxt[i].Mod1DiceSides+1)*3)-1
		Game.ItemsTxt[i].Mod2=Game.ItemsTxt[i].Mod2*3
	end
end

--below commented code might turn useful if I have to modify some artifact text individually
--[[
function events.BuildItemInformationBox(t)
	if t.Description and artifactTextBuilder(t.Item.Number,0) and Game.CurrentPlayer>=0 then
		level=Party[Game.CurrentPlayer].LevelBase
		t.Description=artifactTextBuilder(t.Item.Number,level)
	end
end

require("string")
function artifactTextBuilder(n,lvl)
	lvl=math.min(lvl/80,2.5)
	artifactTxt={
		[2023]= "Heavy, yet seemingly light as a feather in skilled hands, Excalibur confers great might upon its wielder.  Opponents do not easily walk away from blows struck by this legendary weapon.  (Special Powers:  +" .. round(30*lvl) .. " Might)",
		[2024]= "Traditionally carried by the High Druid, but lost during struggles over religious doctrine, Merlin acts as a reservoir of spell power the wielder can draw upon at any time.  Merlin is enchanted with swiftness, and rains blows upon enemies much faster than an ordinary staff. (Special Powers:  Swiftness and +" .. round(40*lvl) .. " Spell Points)",
	}
	
	return artifactTxt[n]
end
]]

function replaceNumber(match, bonusStrength)
	lvl=Party[Game.CurrentPlayer].LevelBase
	lvl=artifactPowerMult(lvl, false, bonusStrength)
    num = tonumber(match)
    if num then
        return tostring(round(num * lvl))
    end
    return match
end

--------------------------------
--ARTIFACTS BASE STATS SCALING--
--------------------------------
ancientWeapons={866,867,1666,1667}
--[[
--increase artifact damage tooltip
function events.CalcStatBonusByItems(t)
	local cs = const.Stats
	if t.Stat==cs.MeleeDamageMin or t.Stat==cs.MeleeDamageMax or t.Stat==cs.MeleeAttack then
		for it in t.Player:EnumActiveItems() do 
			if IsArtifactId(it.Number) then 
				txt=Game.ItemsTxt[it.Number]
				c=txt.EquipStat
				if c<=1 then
					t.Result=t.Result-txt.Mod2+math.ceil(txt.Mod2*artifactPowerMult(t.Player.LevelBase))
					if t.Stat==cs.MeleeDamageMax then
						t.Result=t.Result-(txt.Mod1DiceCount*txt.Mod1DiceSides-txt.Mod1DiceCount)+(txt.Mod1DiceCount*txt.Mod1DiceSides*artifactPowerMult(t.Player.LevelBase))
					end
				end
			end	
		end
	end
	--same for ranged
	if t.Stat==cs.RangedDamageMin or t.Stat==cs.RangedDamageMax or t.Stat==cs.RangedAttack then
		for it in t.Player:EnumActiveItems() do 
			if IsArtifactId(it.Number) then 
				txt=Game.ItemsTxt[it.Number]
				c=txt.EquipStat
				if c==2 then
				t.Result=t.Result-txt.Mod2+math.ceil(txt.Mod2*artifactPowerMult(t.Player.LevelBase))
					if t.Stat==cs.RangedDamageMax then
						t.Result=t.Result-(txt.Mod1DiceCount*txt.Mod1DiceSides-txt.Mod1DiceCount)+(txt.Mod1DiceCount*txt.Mod1DiceSides*artifactPowerMult(t.Player.LevelBase))
					end
				end
			end	
		end
	end
end
]]
------------------------------------------------------------------
--bruteforce fix to items spawning maxcharges more than intended--
------------------------------------------------------------------
function events.BeforeNewGameAutosave()
	vars.hirelingFix=true
	vars.needToFixMaxCharges=true
end

function events.BeforeLoadMap(wasInGame)
	if wasInGame or vars.needToFixMaxCharges == nil then
		return
	end
	vars.needToFixMaxCharges=nil
	for i=0,Party.High do
		for j=1, Party[0].Items.High do
			Party[i].Items[j].MaxCharges=0
			Party[i].Items[j].Charges=0
			Party[i].Items[j].BonusExpireTime=0
			if Party[i].Items[j].Bonus>24 then
				Party[i].Items[j].Bonus=0
			end
		end
	end
end

--[[fix maxcharges if someone is trying to equip on a player
function events.Action(t)
	if t.Action==133 and Game.freeProgression then
		partyLevel=getPartyLevel(4)
		maxItemBolster=(partyLevel)/5+20
		if not Game.freeProgression then
			maxItemBolster=maxItemBolster+10
		end
		--failsafe
		if Mouse.Item and Mouse.Item.Charges==0 and Mouse.Item.Bonus==0 and Mouse.Item.Bonus2==0 and Mouse.Item.MaxCharges>maxItemBolster then
			Mouse.Item.MaxCharges=round(partyLevel/5)
		end
	end
end
]]
--REVERTED AS HIGHER DIFFICULTY WILL LOWER THE DAMAGE!
--vampiric nerf
gotVamp={}
gotBowVamp={}
function events.ItemAdditionalDamage(t)
	vamp=false
	gotVamp[t.Player:GetIndex()]=false
	for i=0,1 do
		it=t.Player:GetActiveItem(i)
		if it then
			vamp=it.Bonus2==41 or it.Bonus2==16 or MawArtifactVampiric(it.Number)
			gotVamp[t.Player:GetIndex()]=gotVamp[t.Player:GetIndex()] or 0
			gotVamp[t.Player:GetIndex()]=gotVamp[t.Player:GetIndex()]/2+1
		end
	end
	if vamp then
		t.Vampiric = false
	else
		gotVamp[t.Player:GetIndex()]=false
	end
	it=t.Player:GetActiveItem(2)
	--bow
	vamp=false
	it=t.Player:GetActiveItem(2)
	if it then
		vamp=it.Bonus2==41 or it.Bonus2==16 or MawArtifactVampiric(it.Number)
	end
	if vamp then
		t.Vampiric = false
		gotBowVamp[t.Player:GetIndex()]=true
	else
		gotBowVamp[t.Player:GetIndex()]=false
	end
end
--leech calculation in zzMAWStatusMsg in scripts/global		

--SHOW POWER/VITALITY CHANGE IN TOOLTIPS
slotMap={
	[0]=1,
	[1]=1,
	[2]=2,
	[3]=3,
	[4]=0,
	[5]=4,
	[6]=5,
	[7]=6,
	[8]=7,
	[9]=8,
	[11]=9,
	[10]=10,
}

--item level

function calculateStatsAdd(item, stats)
	statValue={}
	local enc2Type,enc2Strength=GetEnc2(item)
	for i=1,#stats do
		statValue[i]=0
		--bonus1
		if item.Bonus==stats[i] then
			statValue[i]=statValue[i]+item.BonusStrength
		end
		--bonus2
		if enc2Type==stats[i] then
			statValue[i]=statValue[i]+enc2Strength
		end
		--bonus special
		--maxcharges mult
		MaxCharges=item.MaxCharges
		--if MaxCharges <= 20 then
			mult=MawCore.Formulas.chargesStatMult(MaxCharges)
		--else
		--	mult=2+2*(MaxCharges-20)/20
		--end
		
		b2=bonusEffects[item.Bonus2]
		if b2 then
			if b2.bonusValues then 
				for v=1,#b2.bonusValues do
					if item.Bonus2==48 and bonusEffects[48].bonusValues[v]==stats[i] then
						statValue[i]=statValue[i]+math.floor(b2.statModifier[v]*mult)
					elseif b2.bonusValues[v]==stats[i] then
						statValue[i]=statValue[i]+math.floor(b2.statModifier*mult)
					end
				end
			elseif b2.bonusRange then
				if b2.bonusRange[1]<=stats[i] and b2.bonusRange[2]>=stats[i] then
					statValue[i]=statValue[i]+math.floor(b2.statModifier*mult)
				end
			end
		end
	end	
	return statValue
end


function events.ModifyItemDamage(t)
t.Result=0
end

plItemsStats={}	
for i=0,200 do
	plItemsStats[i]={}
	for v=1,50 do
		plItemsStats[i][v]=0
	end
end
function events.CalcStatBonusByItems(t)
	if Game.CurrentScreen==21 then return end
	t.Result=0
	if t.Stat>=0 and t.Stat<24 then
		if plItemsStats[t.PlayerIndex] then
			t.Result=plItemsStats[t.PlayerIndex][t.Stat+1]
		end
	end
	if statMap[t.Stat] then
		t.Result=plItemsStats[t.PlayerIndex][statMap[t.Stat]]
	end
	if vars.BlackPotions and vars.BlackPotions[t.PlayerIndex] and vars.BlackPotions[t.PlayerIndex][t.Stat+1] then
		t.Result=t.Result+vars.BlackPotions[t.PlayerIndex][t.Stat+1]
	end

	if t.Stat==const.Stats.ArmorClass then
		t.Result=t.Result-Game.GetStatisticEffect(t.Player:GetSpeed())
	end
end

--get artifacts Skills
function events.GetSkill(t)
	local bonus=0
	if t.Skill>=12 and t.Skill<=20 then
		bonus = plItemsStats[t.PlayerIndex][equipSpellSlot[t.Skill]]
	end
	if plItemsStats[t.PlayerIndex] and plItemsStats[t.PlayerIndex][t.Skill+50] then
		bonus = bonus+plItemsStats[t.PlayerIndex][t.Skill+50]
	end
	for it in t.Player:EnumActiveItems() do
		if artifactSpellBonus[it.Number] then
			for i=1,#artifactSpellBonus[it.Number] do
				if t.Skill==artifactSpellBonus[it.Number][i] then
					local baseSkill=SplitSkill(t.Player.Skills[t.Skill])
					bonus = bonus + baseSkill * ARTIFACT_SPELL_SKILL_BONUS
				end
			end
		end
	end
	if t.Skill<=38 then
		t.Result=bonus+t.Player.Skills[t.Skill]
		--cap the skill up to double the base amount
		local s1,m1=SplitSkill(t.Result)
		local s2,m2=SplitSkill(t.Player.Skills[t.Skill])
		t.Result=JoinSkill(math.min(s1,s2*2),m2)
	end
end

function events.GameInitialized2()
	--armors
    referenceAC = {}

    for i = 0, 2199 do
        local txt = Game.ItemsTxt
        local lookup = 0
        while txt[i].NotIdentifiedName == txt[i + lookup + 1].NotIdentifiedName do
            lookup = lookup + 1
        end

        if (txt[i].Skill >= 8 and txt[i].Skill <= 11) or txt[i].Skill == 40 then
            -- Armors
            local ref = IsArtifactId(i) and i or i + lookup
            referenceAC[i] = txt[ref].Mod2 + txt[ref].Mod1DiceCount
        end
    end
end

local bonusBaseEnchantSkill={
	[17]=const.Skills.Alchemy,
	[18]=const.Skills.Repair,
	[19]=const.Skills.DisarmTraps,
	[20]=const.Skills.IdentifyItem,
	[21]=const.Skills.IdentifyMonster,
	[22]=const.Skills.Armsmaster,
	[23]=const.Skills.Armsmaster,
	[24]=const.Skills.Unarmed,
}

--RECALCULATE THE WHOLE ITEMS EFFECTS
--two phases with the snapshot published between them: MawCore/NOTES.md

--built lazily: the axe lists don't exist yet at init time (NOTES.md)
local artArmorsSet, artWeaponsSet, oneHandedAxesSet, twoHandedAxesSet
local ancientWeaponsSet, meditationBonusItemSet
local function makeSet(list, set)
	set=set or {}
	for i=1,#list do
		set[list[i]]=true
	end
	return set
end
local function buildSets()
	if artArmorsSet then
		return
	end
	artArmorsSet=makeSet(artArmors)
	artWeaponsSet=makeSet(artWeap2h, makeSet(artWeap1h))
	oneHandedAxesSet=makeSet(oneHandedAxes)
	twoHandedAxesSet=makeSet(twoHandedAxes)
	ancientWeaponsSet=makeSet(ancientWeapons)
	meditationBonusItemSet=makeSet(meditationBonusItemMap)
end

--ancientWeapons are listed inside artWeap1h/2h, so they answer true here too
function IsArtifactWeapon(it)
	buildSets()
	return artWeaponsSet[it.Number]==true
end

--Every artifact, not just the ones on the weapon/armor lists: rings, belts and
--amulets are in neither, and they still need one level and one power budget.
function IsArtifactItem(it)
	return IsArtifactId(it.Number) or IsArtifactWeapon(it) or artArmorsSet[it.Number]==true
end

--phase 1: armor/shield AC accumulated into the globals armorAC/shieldAC
--(read by the armor-skill scaling and the armor skill tooltips) and tab[10]
local function collectArmorAC(pl, index, it, txt, tab)
	if not ((txt.Skill>=8 and txt.Skill<=11) or (txt.Skill==40 and txt.EquipStat~=12)) then
		return
	end
	local ac=txt.Mod1DiceCount+txt.Mod2
	local acBonus=ac
	if it.MaxCharges>0 and not artArmorsSet[it.Number] then
		acBonus=ac+round(MawCore.Formulas.chargesArmorAC(referenceAC[it.Number], it.MaxCharges))
	end
	if artArmorsSet[it.Number] then
		local power=MawCore.ItemLevel.PowerFor(MawCore.Artifacts.LevelOf(it))
		acBonus=ac+round(MawCore.Formulas.chargesArmorAC(referenceAC[it.Number], power))
		acBonus=math.ceil(acBonus*MawCore.Artifacts.BaseMult(it))
	end
	acBonus=round(acBonus*ItemQualityMult(it))
	--used later by the armor-skill scaling
	if txt.Skill==8 then
		shieldAC=shieldAC+acBonus
	else
		armorAC=armorAC+acBonus
	end
	if table.find(vars.legendaries[index], 28) then
		acBonus=acBonus*1.5
	end
	tab[10]=tab[10]+acBonus
end

--phase 1: one base enchant (it.Bonus, or the second one from GetEnc2):
--stats 1-10 into tab, resistances 11-16 into vars.normalEnchantResistance,
--skill enchants into the +50 slots
local function collectEnchant(index, it, bonus, power, tab, isSecond)
	--HP/SP enchants scale on read, not baked into BonusStrength at generation
	if bonus==8 or bonus==9 then
		power=round(MawCore.Formulas.vitalityEnchantPower(power, GetSlotMult(it)))
	end
	local txt=it:T()
	if txt.EquipStat==5 and txt.Mod2==0 then
		power=math.ceil(power*1.5)
	end
	local austStats=MawAusterityStats and MawAusterityStats.on() and MawAusterityStats
	if bonus<=10 then
		--Austerity: AC enchants count double (zzzzzzMaw_AusterityStats.lua)
		tab[bonus]=tab[bonus]+((bonus==10 and austStats) and power*austStats.AC_MULT or power)
		--legendary power 12: stat enchants echo into their counterparts
		if table.find(vars.legendaries[index], 12) then
			if bonus==1 or bonus==5 then -- might or accuracy
				tab[2]=tab[2]+power*0.4 -- intellect
				tab[3]=tab[3]+power*0.4 -- personality
			elseif bonus==2 or bonus==3 then -- intellect or personality
				tab[1]=tab[1]+power*0.4 -- might
				tab[5]=tab[5]+power*0.4 -- accuracy
			end
		end
	elseif bonus<=16 then
		local res=vars.normalEnchantResistance[index]
		local value=power
		if not isSecond then
			value=power+10
		end
		value=MawCore.Formulas.resistanceEnchantPower(value, GetItemEquipStat(it)==10)
		if austStats then
			--Austerity: a + resistance (stacks, armor skill multiplies it) plus the item
			--reduction of a one-element resistance (zzzzzzMaw_AusterityStats.lua)
			tab[bonus]=tab[bonus]+value
			res[bonus]=math.max(res[bonus] or 0, austStats.pctPart(value))
		else
			res[bonus]=math.max(res[bonus] or 0, value)
		end
	elseif bonusBaseEnchantSkill[bonus] then
		local slot=bonusBaseEnchantSkill[bonus]+50
		tab[slot]=(tab[slot] or 0)+power
	end
end

--phase 1: equipment effects keyed by the special-enchant id (it.Bonus2)
local function collectEquipEffects(index, it, tab)
	local austStats=MawAusterityStats and MawAusterityStats.on() and MawAusterityStats
	--fix for double enchants
	if it.Bonus2==62 then
		tab[74]=(tab[74] or 0)+3
		tab[84]=(tab[84] or 0)+3
	end
	if it.Bonus2>0 then
		local bonusData=bonusEffects[it.Bonus2]
		if bonusData then
			local mult=MawCore.Formulas.chargesStatMult(it.MaxCharges) --bolster mult
			if bonusData.bonusRange then
				for i=bonusData.bonusRange[1], bonusData.bonusRange[2] do
					tab[i]=tab[i]+bonusData.statModifier*mult
				end
			elseif bonusData.bonusValues then
				if austStats and it.Bonus2==austStats.MIND_BODY_ENCHANT then
					mult=mult*austStats.MIND_BODY_MULT
				end
				for i=1,3 do
					if bonusData.bonusValues[i] then
						local modifier=bonusData.statModifier
						if type(modifier)=="table" then
							tab[bonusData.bonusValues[i]]=round(tab[bonusData.bonusValues[i]]+modifier[i]*mult)
						else
							tab[bonusData.bonusValues[i]]=round(tab[bonusData.bonusValues[i]]+modifier*mult)
						end
					end
				end
				--Austerity: a special that adds ONE resistance also gives its item reduction
				local only=bonusData.bonusValues[1]
				if austStats and not bonusData.bonusValues[2] and only>=11 and only<=16
						and type(bonusData.statModifier)=="number" then
					local res=vars.normalEnchantResistance[index]
					res[only]=math.max(res[only] or 0, austStats.pctPart(bonusData.statModifier*mult))
				end
			end
		end
	end
	--equipment spell-school bonuses (slots 26-34, read by events.GetSkill)
	if equipSpellMap[it.Bonus2] then
		tab[it.Bonus2]=(tab[it.Bonus2] or 0)+MawCore.Formulas.chargesSchoolSkill(it.MaxCharges)
	end
	if meditationBonusItemSet[it.Bonus2] then
		local slot=50+const.Skills.Meditation
		tab[slot]=(tab[slot] or 0)+MawCore.Formulas.chargesMeditationSkill(it.MaxCharges)
	end
end


local function collectArtifactBonuses(pl, index, it, tab)
	local bonuses=MawCore.Artifacts.BonusesOf(it)
	if not bonuses then
		return
	end
	for key,value in pairs(bonuses.Stats) do
		tab[key+1]=tab[key+1]+value
	end
	--Austerity: an artifact with exactly one resistance also gives that element's item
	--reduction (zzzzzzMaw_AusterityStats.lua); immunities don't count
	local austStats=MawAusterityStats and MawAusterityStats.on() and MawAusterityStats
	if austStats then
		local onlyKey, count=nil, 0
		for key,value in pairs(bonuses.Stats) do
			if austStats.isResistanceStat(key) and value>0 and value<60000 then
				onlyKey, count=key, count+1
			end
		end
		if count==1 then
			local res=vars.normalEnchantResistance[index]
			res[onlyKey+1]=math.max(res[onlyKey+1] or 0, austStats.pctPart(bonuses.Stats[onlyKey]))
		end
	end
	for key,value in pairs(bonuses.Skills) do
		tab[key+50]=(tab[key+50] or 0)+value
	end
end

--phase 2: weapon attack/damage rows (40-43 melee, 44-47 bow); every skill
--read here sees the published snapshot
local function addWeaponRows(pl, index, it, txt, tab, floorPaid)
	if txt.Skill>7 and txt.Skill~=39 then
		return
	end
	--blaster in the main hand disables the offhand weapon
	local mainWeapon=pl:GetActiveItem(1)
	if not ancientWeaponsSet[it.Number] and mainWeapon and mainWeapon:T().Skill==7 then
		return
	end
	--item-level weapon damage replaces base Mod2/sides and charge scaling
	local bonus,sidesBonus=GetWeaponDamageRows(it)
	local skill=GetWeaponSkillFor(pl, it)
	--armsmaster
	local s,m = SplitSkill(pl:GetSkill(const.Skills.Armsmaster))
	local requirement=GetArmsmasterSupremeRequirement()
	if pl.Class>=16 and pl.Class<=19 and s>=requirement and m>=4 then
		m=5
	end
	--weapon
	local s2,m2=SplitSkill(pl:GetSkill(skill))
	--bow
	if skill==5 then
		bonus=bonus+s2
	end
	if skill==0 then
		if m2>=4 then
			s,m = SplitSkill(pl:GetSkill(const.Skills.Unarmed))
			s=s/2
		else
			s=0
			m=0
		end
	end
	local mult=1
	if skillDamage[skill] then
		mult=(1+s2*skillDamage[skill]/100)
	end
	local side=math.max(sidesBonus*mult)
	local add=math.max(bonus*mult)
	local armsDmg=armsmasterSkill.Damage[m]*s*mult
	--mino nerf
	local axeCount=0
	local axeDamageMult=1
	for k=0,1 do
		local held=pl:GetActiveItem(k)
		if held then
			if oneHandedAxesSet[held.Number] then
				axeCount=axeCount+1
			elseif twoHandedAxesSet[held.Number] or table.find(halberdItems, held.Number) then
				axeCount=axeCount+1
				axeDamageMult=axeDamageMult-0.1
			end
		end
	end
	if axeCount==2 then
		side=side*axeDamageMult
		add=add*axeDamageMult
	end
	--substitute with unarmed if staff
	if skill==0 then
		armsDmg=skillDamage[33]*s*mult
	end
	--make classes such as DK, SERAPH, SHAMAN gain their bonus the armsmaster way
	--DK
	if table.find(dkClass, pl.Class) then
		local s1, m1=SplitSkill(pl.Skills[const.Skills.Water])
		local s2, m2=SplitSkill(pl.Skills[const.Skills.Dark])
		local bonus=GetGradualMasteryValue(dkDamageSkill, s1, m1)*s1
			+GetGradualMasteryValue(dkDamageSkill, s2, m2)*s2
		armsDmg=armsDmg+bonus*mult
	end
	--SERAPHIM
	if table.find(seraphClass, pl.Class) then
		local s1, m1=SplitSkill(pl.Skills[const.Skills.Mind])
		local mindBonus=s1*(m1+2)
		armsDmg=armsDmg+mindBonus*mult
	end
	--SHAMAN: Earth adds weapon damage the Armsmaster way: Earth^2/7 in Austerity
	--(Formulas.shamanEarthFlat), Earth x (mastery+1) otherwise
	if table.find(shamanClass, pl.Class) then
		local s,m=SplitSkill(pl.Skills[const.Skills.Earth])
		if vars.AusterityMode then
			armsDmg=armsDmg+MawCore.Formulas.shamanEarthFlat(s)*mult
		else
			armsDmg=armsDmg+s*(m+1)*mult
		end
	end
	if table.find(assassinClass,pl.Class) then
		local s,m=SplitSkill(pl.Skills[const.Skills.Earth])
		armsDmg=armsDmg+assassinationDamageSkill[math.min(m,4)]*s*mult
		--needed to reduce damage when target is not isolated
		vars.assassinDamage=vars.assassinDamage or {}
		vars.assassinDamage[pl:GetIndex()]=armsDmg
		if vars.MAWSETTINGS.buffRework=="ON" then
			if Party.SpellBuffs[9].ExpireTime>=Game.Time or potionBuffActive(pl, const.Spells.Heroism) then
				local s,m=getBuffSkill(51, pl)
				heroismMult=GetBuffMultiplier(const.Spells.Heroism, s, m)
				vars.assassinDamage[pl:GetIndex()]=vars.assassinDamage[pl:GetIndex()]*(1+heroismMult)
			end
		end
	end
	--split armsmaster between main and offhand
	local item=pl:GetActiveItem(0)
	if item and skill ~= 5 and item:T().Skill~=8 then
		if skill~=8 then
			armsDmg=armsDmg/2
		end
	end
	if skill==7 then
		armsDmg=0
	end
	--floor: a weapon skill point is always worth at least 1 average damage
	--(Austerity: the skill's % of Formulas.austSkillFloor if more).
	--armsDmg/mult recovers what the percentage is applied to, so the top-up is
	--only what the percentage failed to deliver on a weak weapon
	--the top-up is a skill bonus, so a second weapon of the same skill does not
	--earn it again (the percentage above is per weapon and stays per weapon)
	if skillDamage[skill] and not (floorPaid and floorPaid[skill]) then
		if floorPaid then
			floorPaid[skill]=true
		end
		local scalable=bonus+sidesBonus*txt.Mod1DiceCount/2+armsDmg/mult
		local perPoint=MawCore.Formulas.skillDamageFloorPerPoint(skillDamage[skill])
		add=add+math.max(s2*perPoint-scalable*(mult-1),0)
	end
	local totBonus=armsDmg+add
	if skill ~= 5 then
		tab[40] = tab[40] + round(bonus)
		tab[41] = tab[41] + round(bonus)
		tab[42] = tab[42] + txt.Mod1DiceCount+round(totBonus)
		tab[43] = tab[43] + round(side)*txt.Mod1DiceCount+round(totBonus)
	else
		tab[44] = tab[44] + round(bonus)
		tab[45] = tab[45] + round(bonus)
		tab[46] = tab[46] + round(txt.Mod1DiceCount)+add
		tab[47] = tab[47] + round(side)*txt.Mod1DiceCount+add
	end
end

--phase 2: bless adds flat attack to both rows
local function addBless(pl, tab)
	if vars.MAWSETTINGS.buffRework=="ON" then
		if pl.SpellBuffs[1].ExpireTime>=Game.Time then
			local s,m, level=getBuffSkill(46, pl)
			local blessBonus=(buffPower[46].Base[m]+level/4)*(1+buffPower[46].Scaling[m]*s/100)
			tab[40] = tab[40] + blessBonus
			tab[44] = tab[44] + blessBonus
		end
	end
end

--phase 2: armor/shield skill scales the accumulated armorAC/shieldAC into
--AC and resistances; also feeds the armor skill tooltip globals
local function addArmorSkillAC(pl, tab)
	local armorMult=0
	local armorResMult=0
	local bodyS=0
	local bodyM=0
	local it=pl:GetActiveItem(3)
	if it then
		local bodyArmorSkill=it:T().Skill
		bodyS, bodyM=SplitSkill(pl:GetSkill(bodyArmorSkill))
		armorMult=skillItemAC[bodyArmorSkill][bodyM]*bodyS/100
		armorResMult=skillItemRes[bodyArmorSkill][bodyM]*bodyS/100
	end
	local s,m=SplitSkill(pl:GetSkill(const.Skills.Shield))
	local shieldMult=(skillItemAC[const.Skills.Shield][m]*s/100)
	local shieldResMult=(skillItemRes[const.Skills.Shield][m]*s/100)

	--Austerity: the % counts the armor/shield AC as at least Formulas.austSkillFloor
	local armorBase=armorAC>=1 and MawCore.Formulas.skillFloorValue(armorAC) or 0
	local shieldBase=shieldAC>=1 and MawCore.Formulas.skillFloorValue(shieldAC) or 0
	itemArmorClassBonus1=math.round(armorBase*armorMult)
	if armorAC>=1 and vars.AusterityMode then
		itemArmorClassBonus1=math.max(itemArmorClassBonus1,math.round(bodyS*bodyM)*2)
	end
	itemArmorClassBonus2=math.round(shieldBase*shieldMult)
	if shieldAC>=1 and vars.AusterityMode then
		itemArmorClassBonus2=math.max(itemArmorClassBonus2,math.round(s*m)*2)
	end
	tab[10]=tab[10]+itemArmorClassBonus1+itemArmorClassBonus2

	itemResistanceBonus1=math.round(armorBase*armorResMult)
	if armorAC>=1 and vars.AusterityMode then
		itemResistanceBonus1=math.max(itemResistanceBonus1,math.round(bodyS*bodyM)*2)
	end
	itemResistanceBonus2=math.round(shieldBase*shieldResMult)
	if shieldAC>=1 and vars.AusterityMode then
		itemResistanceBonus2=math.max(itemResistanceBonus2,math.round(s*m)*2)
	end
	armorEnchantResistanceMult=armorResMult
	for i=11,16 do
		tab[i]=tab[i]*(1+armorResMult)+itemResistanceBonus1+itemResistanceBonus2
	end
end

--phase 2: dragons triple their item-derived stats and resistances, and + Scales / + Fangs
--(x3, Austerity x1.5)
DRAGON_ITEM_SKILL_MULT_AUSTERITY = 1.5
local function applyDragonMult(pl, tab)
	if Game.CharacterPortraits[pl.Face].Race==const.Race.Dragon then
		for i=1,16 do
			tab[i]=tab[i]*3
		end
		local skillMult=vars.AusterityMode and DRAGON_ITEM_SKILL_MULT_AUSTERITY or 3
		if tab[82] then
			tab[82]=math.floor(tab[82]*skillMult+0.5)	--whole ranks
		end
		if tab[83] then
			tab[83]=math.floor(tab[83]*skillMult+0.5)	--whole ranks
		end
	end
end

--phase 2: buff-rework party buffs on stats and resistances; returns the
--endurance buff for the HP calculation
local function addBuffStats(pl, tab)
	local enduranceStatBuff=0
	if vars.MAWSETTINGS.buffRework=="ON" then
		local buffList={6,0,17,4,12,1}
		local spellList={3,14,25,36,58,69}
		local spellStat={[3]=2,[14]=6,[25]=7,[36]=4,[46]=5,[58]=3,[69]=1}
		--total current stat per tab index (base + potion bonus; tab adds items)
		local statBase={
			pl.MightBase+pl.MightBonus,
			pl.IntellectBase+pl.IntellectBonus,
			pl.PersonalityBase+pl.PersonalityBonus,
			pl.EnduranceBase+pl.EnduranceBonus,
			pl.AccuracyBase+pl.AccuracyBonus,
			pl.SpeedBase+pl.SpeedBonus,
			pl.LuckBase+pl.LuckBonus,
		}
		local s, m, level=getBuffSkill(85, pl)
		local buff2=(buffPower[85].Base[m]+level/4)
			*(1+buffPower[85].Scaling[m]/100*s/DAY_OF_PROTECTION_SKILL_PENALTY)
		--light: percentage of the total stat
		local s83, m83=getBuffSkill(83, pl)
		local lightPct=0
		if m83>0 then
			lightPct=GetBuffStatPct(s83, true)
		end
		for i=1,6 do
			local buff=0
			local pct=0
			if Party.SpellBuffs[buffList[i]].ExpireTime>=Game.Time or potionBuffActive(pl, spellList[i]) then
				local s, m, level=getBuffSkill(spellList[i], pl)
				buff=(buffPower[spellList[i]].Base[m]+level/4)*(1+buffPower[spellList[i]].Scaling[m]/100*s)
				if m>0 then
					--mastery 0 means no source at all; a low-power potion is a NEGATIVE
					--skill and still has to grant its reduced share
					pct=GetBuffStatPct(s)
				end
			end
			buff4=math.max(buff, buff2)
			if buff4>0 then
				tab[i+10]=tab[i+10]+buff4
			end
			pct=math.max(pct, lightPct)
			local tabID=spellStat[spellList[i]]
			local statBuff=(tab[tabID]+statBase[tabID])*pct
			if i==4 then
				enduranceStatBuff=(tab[tabID]+statBase[tabID])*lightPct
			end
			tab[tabID]=tab[tabID]+statBuff
		end
		--special case for accuracy, as it comes from bless
		local accPct=lightPct
		if pl.SpellBuffs[1].ExpireTime>=Game.Time then
			local s,m=getBuffSkill(46, pl)
			if m>0 then
				accPct=math.max(accPct, GetBuffStatPct(s))
			end
		end
		tab[5]=tab[5]+(tab[5]+statBase[5])*accPct
		--stoneskin
		if Party.SpellBuffs[15].ExpireTime>=Game.Time or potionBuffActive(pl, const.Spells.StoneSkin) then
			local s,m,level=bestBuffSource(38, pl, buffValueFlat)
			acBonus=(buffPower[38].Base[m]+level/4)*(1+buffPower[38].Scaling[m]/100*s)
			tab[10]=tab[10]+acBonus
		end
	end
	return enduranceStatBuff
end

--phase 2: luck feeds all resistances
local function addLuckRes(pl, tab)
	local luck=tab[7]+pl.LuckBase+pl.LuckBonus
	local luckEff=Game.GetStatisticEffect(luck)
	--Austerity: Luck counts in full (zzzzzzMaw_AusterityStats.lua)
	if MawAusterityStats and MawAusterityStats.on() then
		luckEff=MawAusterityStats.luckResistance(luck)
	end
	for i=11, 16 do
		tab[i]=tab[i]+luckEff -- -penalty
	end
end

--phase 2, Austerity: Accuracy/2 to melee and ranged attack instead of its statistic
--effect, which the engine already adds (zzzzzzMaw_AusterityStats.lua)
local function addAccuracyAttack(pl, tab)
	if not (MawAusterityStats and MawAusterityStats.on()) then
		return
	end
	local accuracy=tab[5]+pl.AccuracyBase+pl.AccuracyBonus
	local extra=MawAusterityStats.accuracyAttack(accuracy)-Game.GetStatisticEffect(accuracy)
	tab[40]=tab[40]+extra
	tab[44]=tab[44]+extra
end

--phase 2: endurance + bodybuilding HP into tab[8]; also fills hpStatsMap
local function addHP(pl, id, tab, enduranceStatBuff)
	local buffBonus=math.max(Party.SpellBuffs[2].Power,pl.SpellBuffs[16].Power)
	if enduranceStatBuff>Party.SpellBuffs[2].Power and enduranceStatBuff>pl.SpellBuffs[16].Power then
		buffBonus=0
	end
	local endurance=tab[4]+pl.EnduranceBase+pl.EnduranceBonus+buffBonus
	local endEff=Game.GetStatisticEffect(endurance)

	local s,m=SplitSkill(pl:GetSkill(const.Skills.Bodybuilding))
	local m2=m
	if m>=4 then
		m2=5
	end
	local BBHP=s*m2
	local level=pl.LevelBonus+pl.LevelBase
	local hpScaling=Game.Classes.HPFactor[pl.Class]
	local classHP=Game.Classes.HPBase[pl.Class]+hpScaling*level
	local soloHP=vars.soloMode and Game.Classes.HPBase[pl.Class]*(MawCore.Formulas.soloBaseVitalsMult-1) or 0
	local baseHP=classHP+soloHP+hpScaling*(endEff+BBHP)
	local fullHP1=baseHP+tab[8]
	local enduranceBonus=fullHP1*endurance/STAT_DAMAGE_DIVISOR
	local fullHP2=fullHP1+enduranceBonus
	local BBBonus=fullHP2*(bodybuildingHP[math.min(m,4)]*0.01*s)
	local bbEndBonus=enduranceBonus+BBBonus+hpScaling*BBHP+soloHP
	--used for stats
	hpStatsMap=hpStatsMap or {}
	hpStatsMap[id]={
		["totalhpFromItems"]=round(tab[8]),
		["totalEnduranceBonus"]=round(enduranceBonus+endEff*hpScaling),
		["totalBBBonus"]=round(BBBonus+s*m2*hpScaling),
		["totalBaseHP"]=round(classHP+soloHP),
	}
	tab[8]=tab[8]+bbEndBonus
	local fixedHP=MawArtifactFixedHP and MawArtifactFixedHP(pl)
	if fixedHP then
		tab[8]=round(tab[8])
		tab[8]=tab[8]+fixedHP-pl:GetFullHP()
	end
end

--phase 2: meditation/personality/enlightenment SP into tab[9]
local function addMana(pl, tab)
	local manaScaling=Game.Classes.SPFactor[pl.Class]
	local classMana=manaScaling*pl.LevelBase+Game.Classes.SPBase[pl.Class]
	local soloMana=vars.soloMode and manaScaling>0 and Game.Classes.SPBase[pl.Class]*(MawCore.Formulas.soloBaseVitalsMult-1) or 0
	local totalMana=classMana+soloMana
	local stat=pl:GetPersonality()
	local effect=Game.GetStatisticEffect(stat)
	local s2,m2=SplitSkill(pl:GetSkill(const.Skills.Meditation))
	if m2>=4 then
		m2=5
	end
	local totalEffect=effect*2+s2*m2
	totalMana=totalMana+manaScaling*totalEffect+tab[9]

	local s,m=SplitSkill(Skillz.get(pl,52))
	local enlightIncrease=totalMana*MawCore.Formulas.enlightenmentManaBonus(s, m)
	tab[9]=tab[9]+enlightIncrease+manaScaling*effect+soloMana
end

--phase 2: per-slot skill attack bonuses + dodging AC
local function addSlotAttackRows(pl, tab)
	local meleeAttack=0
	for i=0,3 do
		local item=pl:GetActiveItem(i)
		if item then
			local skill=GetWeaponSkillFor(pl, item)
			local s,m = SplitSkill(pl:GetSkill(skill))

			if skillAttack[skill] and skillAttack[skill][m] then
				local row=skillAttack[skill]
				--Austerity bow: its own attack row (Formulas.austerityBowAttack)
				if skill==const.Skills.Bow and vars.AusterityMode then
					row=MawCore.Formulas.austerityBowAttack
				end
				local bonus=row[m]*s
				if i~=2 then
					meleeAttack=math.max(meleeAttack, bonus)
				else
					tab[44]=tab[44]+bonus
				end
			end
			if i==2 and m>=4 then --remove vanilla calculation
				tab[46]=tab[46]-s
				tab[47]=tab[47]-s
			end
		end
		local s,m = SplitSkill(pl:GetSkill(const.Skills.Dodging))
		if (i==3 and item==nil and m>=1) or (m>=3 and item and item:T().Skill==9) then
			tab[10]=tab[10]+skillAC[const.Skills.Dodging][m]*s
		end
	end
	tab[40]=tab[40]+meleeAttack
end

--phase 2: armsmaster attack, bare-hand unarmed rows, hammerhand; returns
--whether the unarmed rows applied (used by the damage multipliers)
local function addMiscAttack(pl, tab)
	--armsmaster attack
	local s,m = SplitSkill(pl:GetSkill(const.Skills.Armsmaster))
	if m>0 and MawArmsmasterApplies(pl) then
		tab[40]=tab[40]+armsmasterSkill.Attack[m]*s
	end
	--unarmed
	local s,m = SplitSkill(pl:GetSkill(const.Skills.Unarmed))
	local s1,m1 = SplitSkill(pl:GetSkill(const.Skills.Staff))
	local unarmed=false
	if (m>=1 and not pl:GetActiveItem(0) and not pl:GetActiveItem(1)) or (m1>=4 and pl:GetActiveItem(1) and pl:GetActiveItem(1):T().Skill==0 ) then
		if m>0 then
			tab[40]=tab[40]+skillAttack[const.Skills.Unarmed][m]*s
			tab[41]=tab[41]+skillDamage[const.Skills.Unarmed]*s
			tab[42]=tab[42]+skillDamage[const.Skills.Unarmed]*s
			tab[43]=tab[43]+skillDamage[const.Skills.Unarmed]*s
			unarmed=true
		end
	end
	local buff=pl.SpellBuffs[6]
	if buff.ExpireTime>Game.Time and vars.MAWSETTINGS.buffRework~="ON" then --hammerhand buff
		tab[41]=tab[41]+buff.Power
		tab[42]=tab[42]+buff.Power
		tab[43]=tab[43]+buff.Power
	end
	return unarmed
end

--phase 2: weapon skill turns weapon attack into AC/resistances (as a %,
--not flat) and collects the life leech sources
local function addWeaponACRes(pl, index, tab)
	--vampiric code
	lifeLeech=lifeLeech or {}
	lifeLeech[index]=lifeLeech[index] or {}
	lifeLeech[index]["Melee"]=0
	lifeLeech[index]["Ranged"]=0
	lifeLeech[index]["Spell"]=0
	--Vampiric enchants do not stack with themselves, so they are FLAGS; the
	--artifact drain (Hades) adds. Collected first and applied once after the
	--loop, or the result would depend on which hand holds which: an enchant
	--assignment in a later slot used to erase the drain of an earlier one.
	local physVamp, spellVamp=false, false
	local artifactDrain=0
	for j=0,2 do
		local it=pl:GetActiveItem(j)
		if it then
			local skill=GetWeaponSkillFor(pl, it)
			if skillAC[skill] or skillResistance[skill] then
				local s,m=SplitSkill(pl:GetSkill(skill))
				s=s+10
				local attack = GetWeaponDamageRows(it)
				local bonusBase = MawCore.Formulas.skillFloorValue(round(attack))
				local bonusAC = round(skillAC[skill][m]*bonusBase/100*s)
				local bonusRes = round(skillResistance[skill][m]*bonusBase/100*s)
				tab[10]=tab[10]+bonusAC
				if skill~=0 then
					for v=11,16 do
						tab[v]=tab[v]+bonusRes
					end
				end
			end
			if it.Bonus2==16 or it.Bonus2==41 then
				physVamp=true
				--16 is the greater vampirism: it leeches the magical side too
				if it.Bonus2==16 then
					spellVamp=true
				end
			elseif it.Bonus2==40 then
				spellVamp=true
			end
			--negative leech artifacts (Hades) drain a share of physical damage
			if artifactLeech and artifactLeech[it.Number] then
				artifactDrain=artifactDrain+artifactLeech[it.Number]
			end

		end
	end
	if physVamp then
		lifeLeech[index]["Melee"]=0.1
		lifeLeech[index]["Ranged"]=0.05
	end
	if spellVamp then
		lifeLeech[index]["Spell"]=0.1
	end
	lifeLeech[index]["Melee"]=lifeLeech[index]["Melee"]+artifactDrain
	if vars.MAWSETTINGS.buffRework=="ON" and getBuffSkill(91)>0 then
		lifeLeech[index]["Melee"]=lifeLeech[index]["Melee"]+0.05
		lifeLeech[index]["Ranged"]=lifeLeech[index]["Ranged"]+0.025
		lifeLeech[index]["Spell"]=lifeLeech[index]["Spell"]+0.025
	end
	if Game.CharacterPortraits[pl.Face].Race==const.Race.Vampire then
		local mult=1
		if pl.Class==40 or pl.Class==41 then
			mult=2
		end
		lifeLeech[index]["Melee"]=lifeLeech[index]["Melee"]+0.05*mult
		lifeLeech[index]["Ranged"]=lifeLeech[index]["Ranged"]+0.025*mult
		lifeLeech[index]["Spell"]=lifeLeech[index]["Spell"]+0.025*mult
	end
	if table.find(dkClass, pl.Class) then
		local blood=MawCore.Formulas.dkBloodLeech
		lifeLeech[index]["Melee"]=lifeLeech[index]["Melee"]+blood
		lifeLeech[index]["Ranged"]=lifeLeech[index]["Ranged"]+blood/2
	end
end

--phase 2: every equipped staff in the party adds resistances to everyone
local function addStaffPartyRes(tab)
	local bonusRes=0
	for i=0, Party.High do
		local it=Party[i]:GetActiveItem(1)
		if it then
			local txt=it:T()
			local skill=txt.Skill
			if skill==0 then
				local s,m=SplitSkill(Party[i]:GetSkill(const.Skills.Staff))
				s=s+10
				local attack = GetWeaponDamageRows(it)
				local bonusBase = MawCore.Formulas.skillFloorValue(round(attack))
				bonusRes = bonusRes + round(skillResistance[skill][m]*bonusBase/100*s)
			end
		end
	end
	for v=11,16 do
		tab[v]=tab[v]+bonusRes
	end
end

--phase 2: might / heroism / unarmed-buff / shaman-spirit multipliers on the
--damage rows
local function applyDamageMultipliers(pl, tab, unarmed)
	local might=tab[1]+pl.MightBase+pl.MightBonus+Party.SpellBuffs[2].Power
	local mightEffect=Game.GetStatisticEffect(might)
	local mightMult=GetMightDamageMultiplier(might, pl.LevelBase)
	local bonusDamage=mightEffect+Party.SpellBuffs[const.PartyBuff.Heroism].Power
	local heroismMult=0
	local unarmedMult=0
	if vars.MAWSETTINGS.buffRework=="ON" then
		bonusDamage=mightEffect
		if Party.SpellBuffs[9].ExpireTime>=Game.Time or potionBuffActive(pl, const.Spells.Heroism) then
			local s,m=getBuffSkill(51, pl)
			heroismMult=GetBuffMultiplier(const.Spells.Heroism, s, m)
		end
		if pl.SpellBuffs[6].ExpireTime>=Game.Time and unarmed then
			local s,m=getBuffSkill(73)
			unarmedMult=GetBuffMultiplier(const.Spells.Hammerhands, s, m)
		end
	end
	local shamanSpiritMult=0
	if table.find(shamanClass, pl.Class) then
		local s=SplitSkill(pl.Skills[const.Skills.Spirit])
		shamanSpiritMult=MawCore.Formulas.shamanSpiritMult(s)
	end

	tab[42]=tab[42]+(tab[42]+bonusDamage)*mightMult
	tab[42]=tab[42]+(tab[42]+bonusDamage)*heroismMult
	tab[42]=tab[42]+(tab[42]+bonusDamage)*unarmedMult
	tab[42]=tab[42]+(tab[42]+bonusDamage)*shamanSpiritMult

	tab[43]=tab[43]+(tab[43]+bonusDamage)*mightMult
	tab[43]=tab[43]+(tab[43]+bonusDamage)*heroismMult
	tab[43]=tab[43]+(tab[43]+bonusDamage)*unarmedMult
	tab[43]=tab[43]+(tab[43]+bonusDamage)*shamanSpiritMult

	tab[46]=tab[46]+(tab[46]+bonusDamage)*mightMult
	tab[47]=tab[47]+(tab[47]+bonusDamage)*mightMult
end

function itemStats(index)
	if index==-1 or index==nil then
		return 0
	end
	local id=0
	for i=0,Party.High do
		if Party[i]:GetIndex()==index then
			id=i
		end
	end
	if id>Party.High then return end
	local pl=Party[id]
	buildSets()

	local tab={}
	for i=1,50 do
		tab[i]=0
	end
	--used for armor skill
	shieldAC=0
	armorAC=0
	vars.normalEnchantResistance=vars.normalEnchantResistance or {}
	vars.normalEnchantResistance[index]={}
	for i=11,16 do
		vars.normalEnchantResistance[index][i]=0
	end
	--iterate once for legendaries
	vars.legendaries=vars.legendaries or {}
	vars.legendaries[index]={}
	for it in pl:EnumActiveItems() do
		if HasLegendaryAffix(it) then
			table.insert(vars.legendaries[index], GetLegendaryAffix(it))
		end
	end

	--phase 1: collect everything that does not depend on effective skills
	local gotShieldEnchant=false
	for it in pl:EnumActiveItems() do
		updateCelestialItem(it,pl)
		--maxcharges fix for moon cloak
		if it.Number==1349 or it.Number==1350 then
			it.MaxCharges=0
		end
		local txt=it:T()
		collectArmorAC(pl, index, it, txt, tab)
		if it.Bonus>0 then
			collectEnchant(index, it, it.Bonus, it.BonusStrength, tab, false)
		end
		if HasEnc2(it) then
			local bonus,power=GetEnc2(it)
			collectEnchant(index, it, bonus, power, tab, true)
		end
		collectEquipEffects(index, it, tab)
		collectArtifactBonuses(pl, index, it, tab)
		if it.Bonus2==36 then
			gotShieldEnchant=true
		end
	end
	--special enchant
	vars.shieldEnchant=vars.shieldEnchant or {}
	vars.shieldEnchant[index]=gotShieldEnchant

	--PUBLISH: from here on pl:GetSkill sees the just-collected item skill
	--bonuses instead of the previous snapshot's
	plItemsStats[index]=tab

	--phase 2: everything computed from effective skills
	local floorPaid={}
	for it in pl:EnumActiveItems() do
		addWeaponRows(pl, index, it, it:T(), tab, floorPaid)
	end
	addBless(pl, tab)
	addArmorSkillAC(pl, tab)
	applyDragonMult(pl, tab)
	local enduranceStatBuff=addBuffStats(pl, tab)
	addLuckRes(pl, tab)
	addAccuracyAttack(pl, tab)
	addHP(pl, id, tab, enduranceStatBuff)
	addMana(pl, tab)
	addSlotAttackRows(pl, tab)
	local unarmed=addMiscAttack(pl, tab)
	--necessary to load attack speed and damage multiplier
	pl:GetAttackDelay()
	pl:GetAttackDelay(true)
	addWeaponACRes(pl, index, tab)
	addStaffPartyRes(tab)
	applyDamageMultipliers(pl, tab, unarmed)
	return tab
end

equipSpellMap={
	[30] = const.Skills.Fire,
	[26] = const.Skills.Air,
	[34] = const.Skills.Water,
	[29] = const.Skills.Earth,
	[33] = const.Skills.Spirit,
	[32] = const.Skills.Mind,
	[27] = const.Skills.Body,
	[31] = const.Skills.Light,
	[28] = const.Skills.Dark,
}
--reverse map: skill -> plItemsStats slot; the GetSkill hook runs constantly,
--so no table.find there
equipSpellSlot={}
for slot, skill in pairs(equipSpellMap) do
	equipSpellSlot[skill]=slot
end

meditationBonusItemMap={38,47,55,66}

statMap={
	[const.Stats.FireMagic]=30,
	[const.Stats.AirMagic]=26,
	[const.Stats.WaterMagic]=34,
	[const.Stats.EarthMagic]=29,
	[const.Stats.SpiritMagic]=33,
	[const.Stats.MindMagic]=32,
	[const.Stats.BodyMagic]=27,
	[const.Stats.LightMagic]=31,
	[const.Stats.DarkMagic]=28,
	[const.Stats.MeleeAttack]=40,
	[const.Stats.MeleeDamageBase]=41,
	[const.Stats.MeleeDamageMin]=42,
	[const.Stats.MeleeDamageMax]=43,
	[const.Stats.RangedAttack]=44,
	[const.Stats.RangedDamageBase]=45,
	[const.Stats.RangedDamageMin]=46,
	[const.Stats.RangedDamageMax]=47,
	
}

--------------------------------
---- Artifact power budgets
--
-- The system, and why a coefficient instead of a number: MawCore/Artifacts.lua.
-- One point of coefficient = one enchant of a perfectly rolled Epic, on this
-- slot, at this level. A whole artifact is worth Artifacts.Slots of them.
--
--   artifactPower[504] = {
--       [const.Stats.Might]     = 2,
--       [const.Stats.Endurance] = 1,
--       Skills = { [const.Skills.Armsmaster] = 0.5 },
--       Flat   = { [const.Stats.FireResistance] = 65000 },	--not a budget
--       baseStatMultiplier = 1.2,	--weapon damage / armor AC, 1 = like the Epic
--   }
--
-- An id with no entry has no bonuses, which is not the same as having no
-- budget: every artifact is on this system, and the base damage/AC it carries
-- comes from its item level either way.
artifactPower={}

-- Converted from the old artifactStatsBonus/artifactSkillBonus numbers by
-- keeping each artifact's INTERNAL split and renormalising its upside to 3.
-- A skill point was priced at 10 stat points, which is the ratio the old
-- tables used. Drawbacks kept the same exchange rate as the upside they sit
-- next to, so an artifact that gave up a lot still gives it up.

-- Ogre's Hammer
artifactPower[500] = {	[const.Stats.Accuracy] = 3}
-- Sword of Might
artifactPower[501] = {	[const.Stats.Might] = 3}
artifactPower[502] = {	[const.Stats.AirResistance] = 1.76,
						Skills = {	[const.Skills.Armsmaster] = 1.24}}
artifactPower[503] = {	[const.Stats.Endurance] = 1.5,
						[const.Stats.Luck] = 1.5}
artifactPower[504] = {	[const.Stats.Might] = 1.5,
						Skills = {	[const.Skills.Axe] = 1.5}}
artifactPower[505] = {	[const.Stats.FireResistance] = 3}
artifactPower[506] = {	[const.Stats.Endurance] = 1.5,
						[const.Stats.FireResistance] = 1.5}
artifactPower[507] = {	[const.Stats.Might] 		= 0.43,
						[const.Stats.Intellect] 	= 0.43,
						[const.Stats.Personality] 	= 0.43,
						[const.Stats.Speed] 		= 0.43,
						[const.Stats.Accuracy]		= 0.43,
						[const.Stats.Endurance] 	= 0.43,
						[const.Stats.Luck]			= 0.43}
artifactPower[509] = {	[const.Stats.Personality] = 3}
artifactPower[510] = {	[const.Stats.Might] = 1.5,
						[const.Stats.Endurance] = 1.5}
artifactPower[512] = {	[const.Stats.Accuracy] = 1.67,
						Skills = {	[const.Skills.Bow] = 1.33}}
artifactPower[513] = {	[const.Stats.Endurance] = 3}
artifactPower[514] = {	[const.Stats.Might] 		= 0.5,
						[const.Stats.Intellect] 	= 0.5,
						[const.Stats.Personality] 	= 0.5,
						[const.Stats.Speed] 		= 0.5,
						[const.Stats.Accuracy]		= 0.5,
						[const.Stats.Endurance] 	= 0.5,
						[const.Stats.Luck]			= 0.5,
						[const.Stats.FireResistance]	= 0.75,
						[const.Stats.AirResistance]		= 0.75,
						[const.Stats.WaterResistance]	= 0.75,
						[const.Stats.EarthResistance]	= 0.75,
						[const.Stats.MindResistance]	= 0.75,
						[const.Stats.BodyResistance]	= 0.75}
artifactPower[515] = {	[const.Stats.Speed] = 1,
						[const.Stats.Accuracy] = 1,
						[const.Stats.ArmorClass] = 1}
artifactPower[517] = {	[const.Stats.Speed] = 1,
						Skills = {	[const.Skills.Bow] = 1,
									[const.Skills.Armsmaster] = 1}}
artifactPower[518] = {	[const.Stats.Speed] = 2,
						[const.Stats.Endurance] = 1}
artifactPower[519] = {	[const.Stats.FireResistance]	= 2,
						[const.Stats.AirResistance]		= 2,
						[const.Stats.WaterResistance]	= 2,
						[const.Stats.EarthResistance]	= 2}
artifactPower[520] = {	[const.Stats.Personality] = 1,
						[const.Stats.Intellect] = 1,
						[const.Stats.Endurance] = 1}
artifactPower[521] = {	[const.Stats.Intellect] = 3}
artifactPower[522] = {	[const.Stats.Intellect] = 1.2,
						[const.Stats.FireResistance]	= 0.6,
						[const.Stats.AirResistance]		= 0.6,
						[const.Stats.WaterResistance]	= 0.6,
						[const.Stats.EarthResistance]	= 0.6,
						[const.Stats.MindResistance]	= 0.6,
						[const.Stats.BodyResistance]	= 0.6}
artifactPower[523] = {	[const.Stats.Speed] = 3,
						[const.Stats.WaterResistance] = -1.5,
						[const.Stats.Personality] = -0.45}
artifactPower[524] = {	[const.Stats.Speed] = 1.5,
						[const.Stats.Accuracy] = 1.5,
						[const.Stats.ArmorClass] = -0.43}
artifactPower[525] = {	[const.Stats.Accuracy] = 3,
						[const.Stats.Speed] = -0.5}
artifactPower[526] = {	[const.Stats.Might] = 1.5,
						[const.Stats.Accuracy] = 1.5,
						[const.Stats.Personality] = -1.07,
						[const.Stats.Intellect] = -1.07}
artifactPower[527] = {	[const.Stats.Might] = 3,
						[const.Stats.Luck] = -1.5}
artifactPower[528] = {	[const.Stats.WaterResistance] = 3,
						[const.Stats.FireResistance] = -0.86}
artifactPower[529] = {	[const.Stats.Might] = 1.5,
						[const.Stats.Accuracy] = 1.5}
-- Staff of Elements: its four spell schools are the item, the AC is the price
artifactPower[530] = {	[const.Stats.ArmorClass] = -1.2}
artifactPower[531] = {	[const.Stats.Accuracy] = 2.14,
						[const.Stats.ArmorClass] = -0.43,
						Skills = {	[const.Skills.Bow] = 0.86}}
artifactPower[532] = {	[const.Stats.Might] = 1.5,
						[const.Stats.Speed] = 1.5}
artifactPower[533] = {	[const.Stats.Intellect] = 1.5,
						[const.Stats.Personality] = 1.5,
						[const.Stats.MindResistance] = -1.07,
						[const.Stats.BodyResistance] = -1.07}
artifactPower[534] = {	[const.Stats.Endurance] = 3,
						[const.Stats.Luck] = -0.9}
artifactPower[535] = {	[const.Stats.Intellect] = 1.64,
						[const.Stats.Endurance] = -0.55,
						Skills = {	[const.Skills.Alchemy] = 1.36}}
artifactPower[536] = {	[const.Stats.Luck] = 3,
						[const.Stats.Personality] = -1.5}
artifactPower[537] = {	[const.Stats.Might] = 3,
						[const.Stats.Accuracy] = -0.75,
						[const.Stats.ArmorClass] = -0.38}
-- Cycle of life
artifactPower[543] = {	[const.Stats.Endurance] = 3}

-- Puck
artifactPower[1302] = {	[const.Stats.Speed] = 3}
-- Iron Feather
artifactPower[1303] = {	[const.Stats.Might] = 2,
						[const.Stats.Speed] = 1}
-- Wallace
artifactPower[1304] = {	[const.Stats.Personality] = 0.86,
						Skills = {	[const.Skills.Armsmaster] = 2.14,
									[const.Skills.Sword] = 1}}
-- Corsair
artifactPower[1305] = {	[const.Stats.Luck] = 1.33,
						Skills = {	[const.Skills.Sword] = 1.67}}
-- Governor's Armor
artifactPower[1306] = {	[const.Stats.Might] 		= 0.43,
						[const.Stats.Intellect] 	= 0.43,
						[const.Stats.Personality] 	= 0.43,
						[const.Stats.Speed] 		= 0.43,
						[const.Stats.Accuracy]		= 0.43,
						[const.Stats.Endurance] 	= 0.43,
						[const.Stats.Luck]			= 0.43}
-- Yoruba
artifactPower[1307] = {	[const.Stats.Endurance] = 1.5,
						[const.Stats.ArmorClass] = 1.5}
-- Splitter: fire immunity is a threshold, not a budget -- see Flat
artifactPower[1308] = {	Flat = {	[const.Stats.FireResistance] = 65000}}
-- Charele
artifactPower[1311] = {	Skills = {	[const.Skills.Spear] = 3}}
-- Ullyses
artifactPower[1312] = {	[const.Stats.Accuracy] = 2,
						[const.Stats.WaterResistance] = 1}
-- Hands of the Master
artifactPower[1313] = {	Skills = {	[const.Skills.Unarmed] = 1.5,
									[const.Skills.Dodging] = 1.5}}
-- Seven League Boots
artifactPower[1314] = {	[const.Stats.Speed] = 1.5,
						[const.Stats.Personality] = 1.5}
-- Mash
artifactPower[1316] = {	[const.Stats.Might] = 3,
						[const.Stats.Intellect] = -0.8,
						[const.Stats.Personality] = -0.8,
						[const.Stats.Speed] = -0.8}
-- Ethric's Staff
artifactPower[1317] = {	Skills = {	[const.Skills.Meditation] = 3}}
-- Hareck's Leather
artifactPower[1318] = {	[const.Stats.Luck] = 1.5,
						[const.Stats.FireResistance] 	= -0.3,
						[const.Stats.AirResistance] 	= -0.3,
						[const.Stats.WaterResistance] 	= -0.3,
						[const.Stats.EarthResistance] 	= -0.3,
						[const.Stats.MindResistance] 	= -0.3,
						[const.Stats.BodyResistance] 	= -0.3,
						Skills = {	[const.Skills.Dagger] = 0.75,
									[const.Skills.Unarmed] = 0.75}}
-- Old Nick
artifactPower[1319] = {	[const.Stats.Luck] = 1.5,
						Skills = {	[const.Skills.Dagger] = 1.5}}
-- Amuck
artifactPower[1320] = {	[const.Stats.Might] = 1.5,
						[const.Stats.Endurance] = 1.5,
						[const.Stats.ArmorClass] = -0.23}
-- Glory shield
artifactPower[1321] = {	[const.Stats.BodyResistance] = -1.2,
						[const.Stats.MindResistance] = -1.2,
						Skills = {	[const.Skills.Shield] = 3}}
-- Kelebrim
artifactPower[1322] = {	[const.Stats.Endurance] = 2,
						[const.Stats.ArmorClass] = 2,
						[const.Stats.EarthResistance] = -1.8}
-- Taledon's Helm
artifactPower[1323] = {	[const.Stats.Might] = 1.5,
						[const.Stats.Personality] = 1.5,
						[const.Stats.Luck] = -1.33}
-- Scholar's Cap
artifactPower[1324] = {	Skills = {	[const.Skills.Learning] = 1.5,
									[const.Skills.Meditation] = 1.5}}
-- Phynaxian Crown
artifactPower[1325] = {	[const.Stats.Personality] = 0.69,
						[const.Stats.WaterResistance] = 2.31,
						[const.Stats.ArmorClass] = -0.46}
-- Titan's Belt
artifactPower[1326] = {	[const.Stats.Might] = 3,
						[const.Stats.Speed] = -1.04}
-- Twilight
artifactPower[1327] = {	[const.Stats.Speed] = 1.5,
						[const.Stats.Luck] = 1.5,
						[const.Stats.FireResistance] = -0.9,
						[const.Stats.AirResistance] = -0.9,
						[const.Stats.WaterResistance] = -0.9,
						[const.Stats.EarthResistance] = -0.9,
						[const.Stats.MindResistance] = -0.9,
						[const.Stats.BodyResistance] = -0.9}
-- Ania Selving
artifactPower[1328] = {	[const.Stats.Accuracy] = 2.25,
						[const.Stats.ArmorClass] = -0.38,
						Skills = {	[const.Skills.Bow] = 0.75}}
-- Justice
artifactPower[1329] = {	[const.Stats.Speed] = -1.2}
-- Mekorig's hammer
artifactPower[1330] = {	[const.Stats.Might] = 3,
						[const.Stats.AirResistance] = -4}
-- Hermes's Sandals
artifactPower[1331] = {	[const.Stats.Speed] = 1.2,
						[const.Stats.Accuracy] = 0.6,
						[const.Stats.AirResistance] = 1.2}
-- Cloak of the sheep
artifactPower[1332] = {	[const.Stats.Intellect] = -0.6,
						[const.Stats.Personality] = -0.6}
-- Elfbane
artifactPower[1333] = {	[const.Stats.Speed] = 3}
-- Mind's Eye
artifactPower[1334] = {	[const.Stats.Intellect] = 1.5,
						[const.Stats.Personality] = 1.5}
-- Elven Chainmail
artifactPower[1335] = {	[const.Stats.Speed] = 1.5,
						[const.Stats.Accuracy] = 1.5}
-- Forge Gauntlets
artifactPower[1336] = {	[const.Stats.Might] = 0.75,
						[const.Stats.Endurance] = 0.75,
						[const.Stats.FireResistance] = 1.5}
-- Hero's belt
artifactPower[1337] = {	[const.Stats.Might] = 1.13,
						Skills = {	[const.Skills.Armsmaster] = 1.88}}
-- Lady's Escort ring
artifactPower[1338] = {	[const.Stats.FireResistance]	= 1,
						[const.Stats.AirResistance]		= 1,
						[const.Stats.WaterResistance]	= 1,
						[const.Stats.EarthResistance]	= 1,
						[const.Stats.MindResistance]	= 1,
						[const.Stats.BodyResistance]	= 1}
-- Thor
artifactPower[2021] = {	[const.Stats.Might] = 2,
						[const.Stats.AirResistance] = 1}
-- Conan
artifactPower[2022] = {	[const.Stats.Accuracy] = 1.5,
						[const.Stats.Endurance] = 1.5}
-- Excalibur
artifactPower[2023] = {	[const.Stats.Might] = 3}
-- Merlin
artifactPower[2024] = {	[const.Stats.Intellect] = 0.82,
						[const.Stats.Personality] = 0.82,
						[const.Stats.SP] = 1.36}
-- Percival
artifactPower[2025] = {	[const.Stats.Speed] = 3}
-- Galahad
artifactPower[2026] = {	[const.Stats.Might] = 1.5,
						[const.Stats.Endurance] = 1.5}
-- Pellinore
artifactPower[2027] = {	[const.Stats.HP] = 1.5,
						[const.Stats.Endurance] = 1.5}
-- Valeria
artifactPower[2028] = {	[const.Stats.Accuracy] = 1.5,
						[const.Stats.Speed] = 1.5}
-- Arthur
artifactPower[2029] = {	[const.Stats.Might] = 0.25,
						[const.Stats.Intellect] = 0.25,
						[const.Stats.Personality] = 0.25,
						[const.Stats.Endurance] = 0.25,
						[const.Stats.Accuracy] = 0.25,
						[const.Stats.Speed] = 0.25,
						[const.Stats.Luck] = 0.25,
						[const.Stats.SP] = 1.25}
-- Pendragon
artifactPower[2030] = {	[const.Stats.Luck] = 0.86,
						Skills = {	[const.Skills.Dagger] = 0.71,
									[const.Skills.Dodging] = 1.43}}
-- Lucius
artifactPower[2031] = {	[const.Stats.Speed] = 1.5,
						[const.Stats.Luck] = 1.5}
-- Guinevere
artifactPower[2032] = {	[const.Stats.SP] = 3}
-- Igraine
artifactPower[2033] = {	[const.Stats.SP] = 1.5,
						[const.Stats.Personality] = 1.5}
-- Morgan
artifactPower[2034] = {	[const.Stats.SP] = 1.5,
						[const.Stats.Intellect] = 1.5}
-- Hades
artifactPower[2035] = {	[const.Stats.Luck] = 1.13,
						[const.Stats.Accuracy] = 1.88}
-- Ares
artifactPower[2036] = {	[const.Stats.Might] = 1.5,
						[const.Stats.FireResistance] = 1.5}
-- Poseidon
artifactPower[2037] = {	[const.Stats.Might] = 1,
						[const.Stats.Endurance] = 1,
						[const.Stats.Accuracy] = 1,
						[const.Stats.Speed] = -0.25,
						[const.Stats.ArmorClass] = -0.25}
-- Cronos
artifactPower[2038] = {	[const.Stats.Endurance] = 3,
						[const.Stats.Luck] = -1.5}
-- Hercules
artifactPower[2039] = {	[const.Stats.Might] = 1.88,
						[const.Stats.Endurance] = 1.13,
						[const.Stats.Intellect] = -0.56}
-- Artemis
artifactPower[2040] = {	[const.Stats.FireResistance] = -0.6,
						[const.Stats.AirResistance] = -0.6,
						[const.Stats.WaterResistance] = -0.6,
						[const.Stats.EarthResistance] = -0.6}
-- Apollo
artifactPower[2041] = {	[const.Stats.FireResistance] = 0.92,
						[const.Stats.AirResistance] = 0.92,
						[const.Stats.WaterResistance] = 0.92,
						[const.Stats.EarthResistance] = 0.92,
						[const.Stats.MindResistance] = 0.92,
						[const.Stats.BodyResistance] = 0.92,
						[const.Stats.Luck] = 0.23,
						[const.Stats.Endurance] = -0.35}
-- Zeus
artifactPower[2042] = {	[const.Stats.Endurance] = 1,
						[const.Stats.Personality] = 1,
						[const.Stats.Luck] = 1,
						[const.Stats.Intellect] = -1}
-- Aegis
artifactPower[2043] = {	[const.Stats.Luck] = 3,
						[const.Stats.Speed] = -0.6}
-- Odin
artifactPower[2044] = {	[const.Stats.FireResistance] = 1.5,
						[const.Stats.AirResistance] = 1.5,
						[const.Stats.WaterResistance] = 1.5,
						[const.Stats.EarthResistance] = 1.5,
						[const.Stats.Speed] = -0.5}
-- Atlas
artifactPower[2045] = {	[const.Stats.Might] = 2,
						[const.Stats.Endurance] = 1,
						[const.Stats.Speed] = -1}
-- Hermes
artifactPower[2046] = {	[const.Stats.Speed] = 3,
						[const.Stats.Accuracy] = -0.86}
-- Aphrodite
artifactPower[2047] = {	[const.Stats.Personality] = 3,
						[const.Stats.Luck] = -1.2}
-- Athena
artifactPower[2048] = {	[const.Stats.Intellect] = 3,
						[const.Stats.Might] = -1.2}
-- Hera
artifactPower[2049] = {	[const.Stats.HP] = 1.2,
						[const.Stats.SP] = 1.2,
						[const.Stats.Luck] = 0.6,
						[const.Stats.Personality] = -0.6}

artifactHpRegen={509,520,1337,1331,1335,2027}
artifactSpRegen={513,1334,1331,2024,2032,2033,2034}

--artifact spells
ARTIFACT_SPELL_SKILL_BONUS=0.5
artifactSpellBonus={}
-- Eclipse
artifactSpellBonus[516] =	{16, 18, 17}
-- Crown of final Dominion
artifactSpellBonus[521] =	{20}
-- Staff of Elements
artifactSpellBonus[530] =	{12, 13, 14, 15}
-- Ring of Fusion
artifactSpellBonus[535] =	{14}
-- Seven League Boots
artifactSpellBonus[1314] =	{14}
-- Ruler's ring
artifactSpellBonus[1315] =	{17, 20}
-- Ethric's Staff
artifactSpellBonus[1317] =	{20}
-- Glory shield
artifactSpellBonus[1321] =	{16}
-- Taledon's Helm
artifactSpellBonus[1323] = {19}
-- Phynaxian Crown
artifactSpellBonus[1325] = {12}
-- Justice
artifactSpellBonus[1329] =	{17, 18}
-- Mekorig's hammer
artifactSpellBonus[1330] =	{16}
-- Ghost ring
artifactSpellBonus[1347] =	{16}
--faerie ring
artifactSpellBonus[1348] =	{13}
-- Guinevere
artifactSpellBonus[2032] =	{19, 20}
-- Igraine
artifactSpellBonus[2033] =	{16, 18, 17}
-- Morgan
artifactSpellBonus[2034] =	{12, 13, 14, 15}


--refresh stats
function events.AfterLoadMap()
	mawRefresh("all")
end
function events.Action(t)
	--if t.Action==110 or t.Action==115 or t.Action==133 then
		if Game.CurrentPlayer==-1 or Game.CurrentPlayer>Party.High then return end
		local id=Party[Game.CurrentPlayer]:GetIndex()
		RunNextTick(function()
			mawRefresh(id)
		end)
	--end
end
function mawRefresh(i)
	if i=="all" then
		for v=0,Party.High do
			local id=Party[v]:GetIndex()
			plItemsStats[id]=itemStats(id)
		end
		return
	end
	plItemsStats[i]=itemStats(i)
end

local stats={"Might", "Intellect", "Personality", "Endurance", "Accuracy", "Speed", "LUCK", "HP", "SP", "ArmorClass", "Fire", "Air", "Water", "Earth", "Mind", "Body"}
function mawPlayerBaseStats(index)
	local pl=Party[index]
	local tab=plItemsStats[index]
	--set all to 0
	for i=1,7 do
		tab[i]=pl[stats[i] .. "Base"] + pl[stats[i]  .. "Bonus"]
	end
	for i=8,9 do
		tab[i]=0
	end
	tab[10]=pl[ArmorClassBonus]
	for i=11,16 do
		tab[i]=pl[stats[i] .. "ResistanceBase"] + pl[stats[i]  .. "ResistanceBonus"]
	end
end


--randomize item shop

function events.KeyDown(t)
	--base numbers
	if t.Key==82 then
		refreshItems()
	end	
end

shopArmors={31,32,33,34,5}
--Austerity: each paid renew multiplies the shop's item level and its Uncommon..Epic and
--Ancient/Primordial odds by this, compounding; the count is per shop and resets when the
--shop restocks on its own (ShopItemsGenerated). The renew price is divided by the
--party's Merchant factor (zzzzzzMaw_ShopPrices.lua).
SHOP_RENEW_STEP = 1.2
function refreshItems()
	id=Game:GetCurrentHouse()
	if id==nil or id>=110 then return end
	local house=id
	if isRedone then
		if id>35 then
			id=id+2
		end
		if id>75 then
			id=id+2
		end
	end
	if Game.HouseScreen==2 then
		h=Game.ShopItems[id]
	elseif Game.HouseScreen==95 then
		h=Game.ShopSpecialItems[id]
	else 
		return
	end
	
	local currentWorld=TownPortalControls.MapOfContinent(Map.MapStatsIndex)
	local partyLevel=getPartyLevel(4)-math.min(vars.MMLVL[currentWorld]/2, 54)
	--calculate power
	local currentLevel=vars.MMLVL[currentWorld]
	strength=math.floor(currentLevel/18)+2
	strength=math.min(strength,5)
	partyLevel1=GetTier(partyLevel)
	cost=(partyLevel1+strength)^2*250
	if vars.AusterityMode and MawShopPrices then
		cost=math.max(1, round(cost/MawShopPrices.merchantFactor()))
	end
	if cost>Party.Gold then
		return
	else
		Party.Gold=Party.Gold-cost
	end
	--check for shop
	if not vars.shopType[id] then
		mawStoreShop()
	end
	local boost
	if vars.AusterityMode then
		vars.shopRenews=vars.shopRenews or {}
		local n=(vars.shopRenews[house] or 0)+1
		vars.shopRenews[house]=n
		boost=SHOP_RENEW_STEP^n
	end
	
	MawShopRenewBoost=boost
	local ok, err=pcall(function()
		for i=0,11 do
			if math.random(1,18)<currentLevel%18 then
				strength=math.min(strength+1,5)
			end
			if h[i].Number~=0 then
				itemType= h[i]:T().EquipStat
				if itemType==3 or itemType==4 then
					it=math.random(1,#shopArmors)
					h[i]:Randomize(strength, shopArmors[it])
				else
					rnd=math.random(1,#vars.shopType[id])
					h[i]:Randomize(strength, vars.shopType[id][rnd])
				end
				h[i].Identified = true
				Game.GuildItemIconPtr[i] = Game.IconsLod:LoadBitmapPtr(h[i]:T().Picture)
			end
		end
	end)
	MawShopRenewBoost=nil
	if not ok then
		error(err, 0)
	end
	if boost then
		Game.ShowStatusText(string.format("Shop renewed for %d gold: item level and rarity odds x%.2f", cost, boost))
	end
end

--get house info and fix broken prices
function events.ShopItemsGenerated(t)
	--a restock on its own ends the Austerity renew boost for this shop
	if vars.shopRenews then
		vars.shopRenews[t.House]=nil
	end
	mawStoreShop()
end

--attempt to fix price overflow, apparently due to gm merchant
function events.GetMerchantTotalSkill(t)
	if merchantFix then
		t.Result=100
	end
end


function mawStoreShop()

	--broken price fix (Austerity: zzzzzzMaw_ShopPrices.lua prices the shops instead)
	id=Game:GetCurrentHouse()
	merchantFix=false
	for i=0,Party.High do
		s,m=SplitSkill(Party[i].Skills[const.Skills.Merchant])
		if (s>15 or m>=4) and not vars.AusterityMode then
			Game.Houses[id].Val=1
			merchantFix=true
		end
	end
	if Game.HouseScreen==2 or Game.HouseScreen==95 then
		Game.ShowStatusText("Press R to refresh new items (20000 gold)") --not working
	else 
		return
	end
	if id>133 then return end
	if isRedone then
		if id>35 then
			id=id+2
		end
		if id>75 then
			id=id+2
		end
	end
	--check item types to determine what shop is this
	h=Game.ShopSpecialItems[id]
	s=Game.ShopItems[id]
	vars.shopType={}
	vars.shopType[id]={}
	for i=0,11 do
		itemType=h[i]:T().EquipStat
		if h[i].Number>0 and itemType~=3 and itemType~=4 and itemType~=19 then
			itemType=h[i]:T().EquipStat+1
			if not table.find(vars.shopType[id],itemType) then
				table.insert(vars.shopType[id],itemType)
			end
		end
		itemType=s[i]:T().EquipStat
		if s[i].Number>0 and itemType~=3 and itemType~=4 and itemType~=19 then
			itemType=s[i]:T().EquipStat+1
			if not table.find(vars.shopType[id],itemType) then
				table.insert(vars.shopType[id],itemType)
			end
		end
	end
end

--maw artifact scaling calculation
function artifactPowerMult(level, isAC, customLevel)
	if customLevel>=1 then
		level = math.max(customLevel * 1.5, customLevel + 50)
	end
	local bol=math.max(Game.BolsterAmount, 100)
	bol=(bol/100-1)/20+1
	--[[
	if vars.insanityMode then
		bol=bol*4/3
	end
	]]
	local cap=550
	if vars.madnessMode then
		cap=900
	end
	if customLevel>=1 then
		cap=1500
	end
	local mult=(math.min(level,cap)/200+0.75)*bol
	if isAC then
		mult=(math.min(level,cap)/(250)+0.75)*bol
	end
	return mult
end

playerToPartyBuff={
	[0]=0,
	[2]=1,
	[3]=4,
	[5]=6,
	[8]=9,
	[9]=12,
	[14]=15,
	[15]=2,
	[16]=2,
	[17]=2,
	[18]=2,
	[19]=2,
	[20]=2,
	[21]=2,
	[22]=17,
}
statToPlayerbuff={
	[10]=0,
	[15]=2,
	[13]=3,
	[11]=5,
	[27]=8,
	[28]=8,
	[14]=9,
	[9]=14,
	[4]=15,
	[3]=16,
	[1]=17,
	[6]=18,
	[0]=19,
	[2]=20,
	[5]=21,
	[12]=22,
}

--
function events.CalcStatBonusByItems(t)
	if statToPlayerbuff[t.Stat] then
		local stat1=statToPlayerbuff[t.Stat]
		if t.Player.SpellBuffs[stat1].Skill==5 then
			return 
		end
		local power1=t.Player.SpellBuffs[stat1].Power
		local stat2=playerToPartyBuff[stat1]
		local power2=Party.SpellBuffs[stat2].Power
		if power1>=power2 then
			t.Player.SpellBuffs[stat1].Power=t.Player.SpellBuffs[stat1].Power-power2
			t.Player.SpellBuffs[stat1].Skill=5
		else
			t.Player.SpellBuffs[stat1].Power=0
		end
	end
end

--items have an item level requirement
function events.CanWearItem(t)
	local it=Mouse.Item
	if vars.Mode==2 and not it.Identified then
		t.Available=false
	end
	if IsEnchantableItem(it) then 
		--check if equippable
		local plLvl=Party[t.PlayerId].LevelBase
		if plLvl<GetLevelRquirement(it) then
			t.Available=false
		end
	end	
end

--chests blocked if trapped
function events.CanOpenChest(t)
	if vars.Mode==2 then
		if Map.Chests[t.ChestId].Trapped then return end
		local skillRequired=Game.MapStats[Map.MapStatsIndex].Lock
		if skillRequired>=4 then 
			skillRequired=skillRequired*2
		end
		t.CanOpen=false
		for i=0,Party.High do
			local s, m = SplitSkill(Party[i]:GetSkill(const.Skills.DisarmTraps))
			local skill=s*m
			if m>=4 or skill>=skillRequired then
				t.CanOpen=true
			end
		end
		if not t.CanOpen then
			local id=Game.CurrentPlayer
			if id<0 or id>Party.High then
				id=0
			end
			evt.FaceAnimation(id,const.FaceAnimation.DoorLocked)
			Game.ShowStatusText("Not enough disarm skill")
		end
	end
end

--[[remove repair/identify from shops
function events.GetShopItemTreatment(t)
	if vars.Mode==2 then
		if t.Action=="identify" or t.Action=="repair" then
			t.Result=0
		end
	end
end
function events.CanShopOperateOnItem(t)
	if vars.Mode==2 then
		if t.Action=="identify" or t.Action=="repair" then
			t.Result=false
		end
	end
end
]]
--increase prices (Austerity: zzzzzzMaw_ShopPrices.lua prices identify and repair instead)
local houseValues={}
function events.GetShopItemTreatment(t)
	if vars.AusterityMode then
		return
	end
	local id=GetCurrentHouse()
	Game.Houses[id].Val=houseValues[id] or Game.Houses[id].Val
	if vars.Mode==2 then
		if t.Action=="identify" or t.Action=="repair" then
			houseValues[id]=houseValues[id] or Game.Houses[id].Val
			if t.Action=="identify" then
				Game.Houses[id].Val=t.Item:T().IdRepSt^2
			else
				Game.Houses[id].Val=5
			end
		end
	end
end

--convert gems, from lower to highest
--NAMES
local craftingNames={"Lunar Shard", "Fire Topaz", "Amethyst Chunk", "Amber Droplet", "Royal Amethyst", "Gemcutter's Ruby", "Solarstone", "Erudite Crystal", "Erathian Sapphire", "Queen's Diamond","Ascended Lunar Shard", "Ascended Topaz", "Ascended Amethyst", "Ascended Amber", "Ascended Purple Amethyst", "Ascended Ruby", "Ascended Solarstone", "Ascended Amber Droplet", "Ascended Sapphire", "Ascended Diamond"}

local function gemName(tier)
	if tier>GEM_ITEM_TIERS then
		return "Celestial " .. craftingNames[tier-GEM_ITEM_TIERS]
	end
	return craftingNames[tier]
end

local function isGemOfTier(it, tier)
	return it.Number>=1041 and it.Number<=1060 and GetGemTier(it)==tier
end

function events.KeyDown(t)
	if t.Key ~=85 then
		gemUpgrading=false
	end
    if Game.CurrentScreen == 7 and Game.CurrentCharScreen == 103 then
		if t.Key ==85 and gemUpgrading then
			gemUpgrading=false
			for i=1,GEM_TIERS-1 do
				local gemsFound=0
				for j=0,Party.High do
					local pl=Party[j]
					for k=1,pl.Items.High do
						if isGemOfTier(pl.Items[k], i) then
							gemsFound=gemsFound+1
						end
					end
				end
				
				if gemsFound>=3 then
					local gemsRemoved=0
					for j=0,Party.High do
						local pl=Party[j]
						for k=1,pl.Items.High do
							if isGemOfTier(pl.Items[k], i) then
								local cell=0
								while cell<126 and pl.Inventory[cell]~=k do
									cell=cell+1
								end
								if cell<126 then
									pl:RemoveFromInventory(cell)
								else
									pl.Items[k].Number=0
								end
								gemsRemoved=gemsRemoved+1
								if gemsRemoved==3 then
									evt.Add("Items",1041)
									SetGemTier(Mouse.Item,i+1)
									Game.ShowStatusText(string.format("%s created", gemName(i+1)))
									return
								end
							end
						end
					end
				end
			end
			
			Game.ShowStatusText("No gem to upgrade")
			return
		end
		
        if t.Key == 85 then -- "u" key
            gemUpgrading=true
            for i=1,GEM_TIERS-1 do
				local gemsFound=0
				for j=0,Party.High do
					local pl=Party[j]
					for k=1,pl.Items.High do
						if isGemOfTier(pl.Items[k], i) then
							gemsFound=gemsFound+1
						end
					end
				end
				if gemsFound>=3 then
					Game.ShowStatusText(string.format("Convert %s into %s? (U)",gemName(i), gemName(i+1)))
					return
				end
			end
			Game.ShowStatusText("No gem to upgrade")
			return
        end
    end
end
--[[
function events.Tick()
	Mouse.Item.MaxCharges=math.min(Mouse.Item.MaxCharges, 200)
end
]]

--vampiric aura and fire aura
fireAuraDamage={0.1,0.15,0.2,0.25,[0]=0}
--guaranteed damage per mastery when the weapon is too weak for the share
--above to beat it; doubled on two-handed weapons, same as the enchant floor
fireAuraMinDamage={3,6,12,24,[0]=0}
function calcFireAuraDamage(pl, it, res, speedMult, isSpell, calcType, hitCritMult)
	if vars.MAWSETTINGS.buffRework=="ON" and vars.mawbuff[4] then
		if not it or (it and it.Number==0) or (it and it:T().EquipStat>2) then return 0 end
		local s, m, level=getBuffSkill(4)
		local id=pl:GetIndex()
		--aura scales with the undamped item-level weapon damage; the flat base
		--every weapon shares is not part of that scale
		local levelDamage=GetWeaponLevelDamage(it)
		if isSpell and not MawCore.Formulas.austerity() then
			levelDamage=GetSpellLevelDamage(it)
		end
		local damage=levelDamage*fireAuraDamage[m]
		damage=math.max(damage, fireAuraMinDamage[m]*(IsTwoHandedWeapon(it) and 2 or 1))
		damage=damage*GetLegendary19Mult(pl)
		if calcType~="tooltip" and vars.legendaries and vars.legendaries[id] and table.find(vars.legendaries[id], 26) then
			if calcType=="damage" then
				damage=damage*(hitCritMult or 1)
			elseif calcType=="power" then
				if isSpell then
					critChance, critMult, success=getCritInfo(pl,"spell")
				else
					critChance, critMult, success=getCritInfo(pl)
				end
				damage=damage*(1+math.min(critChance,1)*(critMult-1))
			end
		end
		local res=res or 0
		damage=damage/2^(res/100)
		if speedMult then
			damage=damage*getItemRecovery(it, pl.LevelBase, GetWeaponSkillFor(pl, it))/100
		end
		return round(damage)
	else
		return 0
	end
end

function events.AfterLoadMap()
	if isRedone then
		if not mapvars.chestFix then
			mapvars.chestFix=true
			local name=Game.MapStats[Map.MapStatsIndex].Name
			local mapLevel=(mapLevels[name].Low+mapLevels[name].Mid+mapLevels[name].High)/3
			local lootLevel=math.max(math.min(math.floor(mapLevel/20)+1,6),2)
			for k=0,Map.Chests.High do
				for i=1,Map.Chests[k].Items.High do
					local it=Map.Chests[k].Items[i]
					if it.MaxCharges==0 then
						if IsBaseItemId(it.Number) then
							it:Randomize(lootLevel,it:T().EquipStat+1)
						end
					end
				end
			end
			for i=0,Map.Objects.High do
				local it=Map.Objects[i].Item
				if it.MaxCharges==0 then
					if IsBaseItemId(it.Number) then
						it:Randomize(lootLevel,it:T().EquipStat+1)
					end
				end
			end
		end
	end
end


function GetLevelRquirement(it)
	local itemType = it:T().EquipStat
	if itemType>11 then
		return 0
	end
	if IsCelestialItem(it) then
		return 1
	end
	local levelRequired=MawCore.ItemLevel.WearLevel(GetItemDropLevel(it), MawCore.ItemLevel.TierLevels(it.Number))

	if Game.BolsterAmount>=300 then
		levelRequired=levelRequired-6
	end
	if vars.Mode==2 then
		levelRequired=levelRequired-3
	end
	if vars.insanityMode then
		levelRequired=levelRequired-3
	end

	return math.max(1,math.floor(levelRequired))
end

equipSlotWeights = {
	[0] = {0.55,0.15,0.15,0.15}, --2h weapon
	[1] = {0.55,0.15,0.15,0.15}, --1h weapon
	[2] = {0.55,0.15,0.15,0.15}, --bow
	[3] = {0.4,0.2,0.2,0.2}, --chest
	[4] = {0.4,0.2,0.2,0.2}, --shield
	[5] = {0.25,0.25,0.25,0.25},  
	[6] = {0.25,0.25,0.25,0.25},   
	[7] = {0.25,0.25,0.25,0.25},  
	[8] = {0.25,0.25,0.25,0.25},    
	[9] = {0.25,0.25,0.25,0.25},   
	[10] = {0,0.3,0.3,0.3}, --ring
	[11] = {0,0.3,0.3,0.3}, --amulet
}

function GetItemEquipStat(it)
	if type(it)=="table" then
		itemId=it.Number
	else
		itemId=it
	end
	if itemId<=0 or itemId>Game.ItemsTxt.High then
		return -1
	end
	local equipStat=Game.ItemsTxt[itemId].EquipStat
	if table.find(twoHandedAxes, itemId) or table.find(halberdItems, itemId) then
		equipStat=1
	end
	return equipStat
end


function GetSlotMult(it)
	if type(it)=="table" then
		itemId=it.Number
	else
		itemId=it
	end
	if itemId<=0 or itemId>Game.ItemsTxt.High then
		return 1
	end
	local equipStat=GetItemEquipStat(itemId)
	local slotMult=slotMult[equipStat] or 1
	if equipStat==5 and Game.ItemsTxt[itemId].Mod2==0 then
		slotMult=slotMult*1.5
	end
	return slotMult
end

function events.GameInitialized2()
	for i=0, Game.Classes.SPStats.High do
		if Game.Classes.SPStats[i]>0 then
			Game.Classes.SPStats[i]=2
		end
	end
end

function GetItemSkill(it)
	local itemId
	if type(it)=="table" then
		itemId=it.Number
	else
		itemId=it
	end
	if table.find(twoHandedAxes, itemId) or table.find(oneHandedAxes, itemId) then
		return 3
	elseif table.find(halberdItems, itemId) then
		return const.Skills.Spear
	else
		return Game.ItemsTxt[itemId].Skill
	end
end

function GetWeaponSkillFor(pl, it)
	local skill=GetItemSkill(it)
	if skill==const.Skills.Spear and table.find(halberdItems, it.Number) then
		local spear, spearM=SplitSkill(pl:GetSkill(const.Skills.Spear))
		local axe, axeM=SplitSkill(pl:GetSkill(const.Skills.Axe))
		if axe>spear or (axe==spear and axeM>spearM) then
			return const.Skills.Axe
		end
	end
	return skill
end

--reroll potions
function events.LoadMap()
	for i=0, Map.Objects.High do
		local obj=Map.Objects[i]
		if obj.Item and obj.Item.Number>=264 and obj.Item.Number<=289 then
			obj.Item.Number=math.random(252, 263)
		end
	end
	for i=0, Map.Chests.High do
		local chest=Map.Chests[i]
		for j=1, chest.Items.High do
			if chest.Items[j].Number>=264 and chest.Items[j].Number<=289 then
				chest.Items[j].Number=math.random(252, 263)
			end
		end
	end
end

--Each failure raises the chance; the exponent is picked so that the AVERAGE
--wait stays at 1/chance (within 2% for every rate in use, from 0.5% to 12%).
--At 1.45 the curve started so far under the nominal chance that it cost ~10%
--more rolls than having no pity at all.
local PITY_EXPONENT = 1.38
function pity_chance(chance, failures)
	--above 1 the exponent would turn the curve upside down and LOWER it
	if chance>=1 then
		return 1
	end
	return chance^(PITY_EXPONENT-chance*failures*0.5)
end

--remove artifacts
mawArtifacts={500,501,502,503,504,505,506,507,508,509,510,511,512,513,514,515,517,518,519,520,521,522,523,524,525,526,527,528,529,530,531,532,533,534,535,536,537,542,1302,1303,1304,1305,1306,1307,1308,1309,1310,1311,1312,1313,1314,1315,1316,1317,1318,1319,1320,1321,1322,1323,1324,1325,1326,1327,1328,1329,1330,1331,1332,1333,1334,1335,1336,1337,1338,2021,2022,2023,2024,2025,2026,2027,2028,2029,2030,2031,2032,2033,2034,2035,2036,2037,2038,2039,2040,2041,2042,2043,2044,2045,2046,2047,2048,2049}
--Artifacts that are a GUARANTEED reward: a named quest, an obelisk prize or a
--hand-placed chest. Rerolling one does not move it, it DELETES the reward, so
--these keep the spot the map gave them.
--Listed whole rather than only the ones the sweep can currently reach: most of
--them are spared today just because their Value sits under the 20000 gate
--below, which is an accident of pricing, not a decision. Raise one and the
--reward would quietly vanish.
mawArtifactsKeep={
	--MM6
	--[[	2032,	--Guinevere, obelisk quest
	2033,	--Igraine, obelisk quest -- the Dragonsand chest gives all THREE
	2034,	--Morgan, obelisk quest
	2023,	--Excalibur, Eel-Infested Waters
	2020,	--Mordred, Dragoon's Keep in Free Haven (already outside
			--mawArtifacts, listed so the exemption survives a list rebuild)
	--MM7
	1340,	--Lieutenant's Cutlass
	1343,	--Villain's Blade
	1351,	--Zokarr's Axe
	1337,	--Hero's Belt, obelisk quest
	1338,	--Lady's Escort, obelisk quest
	1335,	--Elven Chainmail, Archmage quest
	1336,	--Forge Gauntlets, Archmage quest
	1333,	--Elfbane, Archmage quest
	1334,	--Mind's Eye, Archmage quest
	--MM8
	501,	--Glomenthal, Archmage quest
	503,	--Judicious Measure, Ravage Roaming
	541,	--Axe of Balthazar, black dwarf compound
	519,	--Ring of Planes, Dark Dwarf Compound (from the artifact-location
			--guides, not confirmed in-game -- drop this line if it is wrong)
	542,	--Noblebone Bow, Yaardrake's Cave in Shadowspire
	516,	--Eclipse, necromancy guild
	539,	--Ebonest, mad necromancer's lab
	540,	--Sword of Whistlebone, Garrot Gorge
	504,	--Elderaxe, Vault of Time obelisk
	508,	--Foulfang, Vault of Time obelisk
	509,	--Scepter of Kings, Vault of Time obelisk
	]]
}

function events.GameInitialized2()
	mem.hookfunction(0x44DD43, 1, 0, function(d, def, item)
		LootContext.markBoss()
		structs.Item:new(item):Randomize(6, 0)
		LootContext.take()
		return 1
	end)
end

function events.AfterLoadMap()
	for k=0,Map.Chests.High do
		for i=1,Map.Chests[k].Items.High do
			local it=Map.Chests[k].Items[i]
			if it.MaxCharges==0 and not table.find(mawArtifactsKeep, it.Number) then
				if table.find(mawArtifacts, it.Number) then
					if it:T().Value>=20000 and it.BonusStrength==0 then
						LootContext.markBoss()
						it:Randomize(6,0)
					end
				end
			end
		end
	end
	if vars.Mode==2 and not vars.StartingItemFix then
		vars.StartingItemFix=true
		local extraPower=2
		if vars.insanityMode then
			extraPower=4
		end
		for i=0,Party.PlayersArray.High do
			local pl=Party.PlayersArray[i]
			for k=1,138 do
				local it=pl.Items[k]
				if IsEnchantableItem(it) and it.MaxCharges==0 and it.Number~=2020 then
					it.MaxCharges=extraPower
				end
			end
		end
	end
end

function IsTwoHandedWeapon(it)
	return GetItemEquipStat(it)==1
end

--An artifact is always the best of its weapon type. The ladder answers which
--rung of a base family an item sits on, and an artifact sits on no family: read
--that way it would land on the average rung, or on a neighbour's by accident.
function GetWeaponFlatDamage(it)
	if IsArtifactWeapon(it) then
		return weaponTierFlat(MawCore.ItemLevel.Tiers)
	end
	return weaponTierFlat(MawCore.ItemLevel.LadderTier(it.Number))
end

function GetWeaponDamage(it)
	return getWeaponDamageForLevel(MawCore.ItemLevel.OfItem(it), IsTwoHandedWeapon(it), GetWeaponFlatDamage(it))
end

--The two damage rows an item is worth: the flat/attack bonus and the sides of
--one damage die. The enchant-driven split goes half to attack/flat and half
--over the sides, while the weapon's own base skips the split -- its dice part
--lands only on the sides, its flat part only on attack/flat.
--
--An artifact needs no case of its own here: it is exactly a top-tier weapon at
--the party's own level, and both of those answers already come from
--GetWeaponDamage above, through ItemLevel.OfItem and GetWeaponFlatDamage. Its
--printed Mod2/Mod1DiceSides are ignored on purpose.
--
--addWeaponRows applies these to the character and the item tooltip prints them,
--so they have to come from here: the number shown is the number dealt.
function GetWeaponDamageRows(it)
	local txt=it:T()
	local wDmg,wDice,wFlat=GetWeaponDamage(it)
	local split=wDmg-wDice-wFlat
	local bonus=split/2+wFlat
	local sides=(split/2+wDice)/math.max(txt.Mod1DiceCount,1)
	local baseMult=MawCore.Artifacts.BaseMult(it)*ItemQualityMult(it)
	return bonus*baseMult, sides*baseMult
end

--The damage range the rows amount to, for tooltips: min = every die at 1,
--max = every die at its rounded sides -- the same rounding addWeaponRows
--bakes into the character, so the shown range is the dealt one.
function GetWeaponDamageMinMax(it)
	local bonus, sides = GetWeaponDamageRows(it)
	bonus, sides = round(bonus), round(sides)
	local count = it:T().Mod1DiceCount
	return bonus, count + bonus, count*sides + bonus
end

function GetWeaponLevelDamage(it)
	return getWeaponLevelDamage(MawCore.ItemLevel.OfItem(it), IsTwoHandedWeapon(it), GetWeaponFlatDamage(it))
end

function SpellLoadoutEnchantUnits(enchantRamp, aura)
	local staff=2*(enchantbonusdamage[39].Coeff*ENCHANT_DAMAGE_MULT*enchantRamp+aura)
	local bow=aura
	return staff+bow
end

function GetSpellEnchantShare()
	return MawCore.Formulas.spellEnchantTotal/SpellLoadoutEnchantUnits(1, fireAuraDamage[#fireAuraDamage])
end

function GetSpellLevelDamage(it, itemLevel)
	return getPlayerEstimatedSpellHit(itemLevel or MawCore.ItemLevel.OfItem(it))*GetSpellEnchantShare()
		*(IsTwoHandedWeapon(it) and 2 or 1)
end