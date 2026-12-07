local ItemLevel = {}
MawCore.ItemLevel = ItemLevel

-- item levels one point of bonus power (the MaxCharges field) is worth
ItemLevel.PerPower = 5
ItemLevel.LEVEL_CAP = 1000
ItemLevel.POWER_CAP = ItemLevel.LEVEL_CAP/ItemLevel.PerPower
ItemLevel.POWER_HARD_CAP = 255

function ItemLevel.MaxPower()
	return ItemLevel.POWER_HARD_CAP
end

function ItemLevel.Max()
	return ItemLevel.MaxPower()*ItemLevel.PerPower
end

-- the bonus power a drop needs in order to read back as a given level
function ItemLevel.PowerFor(level)
	return math.min(math.floor(math.max(level, 0)/ItemLevel.PerPower),
		ItemLevel.POWER_CAP)
end

ItemLevel.Tiers = 6
ItemLevel.ExpectedTier = (1 + ItemLevel.Tiers)/2	--the tier the damage model assumes

local ladder

local function buildLadder()
	ladder = {}
	local txt = Game.ItemsTxt
	local i = 0
	while i <= txt.High do
		local name = txt[i].NotIdentifiedName
		local last = i
		while last < txt.High and txt[last + 1].NotIdentifiedName == name do
			last = last + 1
		end
		local span = last - i
		for k = i, last do
			--a type with no siblings has no position to read: assume average
			ladder[k] = span > 0 and 1 + (k - i)/span*(ItemLevel.Tiers - 1) or ItemLevel.ExpectedTier
		end
		i = last + 1
	end
end

function ItemLevel.LadderTier(itemId)
	if not ladder then
		buildLadder()
	end
	return ladder[itemId]
end

ItemLevel.PerTier = 3	--extra levels to wear, per tier above the first

function ItemLevel.TierLevels(itemId)
	local tier = ItemLevel.LadderTier(itemId) or ItemLevel.ExpectedTier
	return (math.min(math.max(tier, 1), ItemLevel.Tiers) - 1)*ItemLevel.PerTier
end

function ItemLevel.OfItem(it)
	if vars.MMLVL and IsArtifactItem and IsArtifactItem(it) then
		return getTotalLevel()
	end
	return it.MaxCharges*ItemLevel.PerPower
end

local FALLBACK_PARTY_SHARE = 7/8

ItemLevel.GUARD_MARGIN = 10
ItemLevel.WEAR_SHARE_CAP = 0.8

function ItemLevel.WearLevel(dropLevel, tierLevels)
	local level = dropLevel + tierLevels
	local margin = ItemLevel.GUARD_MARGIN + (level * 0.09)
	return math.min(level - margin, dropLevel * ItemLevel.WEAR_SHARE_CAP)
end

function ItemLevel.ForDrop(monsterLevel, partyLevel, mapLevel)
	if monsterLevel then
		return monsterLevel
	end
	return partyLevel*FALLBACK_PARTY_SHARE + mapLevel*(1 - FALLBACK_PARTY_SHARE)
end

return ItemLevel
