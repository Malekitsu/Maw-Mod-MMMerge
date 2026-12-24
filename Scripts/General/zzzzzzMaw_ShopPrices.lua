-- zzzzzzMaw_ShopPrices.lua -- Austerity: Merchant, shop prices, training and services.
-- Other modes keep MAW's prices (zzMaw-Items.lua, zzMAW-Skills.lua); every handler here
-- returns at once outside Austerity.
--
-- Merchant factor F = 1 + (5 x best mastery + sum of skill x mastery)/100
--   best mastery = the highest Merchant mastery in the party (Novice 1 .. GM 4),
--   skill x mastery = each party member's Merchant skill level (items included) times
--   that member's own mastery, added up over the party.
--   No Merchant in the party: F = 1.
-- Buying (any shop or guild):  item value^1.15 / F
-- Selling:                     item value^0.85 x F   (no cap at the item's value)
--   item value = the value shown on the item; in Austerity the shop's own multiplier
--   and the extra price for enchants on the buy screen are not used.
-- Identify and repair:         total level^1.75 / F per item
-- Training:                    level^(1.2 + level/1000) x the hall's price multiplier / F
--                              per character level (the hall's multiplier is its Val in
--                              2DEvents, 10 to 80; the game's own price is level x Val)
-- Shop renew (R in a shop):    MAW's renew price / F (zzMaw-Items.lua refreshItems)
-- Loot filter:                 pays value^0.85, what a shop pays with no Merchant
--                              (zzMaw-Items.lua getItemValue)
-- Travel, inns and learning skills keep MAW's normal Merchant discount (zzMAW-Skills.lua),
-- capped at 100% here so no price can go negative.
--
-- How:
--   buy and sell: the engine's two price functions (0x4B66D1 buy, 0x4B6691 sell, both
--     thiscall(player, value, shop multiplier)) are replaced in Austerity.
--   training: the engine prices it at 0x4B3107; after its Merchant discount the price is
--     in eax at 0x4B3192 (esi = the player) and is replaced there, before the engine
--     stores it (an autohook2 there ran after the store and changed nothing).
--   identify and repair: the engine prices them from the shop's multiplier
--     (Game.Houses[id].Val) and the Merchant total M (identify = Val*50, repair =
--     value/(6 - Val), both less M%, never below a third). On the sell, identify and
--     repair screens of a shop M is 0, and before each item is priced the shop's
--     multiplier is set so those formulas land on the price above. Everywhere else the
--     shop has its own multiplier back.
-- (In Austerity this replaces the Doom identify/repair multipliers and the old "Merchant
-- above 15 sets the shop multiplier to 1" fix in zzMaw-Items.lua, which skip Austerity.)

MawShopPrices = MawShopPrices or {}
local P = MawShopPrices

P.MASTERY_PCT = 5			-- % per point of the best mastery
P.BUY_POWER = 1.15
P.SELL_POWER = 0.85
P.SERVICE_POWER = 1.75
P.TRAIN_POWER = 1.2
P.TRAIN_POWER_PER_LEVEL = 1/1000

local SHOP_TYPES = {[1] = true, [2] = true, [3] = true, [4] = true}	-- weapon, armor, magic, alchemist
local SERVICE_SCREEN = {[3] = true, [4] = true, [5] = true}			-- sell, identify, repair

local function austerity()
	return vars and vars.AusterityMode
end

-- the shops' own multipliers, read before this file first changes one
local baseVal = {}
local function shopBase(id)
	local v = baseVal[id]
	if v == nil then
		v = Game.Houses[id].Val
		baseVal[id] = v
	end
	return v
end

local function isShop(id)
	local h = id and id > 0 and Game.Houses[id]
	return h and SHOP_TYPES[h.Type] or false
end

-- best mastery (0..4) and the party's Merchant skill x mastery, each member's own mastery
function P.merchantSkill()
	local best, total = 0, 0
	for i = 0, Party.High do
		local s, m = SplitSkill(Party[i]:GetSkill(const.Skills.Merchant))
		if s > 0 and m > 0 then
			m = math.min(m, 4)
			total = total + s*m
			best = math.max(best, m)
		end
	end
	return best, total
end

-- F: prices the party pays are divided by it, prices it gets are multiplied by it
function P.merchantFactor()
	local best, total = P.merchantSkill()
	if best == 0 then
		return 1
	end
	return 1 + (P.MASTERY_PCT*best + total)/100
end

function P.partyLevel()
	local L = getTotalLevel and getTotalLevel() or 0
	return math.max(L, 1)
end

local function gold(x)
	return math.max(1, math.floor(x + 0.5))
end

function P.buyPrice(value)
	return gold(math.max(value, 0)^P.BUY_POWER/P.merchantFactor())
end

function P.sellPrice(value)
	return gold(math.max(value, 0)^P.SELL_POWER*P.merchantFactor())
end

-- gold for one identify or one repair
function P.servicePrice()
	return gold(P.partyLevel()^P.SERVICE_POWER/P.merchantFactor())
end

-- gold to train a character from this level to the next, at a hall with this price
-- multiplier (default 1)
function P.trainingPrice(level, hallMult)
	level = math.max(level or 1, 1)
	return gold(level^(P.TRAIN_POWER + level*P.TRAIN_POWER_PER_LEVEL)*(hallMult or 1)/P.merchantFactor())
end

-- the price multiplier of the training hall the party is in: the same Val the engine
-- reads (house id from the open dialog)
function P.hallMult()
	for _, houseId in ipairs{
		function() return mem.i4[mem.u4[0x519328] + 0x1c] end,
		function() return GetCurrentHouse() end,
	} do
		local ok, v = pcall(function()
			return Game.Houses[houseId()].Val
		end)
		if ok and v and v > 0 then
			return v
		end
	end
	return 1
end

-- the multiplier that makes the engine's formula give the identify/repair price above
function P.valFor(action, base, value)
	if action == "identify" then
		return (P.servicePrice() + 0.5)/50
	elseif action == "repair" then
		if value and value > 0 then
			return 6 - value/(P.servicePrice() + 0.5)
		end
	end
	return base
end

local changed = {}

local function priceItem(house, action, item)
	if not austerity() or not isShop(house) then
		return
	end
	local base = shopBase(house)
	local value = action == "repair" and item and item:GetValue() or nil
	Game.Houses[house].Val = P.valFor(action, base, value)
	changed[house] = true
end

local function restoreAll()
	for id in pairs(changed) do
		Game.Houses[id].Val = baseVal[id]
		changed[id] = nil
	end
end

function events.GetShopItemTreatment(t)
	priceItem(t.House, t.Action, t.Item)
end

function events.CanShopOperateOnItem(t)
	priceItem(t.House, t.Action, t.Item)
end

-- off the three service screens the shop gets its own multiplier back, so every other
-- house prices as before
function events.Tick()
	if next(changed) and not (SERVICE_SCREEN[Game.HouseScreen] and isShop(GetCurrentHouse())) then
		restoreAll()
	end
end

-- runs after zzMAW-Skills.lua's handler (this file loads later)
function events.GetMerchantTotalSkill(t)
	if not austerity() then
		return
	end
	if SERVICE_SCREEN[Game.HouseScreen] and isShop(GetCurrentHouse()) then
		t.Result = 0
	else
		t.Result = math.min(t.Result, 100)
	end
end

-- buy: thiscall(player, value, shop multiplier) -> gold
mem.hookfunction(0x4B66D1, 1, 2, function(d, def, pl, value, mult)
	if austerity() then
		return P.buyPrice(value)
	end
	return def(pl, value, mult)
end)

-- sell: thiscall(player, value, shop multiplier) -> gold
mem.hookfunction(0x4B6691, 1, 2, function(d, def, pl, value, mult)
	if austerity() then
		return P.sellPrice(value)
	end
	return def(pl, value, mult)
end)

-- training: the discounted price is in eax, esi is the player (level at +0x372); replaced
-- before the engine stores it in the caller's variable
mem.autohook(0x4B3192, function(d)
	if austerity() then
		d.eax = math.min(P.trainingPrice(mem.i2[d.esi + 0x372], P.hallMult()), 0x7FFFFFFF)
	end
end)

-- Merchant skill text: Austerity's rule while an Austerity game is loaded
local MERCHANT_TEXT = {
	"Austerity: every party member's Merchant skill counts, times that member's own mastery. "
		.. "Shops sell items at value^1.15 and buy them at value^0.85. Everything the party pays for "
		.. "(items, training, identify, repair, shop renew) is divided by 1 + (5 x the party's best "
		.. "mastery + the sum of skill x mastery)%, and what shops pay is multiplied by the same.",
	"+5%, skill counts x1",
	"+10%, skill counts x2",
	"+15%, skill counts x3",
	"+20%, skill counts x4",
}
local MERCHANT_FIELDS = {"SkillDescriptions", "SkillDesNormal", "SkillDesExpert", "SkillDesMaster", "SkillDesGM"}
local origText
local textMode

local function setMerchantText()
	local mode = austerity() and true or false
	if mode == textMode then
		return
	end
	local sk = const.Skills.Merchant
	if not origText then
		origText = {}
		for i, f in ipairs(MERCHANT_FIELDS) do
			origText[i] = Game[f][sk]
		end
	end
	for i, f in ipairs(MERCHANT_FIELDS) do
		Game[f][sk] = mode and MERCHANT_TEXT[i] or origText[i]
	end
	textMode = mode
end

function events.AfterLoadMap()
	setMerchantText()
end

-- console check: print(MawShopPrices.report())
function P.report()
	local best, total = P.merchantSkill()
	local L = P.partyLevel()
	return string.format("Merchant best mastery %d, skill x mastery %d: F = %.2f | identify/repair %d gold, "
		.. "training at level %d: %d gold in a x30 hall | value 1000 buys for %d, sells for %d",
		best, total, P.merchantFactor(), P.servicePrice(), L, P.trainingPrice(L, 30),
		P.buyPrice(1000), P.sellPrice(1000))
end
