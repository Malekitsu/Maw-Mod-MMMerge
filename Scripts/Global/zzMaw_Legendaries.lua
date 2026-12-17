function getDistanceToMonster(monster)
	return math.sqrt((Party.X - monster.X) * (Party.X - monster.X) + (Party.Y - monster.Y) * (Party.Y - monster.Y)) - monster.BodyRadius
end


function events.ItemAdditionalDamage(t)
	--[[empower enchants HANDLED IN THE FUNCTION BELOW
	local damage=0
	if enchantbonusdamage[t.Item.Bonus2] then
		local id=t.Player:GetIndex()
		local index=table.find(damageKindMap,enchantbonusdamage[t.Item.Bonus2].Type)
		local res=t.Monster.Resistances[index]%1000
		damage=calcEnchantDamage(t.Player, t.Item, res, true, false, "damage")
		local attackSpeedMult=getItemRecovery(t.Item, t.Player.LevelBase)/100
		t.Result=round(damage*attackSpeedMult)
		return
	end
	]]
	t.Result=0
end
--[11]="Killing a monster will recover you action time",

function changePlayer(id)
	RunNextTick(function()
		for i=0, Party.High do
			if Party[i]:GetIndex()==id then
				Game.CurrentPlayer=i
				return
			end
		end
	end)
end

--[13]="Immunity to all status effects from monsters",
function events.DoBadThingToPlayer(t)
	local pl=t.Player
	local id=pl:GetIndex()
	if vars.legendaries and vars.legendaries[id] and table.find(vars.legendaries[id], 13) then
		t.Allow = false
		--Game.ShowStatusText("Status Immunity")
	end
end

--[15]="Divine protection (instead of dying you go back to 25% HP, once every 5 minutes)",
function events.LoadMap(wasInGame)
	vars.legendaryProtectionCooldown=vars.legendaryProtectionCooldown or {}
	for i=0,Party.High do
		local index=Party[i]:GetIndex()
		vars.legendaryProtectionCooldown[index]=vars.legendaryProtectionCooldown[index] or 0
	end
end


--[16]="Your highest resistance will always be used against non physical attacks",
--inside calcMawDamage


--[19]="Your weapon enchants now scales with the highest between might/int./pers.",
--inside calcspelldamage in maw spells and all across the code for tooltips

-- Define thresholds and damage multipliers based on skill level
manaShieldAbsorb = {0.25, 0.5, 0.75, 1, [0]=0}

--the most a mastery lets the shield absorb (Austerity Grandmaster: 75%, plus lethal hits whole)
function manaShieldMaxShare(m)
	if vars and vars.AusterityMode and m>=4 then
		return manaShieldAbsorb[3]
	end
	return manaShieldAbsorb[m] or 0
end

--the share a party slot absorbs now. vars.manaShield[slot]: true = the most the mastery
--allows (the old "enabled"), false = off, a number = the share picked with M, capped by mastery
function manaShieldShare(slot, m)
	local set=vars and vars.manaShield and vars.manaShield[slot]
	local max=manaShieldMaxShare(m)
	if set==true then
		return max
	elseif type(set)=="number" then
		return math.min(set, max)
	end
	return 0
end

--M on the skills page: next setting up in 25% steps, wrapping from the most allowed to off
function manaShieldNextShare(slot, m)
	local nxt=manaShieldShare(slot, m)+0.25
	if nxt>manaShieldMaxShare(m)+0.001 then
		return 0
	end
	return nxt
end

function calcManaShield(pl, damage)
	-- Get the player and their skill levels
	local s, m = SplitSkill(Skillz.get(pl, 51))
	local slot = 0
	local id = pl:GetIndex()
	for i = 0, Party.High do
		if Party[i]:GetIndex() == id then
			slot = i
			break
		end
	end

	-- Check if the Mana Shield is active for this player
	local share = s > 0 and manaShieldShare(slot, m) or 0
	if share > 0 then
		local currentHP = pl.HP
		local totalHP = pl:GetFullHP()
		local mana = pl.SP

		-- Calculate mana efficiency based on skill and mastery levels
		local manaEfficiency = manaShieldManaEfficiency(false, s)
		--Austerity: less per mana in a party of one or two (MawLowPartyDivisor, zzMaw-Stats)
		if MawLowPartyDivisor then
			manaEfficiency = manaEfficiency/MawLowPartyDivisor()
		end
		local absorbShare=share
		--Austerity Grandmaster: at most 75%, so heals have something to work on,
		--but a hit that would take you to 0 HP or below is absorbed whole
		if vars.AusterityMode and m>=4 then
			if currentHP-damage*(1-absorbShare)<=0 then
				absorbShare=1
			end
		end
		local absorbDamage=damage*absorbShare
		local manaCost = round(absorbDamage/manaEfficiency)
		absorbDamage = math.min(absorbDamage,(mana*manaEfficiency))
		damage = round(damage - absorbDamage)
		pl.SP = math.max(pl.SP-manaCost, 0)
	end
	return damage
end

function manaShieldManaEfficiency(pl, skill)
	if pl then
		skill=SplitSkill(Skillz.get(pl, 51))
	end
	--Austerity: 1 damage per mana plus 0.1 per rank, no cap
	if vars and vars.AusterityMode then
		return 1 + 0.1*skill
	end
	--the cap is the skillCap row in zzMAW-Skills, so training and efficiency stop together
	skill = math.min(skill, skillCap[51])
	return 1 + skill*0.1
end

--[[
local x=0
local y=0
local z=0
function GetTraveledDistance()
	local dist=getDistance(x,y,z)
	dist=math.round(dist*100)/100
	x=Party.X
	y=Party.Y
	z=Party.Z
	Game.ShowStatusText(dist)
end
function events.AfterLoadMap()
Timer(GetTraveledDistance, const.Minute/2)
end
]]
