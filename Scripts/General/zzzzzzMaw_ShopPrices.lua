-- zzzzzzMaw_ShopPrices.lua -- Austerity: shop prices for identifying, repairing and selling.
-- Other modes keep MAW's prices (zzMaw-Items.lua); every handler here returns at once.
--
-- Identify and repair cost the same per item:
--     total level^1.75 x (1 - mastery discount) x 0.99^skill
--   mastery discount 20/30/40/50% (Novice..GM), skill = Merchant skill level with
--   items (not multiplied by mastery). The party's best Merchant counts.
-- Selling pays what the shop pays with no Merchant at all (price / (shop multiplier + 2)),
--     x 1.01^skill x 1.15/1.5/2/2.5 (Novice..GM), never more than the item's price.
-- Buying, training, travel and inns keep MAW's normal Merchant discount
-- (zzMAW-Skills.lua); it is capped at 100% here so no price can go negative.
-- Glamour still counts for that discount, but not for these prices.
--
-- How: the engine prices these from the shop's multiplier (Game.Houses[id].Val) and
-- the Merchant total M:
--     identify = Val*50, repair = value/(6 - Val), both less M% (never below a third)
--     sell     = value/(Val + 2) + value*M/100, at most the value
-- On the sell, identify and repair screens of a shop M is 0, and before each item is
-- priced the shop's multiplier is set so those formulas land on the prices above.
-- Everywhere else the shop has its own multiplier back.
-- (In Austerity this replaces the Doom identify/repair multipliers and the old "Merchant
-- above 15 sets the shop multiplier to 1" fix in zzMaw-Items.lua, which skip Austerity.)

MawShopPrices = MawShopPrices or {}
local P = MawShopPrices

P.SERVICE_POWER = 1.75
P.SERVICE_DISCOUNT = {[0] = 0, 0.2, 0.3, 0.4, 0.5}
P.SERVICE_SKILL_STEP = 0.99
P.SELL_MULT = {[0] = 1, 1.15, 1.5, 2, 2.5}
P.SELL_SKILL_STEP = 1.01

local SHOP_TYPES = {[1] = true, [2] = true, [3] = true, [4] = true}	-- weapon, armor, magic, alchemist
local SERVICE_SCREEN = {[3] = true, [4] = true, [5] = true}			-- sell, identify, repair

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

-- best (lowest) service price factor and best (highest) sell factor in the party
function P.merchantFactors()
	local cost, sell = 1, 1
	for i = 0, Party.High do
		local s, m = SplitSkill(Party[i]:GetSkill(const.Skills.Merchant))
		if s > 0 and m > 0 then
			m = math.min(m, 4)
			cost = math.min(cost, (1 - P.SERVICE_DISCOUNT[m])*P.SERVICE_SKILL_STEP^s)
			sell = math.max(sell, P.SELL_MULT[m]*P.SELL_SKILL_STEP^s)
		end
	end
	return cost, sell
end

function P.partyLevel()
	local L = getTotalLevel and getTotalLevel() or 0
	return math.max(L, 1)
end

-- gold for one identify or one repair
function P.servicePrice()
	local cost = P.merchantFactors()
	return math.max(1, math.floor(P.partyLevel()^P.SERVICE_POWER*cost + 0.5))
end

-- multiplier on the no-Merchant sell price
function P.sellFactor()
	local _, sell = P.merchantFactors()
	return sell
end

-- the multiplier that makes the engine's formula give the price above
function P.valFor(action, base, value)
	if action == "identify" then
		return (P.servicePrice() + 0.5)/50
	elseif action == "repair" then
		if value and value > 0 then
			return 6 - value/(P.servicePrice() + 0.5)
		end
	elseif action == "sell" then
		-- value/(Val + 2) = value/(base + 2)*factor; Val = -1 is the full value
		return math.max((base + 2)/P.sellFactor() - 2, -1)
	end
	return base
end

local changed = {}

local function priceItem(house, action, item)
	if not vars.AusterityMode or not isShop(house) then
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

-- off the three service screens the shop gets its own multiplier back, so the buy
-- screen and every other house price as before
function events.Tick()
	if next(changed) and not (SERVICE_SCREEN[Game.HouseScreen] and isShop(GetCurrentHouse())) then
		restoreAll()
	end
end

-- runs after zzMAW-Skills.lua's handler (this file loads later)
function events.GetMerchantTotalSkill(t)
	if not vars.AusterityMode then
		return
	end
	if SERVICE_SCREEN[Game.HouseScreen] and isShop(GetCurrentHouse()) then
		t.Result = 0
	else
		t.Result = math.min(t.Result, 100)
	end
end

-- console check: print(MawShopPrices.report())
function P.report()
	local cost, sell = P.merchantFactors()
	return string.format("total level %d: identify/repair %d gold (x%.3f), sell x%.3f of the no-Merchant price",
		P.partyLevel(), P.servicePrice(), cost, sell)
end
