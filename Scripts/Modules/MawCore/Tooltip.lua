-- Tooltip.lua -- item tooltip section registry: ONE
-- BuildItemInformationBox handler running named sections in sort order
-- (sort keys mirror the old file load order; see the registrations at the
-- bottom). print(MawCore.Tooltip.describe()) lists them in-game.
--
-- Section fn(t) -> string appends to t.Description (bring your own "\n\n"),
-- or mutates t and returns nil, which is what most migrated bodies do.
--
-- Tooltip rendering knowledge (images, geometry, draw timing): GREENFIELD.md
-- par.6. The Structs handler in extraEditableDescriptions.lua stays raw and
-- still runs before every section.

local Tooltip = {}
MawCore.Tooltip = Tooltip

local Formulas = MawCore.Formulas

--Resistance enchants print as a %. The tooltip holds the RAW roll, so it has
--to be turned into stored power first -- a ring's counts half.
local function resistancePercent(roll, it)
	return Formulas.reductionPercent(Formulas.resistanceEnchantPower(roll, GetItemEquipStat(it)==10))
end

--Austerity (zzzzzzMaw_AusterityStats.lua): a resistance enchant is a + resistance, and
--its item reduction is worked out from that value. Returns nil outside Austerity.
local function austerityResistanceText(roll, it, legendary16)
	local S = MawAusterityStats
	if not (S and S.on()) then
		return nil
	end
	local value = Formulas.resistanceEnchantPower(roll, GetItemEquipStat(it)==10)
	local pct = S.pctPart(value)*(legendary16 and 1.5 or 1)
	return round(value) .. " (" .. Formulas.reductionPercent(pct) .. "% item reduction)"
end

--Austerity: AC enchants count double
local function austerityACMult()
	local S = MawAusterityStats
	return (S and S.on()) and S.AC_MULT or 1
end

local sections = {}
local seq = 0

-- Tooltip.addSection("sockets", 500, fn) -- lower sort key = earlier in tooltip;
-- equal keys keep registration order.
function Tooltip.addSection(id, sort, fn)
	for _, s in ipairs(sections) do
		assert(s.id ~= id, ("tooltip: section %s already registered"):format(id))
	end
	seq = seq + 1
	sections[#sections + 1] = {id = id, sort = sort, seq = seq, fn = fn}
	table.sort(sections, function(a, b)
		if a.sort ~= b.sort then
			return a.sort < b.sort
		end
		return a.seq < b.seq
	end)
end

function Tooltip.remove(id)
	for i, s in ipairs(sections) do
		if s.id == id then
			table.remove(sections, i)
			return true
		end
	end
	return false
end

function Tooltip.describe()
	local out = {"tooltip sections:"}
	for _, s in ipairs(sections) do
		out[#out + 1] = ("  %4d %s"):format(s.sort, s.id)
	end
	if #sections == 0 then
		out[#out + 1] = "  (none)"
	end
	return table.concat(out, "\n")
end

function Tooltip.start()
	function events.BuildItemInformationBox(t)
		UpdateExtraDescription()
		for _, s in ipairs(sections) do
			local text = s.fn(t)
			if text and t.Description then
				t.Description = t.Description .. text
			end
		end
	end
end


------------------------------------------------------------------------
-- Section bodies, verbatim from the legacy files named on each one; the
-- helpers they call are globals, so they run unchanged from here.
------------------------------------------------------------------------

-- was zzAlchemy.lua
local function tooltipPotions(t)
	local power=math.min(t.Item.Bonus, POTION_POWER_CAP)
	local text=potionText[t.Item.Number]
	if type(text)=="function" then
		text=text(power)
	end
	if text then
		t.Description=text--REMOVED .. "\n(To drink, pick the potion up and right-click over a character's portrait.  To mix, pick the potion up and right-click over another potion.)"
	elseif t.Item.Number>=264 and t.Item.Number<=299 then
		t.Description="This potion has been removed"
	end
	if t.Item.Number==222 then
		t.Description=StrColor(255,255,153,"Heals " .. GetPotionHeal(222, power) .. " Hit Points") .. "\n" .. t.Description
	end
	if t.Item.Number==223 then
		t.Description=StrColor(255,255,153,"Restores " .. GetPotionHeal(223, power) .. " Spell Points") .. "\n" .. t.Description
	end
	if t.Item.Number==232 then
		t.Description="Grants " .. StrColor(0,0,200,math.ceil(power^0.5/1.5) + 1) .. " bonus to Meditation skill for 6 hours."
	end
	if t.Item.Number==247 then
		t.Description=StrColor(255,255,153,"Heals " .. GetPotionHeal(247, power) .. " Hit Points") .. "\n" .. t.Description
	end
	if t.Item.Number==248 then
		t.Description=StrColor(255,255,153,"Restores " .. GetPotionHeal(248, power) .. " Spell Points") .. "\n" .. t.Description
	end
	if t.Item.Number==TRANSCENDENCE_POTION then
		local index=Party[math.min(math.max(Game.CurrentPlayer, 0), Party.High)]:GetIndex()
		local reached=vars.mawTranscendence and vars.mawTranscendence[index] or 0
		t.Description=t.Description .. "\n\nBest step already taken: " .. reached
			.. " (" .. GetTranscendenceSkillPoints(reached) .. " Skill Points)"
	end
		
	if table.find(potionUsingCharges,t.Item.Number) then
		local charges=t.Item.Charges-1
		if charges==-1 then
			charges=5
		end
		t.Description=StrColor(255,255,153,"Charges: " .. charges) .. "\n\n" .. t.Description
	end
	
	if potionRecipeText[t.Item.Number] then
		if extraDescription then
			t.Description=t.Description .. "\n\n" .. potionRecipeText[t.Item.Number]
		else
			t.Description=t.Description .. StrColor(100,100,100,"\n\nPress alt to show recipe list")
		end
	end
end

-- was zzAlchemy.lua
local function tooltipReagentPower(t)
	if reagentList[t.Item.Number] then
		local bonus=round(reagentList[t.Item.Number] *((t.Item.Bonus*0.25)/20+1)+t.Item.Bonus*0.75)
		t.Enchantment="Power: " .. bonus
	end
end

-- was zzAlchemy.lua
local function tooltipOrbsGems(t)
	if t.Item.Number>=1041 and t.Item.Number<=1060 then
		--[[
		if t.Name then
			if t.Item.BonusStrength==1 then
				t.Name=StrColor(178,255,255, "Ascended " .. t.Name) 
			end
		end
		]]
		if t.Name and GetGemTier(t.Item)>GEM_ITEM_TIERS then
			t.Name=StrColor(120, 240, 255,"Celestial " .. t.Name)
		end
		if t.Description then
			local tier=GetGemTier(t.Item)
			local maxPower=GetGemCap(tier, 0, false)

			t.Description = "A special Gem that allows to increase an item Enchant Strength (right-click on an item with a base enchant to use)\nMax Power is the highest Enchant Strength a Primordial item can roll, scaled by the gem tier.\n\nIt is possible to upgrade 3 gems into 1 of upper tier by pressing U in the inventory page.\nGems drop only up to tier " .. GEM_DROP_MAX_TIER .. ": tiers " .. GEM_DROP_MAX_TIER+1 .. "-" .. GEM_TIERS .. " can only be made by upgrading with U.\n\nTier: " .. StrColor(255, 128, 0, tostring(tier))
			.. "\nMax Power: " .. StrColor(255, 128, 0, tostring(maxPower))
			.. "\nBonus: " .. StrColor(255, 128, 0, tostring(GEM_STEP)) .. " (" .. GEM_STEP_SKILL .. " on skills)"
			.. "\nSkills Max Power: " .. StrColor(255, 128, 0, tostring(GetGemCap(tier, 0, true)))
			.. "\n\nItem Modifier:\nTwo Handed Weapons: " .. StrColor(255, 128, 0, tostring(GetGemCap(tier, 1, false)))
			.. "\nBody Armor: " .. StrColor(255, 128, 0, tostring(GetGemCap(tier, 3, false)))
			.. "\nHelm-Boots-Gloves-Bow: " .. StrColor(255, 128, 0, tostring(GetGemCap(tier, 5, false)))
			.. "\nRings: " .. StrColor(255, 128, 0, tostring(GetGemCap(tier, 10, false)))
		end
	end
	if t.Item.Number==1067 then
		if t.Description then
			if t.Item.BonusStrength<10 or t.Item.BonusStrength>1000 then
				t.Description="Oracle's Orb is a mysterious and powerful artifact, a large, purple orb with a haunting face suspended within its core. This enigmatic relic is known for storing legendary abilities upon items it enchants.\n\nRight click a legendary item to store its power"
			else
				t.Description="Oracle's Orb is a mysterious and powerful artifact, a large, purple orb with a haunting face suspended within its core. This enigmatic relic is known for storing legendary abilities upon items it enchants.\n\nAdds the following legendary power to an item:"
			end
			t.Description = t.Description .. "\n\n" .. StrColor(255,255,30,legendaryEffects[t.Item.BonusStrength])
		end
	end
	if t.Item.Number==1068 then
		if t.Description then				
			t.Description="\nThe Celestial Orb allows the transfer of celestial essence from one item to another, preserving the divine property while freeing the original item of its blessing.\n\n(right-click on a celestial item to extract its power charging the Celestial orb, then right-click on a non celestial item to transfer its power.)"
			if t.Item.BonusStrength==1 then
				t.Description = t.Description .. "\n\n" .. StrColor(120, 240, 255,"Celestial orb is charged and it's ready to grant celestial powers to any non-Artifact Equipment")
			end
		end
	end
	if t.Item.Number==1069 then
		if t.Description then				
			t.Description=t.Description .. StrColor(255,255,30, "\n\nIncreases Charges by " .. t.Item.BonusStrength)
		end
	end
end

-- was zzAlchemy.lua
local function tooltipCraftWithHeldItem(t)
	if Mouse.Item then
		UseItem(t.Item, Mouse.Item)
	end
end

-- was zzMaw-Items.lua
local function tooltipEnchantStats(t)
	if IsEnchantableItem(t.Item) then 

		local it=t.Item
		if t.Type then
			t.Type = t.Type
			
			updateCelestialItem(it)
			
			--add code to increase base stats based on bolster enchant
			--ARMORS
			if t.Item.MaxCharges>0 then
				local txt=Game.ItemsTxt[t.Item.Number]
				local equipStat=txt.EquipStat
				if equipStat>=3 and equipStat<=9 then
				local ac3=txt.Mod2+txt.Mod1DiceCount 
					if ac3>0 then
						local lookup=0
						while Game.ItemsTxt[t.Item.Number].NotIdentifiedName==Game.ItemsTxt[t.Item.Number+lookup+1].NotIdentifiedName do 
							lookup=lookup+1
						end
						local ac=Game.ItemsTxt[t.Item.Number].Mod2+Game.ItemsTxt[t.Item.Number].Mod1DiceCount 
						local ac2=Game.ItemsTxt[t.Item.Number+lookup].Mod2+Game.ItemsTxt[t.Item.Number+lookup].Mod1DiceCount 
						local maxCharges=t.Item.MaxCharges
						--[[
						if vars.insanityMode then
							maxCharges=math.ceil(maxCharges*4/3)
						end
						--]]
						local bonusAC=Formulas.chargesArmorAC(ac2, maxCharges)
						--if t.Item.MaxCharges <= 20 then
							ac=ac3+round(bonusAC)
						--else
						--	local bonusAC=(ac+ac2)*(t.Item.MaxCharges/20)
						--	ac=ac3+round(bonusAC)
						--end
						--same cube raise collectArmorAC applies to the character
						ac=round(ac*ItemQualityMult(t.Item))
						t.BasicStat= "Armor: +" .. ac .. MawQualityText(t.Item)
					end
				end
			end
			--WEAPONS (no charge gate: item-level damage shows on uncharged weapons too)
			do
				local txt=Game.ItemsTxt[t.Item.Number]
				local equipStat=txt.EquipStat
				if equipStat<=2 then
					--the rows addWeaponRows actually applies, artifacts included
					local bonus,lo,hi=GetWeaponDamageMinMax(t.Item)
					t.BasicStat= "Attack: +" .. bonus .. "  Damage: " .. lo .. "-" .. hi
						.. MawQualityText(t.Item)
				end
			end
			
			
			--add code to build enchant list
			t.Enchantment=""
			if t.Item.Bonus>0 then
				local power=t.Item.BonusStrength
				if t.Item.Bonus==8 or t.Item.Bonus==9 then
					--the same call collectEnchant makes (Austerity doubles it)
					power=round(Formulas.vitalityEnchantPower(power, GetSlotMult(it)))
				end
				if t.Item:T().EquipStat==5 and t.Item:T().Mod2==0 then
					power=math.ceil(power*1.5)
				end
				if t.Item.Bonus==10 then
					power=power*austerityACMult()
				end
				if t.Item.Bonus>=11 and t.Item.Bonus<=16 then
					local legendary16=false
					local id=Game.CurrentPlayer
					if id>=0 and id<=Party.High then
						local index=Party[id]:GetIndex()
						if vars.legendaries and vars.legendaries[index] and table.find(vars.legendaries[index], 16) then
							legendary16=true
						end
					end
					power=austerityResistanceText(power+10, t.Item, legendary16)
						or resistancePercent((legendary16 and power*1.5 or power)+10, t.Item) .. "%"
				end
				t.Enchantment = itemStatName[t.Item.Bonus] .. " +" .. power
			end
			if HasEnc2(t.Item) then
				local bonus,strength=GetEnc2(t.Item)
				if bonus==8 or bonus==9 then
					strength=round(Formulas.vitalityEnchantPower(strength, GetSlotMult(it)))
				end
				if t.Item:T().EquipStat==5 and t.Item:T().Mod2==0 then
					strength=math.ceil(strength*1.5)
				end
				if bonus==10 then
					strength=strength*austerityACMult()
				end
				if bonus>=11 and bonus<=16 then
					local legendary16=false
					local id=Game.CurrentPlayer
					if id>=0 and id<=Party.High then
						local index=Party[id]:GetIndex()
						if vars.legendaries and vars.legendaries[index] and table.find(vars.legendaries[index], 16) then
							legendary16=true
						end
					end
					--Austerity: second enchants grant the raw strength, no +10 (collectEnchant)
					strength=austerityResistanceText(strength, t.Item, legendary16)
						or resistancePercent((legendary16 and strength*1.5 or strength)+10, t.Item) .. "%"
				end
				if itemStatName[bonus] then
					t.Enchantment = itemStatName[bonus] .. " +" .. strength .. "\n" .. t.Enchantment
				end
			elseif t.Item.Bonus~=0 and t.Item.BonusStrength~=0 then
				if extraDescription then
					local stat=CraftBaseEnchantType(t.Item, t.Item.Bonus)
					local bonus=stat
					local strength=CraftBaseEnchantStrength(t.Item, stat)
					if stat==8 or stat==9 then
						strength=round(MawCore.Formulas.vitalityEnchantPower(strength, GetSlotMult(t.Item)))
					end
					if stat==10 then
						strength=strength*austerityACMult()
					end
					if stat>=11 and stat<=16 then
						--second enchants grant the raw strength, no +10 (collectEnchant)
						strength=austerityResistanceText(strength, t.Item)
							or resistancePercent(strength, t.Item) .. "%"
					end
					txt=baseStatName[bonus] .. " +" .. strength .. "\n" .. t.Enchantment
					t.Enchantment = StrColor(100,100,100, txt)
					vars.extraShown=true
				end
			end
			if t.Item.Bonus==0 and t.Item.Bonus2==0 and not HasEnc2(t.Item) and extraDescription then
				bonus=CraftPotionEnchantType(t.Item)
				txt=baseStatName[bonus] .. " +X"
				t.Enchantment = StrColor(100,100,100, txt)
			end
		elseif t.Name then
			--add enchant Name
			t.Name = Game.ItemsTxt[t.Item.Number].Name
			if t.Item.Bonus2>0 then
				local enchString=Game.SpcItemsTxt[t.Item.Bonus2-1].NameAdd
				if string.match(enchString, "^%u") then
					t.Name= enchString .. " " .. t.Name
				else
					t.Name= t.Name .. " " .. enchString
				end
			elseif t.Item.Bonus>0 then
				t.Name= t.Name .. " " .. Game.StdItemsTxt[t.Item.Bonus-1].NameAdd
			end
			--choose colour
			local bonus=0
			if t.Item.Bonus>0 then
				bonus=bonus+1
			end
			if t.Item.Bonus2>0 then
				bonus=bonus+1
			end
			if HasEnc2(t.Item) then
				bonus=bonus+1
			end
			if IsCelestialItem(t.Item) then
				t.Name=StrColor(120, 240, 255,"Celestial " .. t.Name)
			elseif HasLegendaryAffix(t.Item) then
				t.Name=StrColor(255,255,30,"Legendary " .. t.Name)
			elseif IsPrimordialItem(t.Item) then
				t.Name=StrColor(255,0,0,"Primordial " .. t.Name)
			elseif IsAncientItem(t.Item) then
				t.Name=StrColor(255,128,0,"Ancient " .. t.Name)
			elseif bonus==3 then
				t.Name=StrColor(163,53,238,t.Name)
			elseif bonus==2 then
				t.Name=StrColor(0,150,255,t.Name)
			elseif bonus==1 then
				t.Name=StrColor(30,255,0,t.Name)
			else
				t.Name=StrColor(255,255,255,t.Name)
			end
		elseif t.Description then
			if HasLegendaryAffix(t.Item) then
				t.Description=""
			end
			local legAffix=GetLegendaryAffix(t.Item)
			if legendaryEffects[legAffix] then
				local legText=legendaryEffects[legAffix]
				if legAffix==21 then
					local count=0
					for i=0, Map.Monsters.High do
						if Map.Monsters[i].Active then
							local dist=getDistanceToMonster(Map.Monsters[i])
							if dist<=512 then
								count=count+1
							end
						end
					end
					local dmg=math.min(count*5,100)
					legText=legText .. "\nCurrent bonus Damage: " .. dmg .. "%"
				elseif legAffix==22 then
					local count=0
					for i=0, Map.Monsters.High do
						if Map.Monsters[i].Active then
							local dist=getDistanceToMonster(Map.Monsters[i])
							if dist<=512 then
								count=count+1
							end
						end
					end
					local red=round(math.min(1-0.97^count,0.5)*10000)/100
					legText=legText .. "\nCurrent Reduction: " .. red .. "%"
				end
				t.Description = StrColor(255,255,30,legText) .. t.Description
			end
			if t.Item.Bonus2>0 then	
				if (t.Item.MaxCharges>=0 and bonusEffects[t.Item.Bonus2]~= nil) or enchantList[t.Item.Bonus2] then
					text=checktext(t.Item.MaxCharges,t.Item.Bonus2,t.Item)
				else
					text=Game.SpcItemsTxt[t.Item.Bonus2-1].BonusStat
				end
				t.Description = StrColor(255,255,153,text) .. "\n\n" .. t.Description
			end
			if t.Item.Bonus>0 and t.Item.Bonus2==0 and extraDescription then
				local enchantNumber=CraftSpecialEnchant(t.Item)
				if enchantNumber then
					if (t.Item.MaxCharges>=0 and bonusEffects[enchantNumber]~= nil) or enchantList[enchantNumber] then
						text=checktext(t.Item.MaxCharges,enchantNumber,t.Item)
					else
						text=Game.SpcItemsTxt[enchantNumber-1].BonusStat
					end
					t.Description = StrColor(100,100,100,text) .. "\n\n" .. t.Description
					vars.extraShown=true
				end
			end
			if t.Item.Bonus>0 and t.Item.BonusStrength>0 then
				if not extraDescription and not vars.extraShown then
					t.Description = t.Description .. "\n\n" .. StrColor(100,100,100,"Press alt to show craftable stats")
				end
			end
		end
		if extraDescription and t.Description then
			local txt="\n\nItem Bonus Power: " .. t.Item.MaxCharges .. "/" .. GetPrimordialCharges(math.huge)
			t.Description =t.Description .. StrColor(100,100,100, txt)
		end
	end
end

-- was zzMaw-Items.lua
local function signed(value)
	if value < 0 then
		return StrColor(255, 64, 64, tostring(value))
	end
	return "+" .. value
end

local function sortedKeys(t)
	local keys = {}
	for k in pairs(t) do
		keys[#keys + 1] = k
	end
	table.sort(keys)
	return keys
end

local function tooltipArtifactScaling(t)
	if not (t.Description and IsArtifactItem(t.Item)) then
		return
	end
	local bonuses = MawCore.Artifacts.BonusesOf(t.Item)
	local cut = t.Description:find("%(Special")
	if cut then
		t.Description = t.Description:sub(1, cut - 1)
	end
	local prefix = t.Description:match("^Quest Item:%s*") or ""
	local rest = t.Description:sub(#prefix + 1)
	if rest:sub(1, 1) == "(" then
		local close = rest:find(")", 1, true)
		if close then
			t.Description = prefix .. rest:sub(close + 1):gsub("^%s+", "")
		end
	end
	local lines = {}
	for _, stat in ipairs(sortedKeys(bonuses.Stats)) do
		local name = itemStatName and itemStatName[stat + 1]
		if name then
			local value = bonuses.Stats[stat]
			lines[#lines + 1] = name .. ": " .. (value >= 65000 and "Immune" or signed(value))
		end
	end
	for _, skill in ipairs(sortedKeys(bonuses.Skills)) do
		local name = Game.SkillNames[skill]
		if name then
			lines[#lines + 1] = StrColor(255, 255, 153, name .. " skill")
				.. ": " .. signed(bonuses.Skills[skill])
		end
	end
	if MawArtifactOnHitText then
		for _, line in ipairs(MawArtifactOnHitText(t.Item) or {}) do
			lines[#lines + 1] = StrColor(255, 170, 60, line)
		end
	end
	if #lines > 0 then
		t.Description = t.Description .. "\n\n" .. table.concat(lines, "\n")
	end
	t.Description = t.Description .. StrColor(120, 240, 255,
		"\n\nArtifact Level: " .. round(MawCore.Artifacts.LevelOf(t.Item)))
end

-- was zzMaw-Items.lua
local function tooltipArtifactBaseStats(t)
	if IsArtifactId(t.Item.Number) or table.find(ancientWeapons,t.Item.Number) then 
		if t.Type then
			local id=Game.CurrentPlayer
			if id<0 or id>Party.High then
				id=0
			end
			local txt=Game.ItemsTxt[t.Item.Number]

			if (txt.Skill>=8 and txt.Skill<=11) or txt.Skill==40 then
				local power=MawCore.ItemLevel.PowerFor(MawCore.Artifacts.LevelOf(t.Item))
				local ac=txt.Mod2+txt.Mod1DiceCount
				ac=ac+round(MawCore.Formulas.chargesArmorAC(referenceAC[t.Item.Number] or ac, power))
				ac=math.ceil(ac*MawCore.Artifacts.BaseMult(t.Item))
				ac=round(ac*ItemQualityMult(t.Item))
				if ac>0 then
					t.BasicStat= "Armor: +" .. ac .. MawQualityText(t.Item)
				end
			end
			if txt.EquipStat<=2 then
				local bonus,lo,hi=GetWeaponDamageMinMax(t.Item)
				t.BasicStat= "Attack: +" .. bonus .. "  Damage: " .. lo .. "-" .. hi
					.. MawQualityText(t.Item)
			end
			local pl=Party[id]
			local skill=GetWeaponSkillFor(pl, t.Item)
			if baseRecovery[skill] then
				t.Type = t.Type .. "\nAttack Speed: " .. getItemRecovery(t.Item, pl.LevelBase, skill)/100
			end
		end
	end
end

-- was zzMaw-Items.lua
local function tooltipStatCompare(t)
	--partyLevel=getPartyLevel()
	--maxItemBolster=(partyLevel)/5+20
	--failsafe
	--if Game.freeProgression and t.Item and t.Item.Charges==0 and t.Item.Bonus==0 and t.Item.Bonus2==0 and t.Item.MaxCharges>maxItemBolster then
	--	if not Game.freeProgression then
	--		maxItemBolster=maxItemBolster+10
	--	end
	--	t.Item.MaxCharges=round(partyLevel/5)
	--end
	if t.Description then
		local i=Game.CurrentPlayer
		if i==-1 or i>Party.High then return end
		local equipStat=t.Item:T().EquipStat
		if equipStat<=11 then 
			local pl=Party[i]
			local hp=pl.HP
			local sp=pl.SP
			--the pools only exist with Buff Rework on
			local maxHP=vars.currentHPPool and vars.currentHPPool[i]
			local maxSP=vars.currentManaPool and vars.currentManaPool[i]
			local playerIndex=pl:GetIndex()
			local oldDPS1, oldDPS2, oldDPS3, oldVitality, _, oldTaken, oldWorst=calcPowerVitality(pl)
			--substitute item
			local slot=slotMap[equipStat]
			local itemBackup={}
			local it=pl:GetActiveItem(slot)
			if it then
				--backup item
				itemBackup["BodyLocation"]=it.BodyLocation
				itemBackup["Bonus"]=it.Bonus
				itemBackup["Bonus2"]=it.Bonus2
				itemBackup["BonusExpireTime"]=it.BonusExpireTime
				itemBackup["BonusStrength"]=it.BonusStrength
				itemBackup["Broken"]=it.Broken
				itemBackup["Charges"]=it.Charges
				itemBackup["Condition"]=it.Condition
				itemBackup["Hardened"]=it.Hardened
				itemBackup["Identified"]=it.Identified
				itemBackup["MaxCharges"]=it.MaxCharges
				itemBackup["Number"]=it.Number
				itemBackup["Owner"]=it.Owner
				itemBackup["Refundable"]=it.Refundable
				itemBackup["Stolen"]=it.Stolen
				itemBackup["TemporaryBonus"]=it.TemporaryBonus
				
				--substitute item
				it.BodyLocation=t.Item.BodyLocation
				it.Bonus=t.Item.Bonus
				it.Bonus2=t.Item.Bonus2
				it.BonusExpireTime=t.Item.BonusExpireTime
				it.BonusStrength=t.Item.BonusStrength
				it.Broken=t.Item.Broken
				it.Charges=t.Item.Charges
				it.Condition=t.Item.Condition
				it.Hardened=t.Item.Hardened
				it.Identified=t.Item.Identified
				it.MaxCharges=t.Item.MaxCharges
				it.Number=t.Item.Number
				it.Owner=t.Item.Owner
				it.Refundable=t.Item.Refundable
				it.Stolen=t.Item.Stolen
				it.TemporaryBonus=t.Item.TemporaryBonus
			else
				return
			end
			mawRefresh(playerIndex)
			mawRefresh(playerIndex)
			
			local newDPS1, newDPS2, newDPS3, newVitality, _, newTaken, newWorst=calcPowerVitality(pl)
			local increaseDPSPercent=round(math.max(newDPS1, newDPS2, newDPS3)/math.max(oldDPS1, oldDPS2, oldDPS3)*10000-10000)/100
			local increaseVitalityPercent=round(newVitality/oldVitality*10000-10000)/100
			local function pct(x)
				x=round(x*10000)/100
				if x<0 then
					return StrColor(255,0,0, x .. "%")
				elseif x>0 then
					return StrColor(0,255,0, "+" .. x .. "%")
				end
				return "0%"
			end
			if vars.AusterityMode then
				--Austerity: melee / ranged / spell power each on their own (as M/R and spell
				--power on the character sheet); "-" when there is none before or after
				local function change(new, old)
					if old>0 then
						return pct(new/old-1), round((new/old-1)*10000)~=0
					elseif new>0 then
						return StrColor(0,255,0, "new"), true
					end
					return "-", false
				end
				local m, mChanged=change(newDPS1, oldDPS1)
				local r, rChanged=change(newDPS2, oldDPS2)
				local sp, sChanged=change(newDPS3, oldDPS3)
				if mChanged or rChanged or sChanged then
					t.Description = t.Description .. "\n\n" .. "Power M/R/S: " .. m .. " / " .. r .. " / " .. sp
				end
			elseif increaseDPSPercent<0 then
				t.Description = t.Description .. "\n\n" .. "Power: " .. StrColor(255,0,0,increaseDPSPercent .. "%")
			elseif increaseDPSPercent>0 then
				t.Description = t.Description .. "\n\n" .. "Power: " .. StrColor(0,255,0,"+" .. increaseDPSPercent .. "%")
			end
			if vars.AusterityMode then
				--Austerity: vitality / average mitigation / lowest mitigation, the last two as
				--old damage taken / new damage taken - 1 (taken 50% -> 40% shows +25%)
				local avgMit=oldTaken/newTaken-1
				local lowMit=oldWorst/newWorst-1
				if increaseVitalityPercent~=0 or round(avgMit*10000)~=0 or round(lowMit*10000)~=0 then
					t.Description = t.Description .. "\n" .. "Vitality / avg mit / low mit: "
						.. pct(increaseVitalityPercent/100) .. " / " .. pct(avgMit) .. " / " .. pct(lowMit)
				end
			elseif increaseVitalityPercent<0 then
				t.Description = t.Description .. "\n" .. "Vitality: " .. StrColor(255,0,0, increaseVitalityPercent .. "%")
			elseif increaseVitalityPercent>0 then
				t.Description = t.Description .. "\n" .. "Vitality: " .. StrColor(0,255,0,"+" .. increaseVitalityPercent .. "%")
			end
			--restore item
			it.BodyLocation=itemBackup["BodyLocation"]
			it.Bonus=itemBackup["Bonus"]
			it.Bonus2=itemBackup["Bonus2"]
			it.BonusExpireTime=itemBackup["BonusExpireTime"]
			it.BonusStrength=itemBackup["BonusStrength"]
			it.Broken=itemBackup["Broken"]
			it.Charges=itemBackup["Charges"]
			it.Condition=itemBackup["Condition"]
			it.Hardened=itemBackup["Hardened"]
			it.Identified=itemBackup["Identified"]
			it.MaxCharges=itemBackup["MaxCharges"]
			it.Number=itemBackup["Number"]
			it.Owner=itemBackup["Owner"]
			it.Refundable=itemBackup["Refundable"]
			it.Stolen=itemBackup["Stolen"]
			it.TemporaryBonus=itemBackup["TemporaryBonus"]
			mawRefresh(playerIndex)
			mawRefresh(playerIndex)
			--restore hp
			pl.HP=hp
			pl.SP=sp
			if GetLegendaryAffix(t.Item)==32 then
				buffManaLock()
			end
			if vars.currentHPPool then vars.currentHPPool[i]=maxHP end
			if vars.currentManaPool then vars.currentManaPool[i]=maxSP end
		end
	end
end

-- was zzMaw-Items.lua
local function tooltipLevelRequirement(t)
	if IsEnchantableItem(t.Item) then 
		if t.Description then
			
			local levelRequired=GetLevelRquirement(t.Item)
			local txt=""
			local id=Game.CurrentPlayer
			if id<0 or id>Party.High then
				id=0
			end
			local plLvl=Party[id].LevelBase
			if plLvl<levelRequired then
				txt=StrColor(255,0,0,"\n\nLevel Required: " .. levelRequired)
			end
			if IsCelestialItem(t.Item) then
				txt=StrColor(120, 240, 255,"\n\nCelestial Items cannot be upgraded with Gems or the Crafting Cube, but scale with player level, up to level 500.")
			end
			t.Description = t.Description .. txt
			
		end	
		
		--attack speed tooltip
		local id=Game.CurrentPlayer
		if id<0 or id>Party.High then
			id=0
		end
		local skill=GetWeaponSkillFor(Party[id], t.Item)
		if t.Type and baseRecovery[skill] then
			t.Type = t.Type .. "\nAttack Speed: " .. getItemRecovery(t.Item, 0, skill)/100
		end
	end
end

-- was zzMaw-Items.lua
local function tooltipFireAura(t)
	if t.Item:T().EquipStat==0 or t.Item:T().EquipStat==1 or t.Item:T().EquipStat==2 then 
		if t.Description then
			if vars.MAWSETTINGS.buffRework=="ON" and vars.mawbuff[4] then --fire aura
				if Game.CurrentPlayer>=0 and Game.CurrentPlayer<=Party.High then
					local pl=Party[Game.CurrentPlayer]
					local s, m, level=getBuffSkill(4)
					if m>=1 then
						local name={"Fire","Flame","Inferno","Hell",[0]=""}
						local damage=calcFireAuraDamage(pl, t.Item, 0, false, false, "tooltip")
						if damage then
							local spellDamage=calcFireAuraDamage(pl, t.Item, 0, false, true, "tooltip")
							local txt=name[m] .. " Aura: adds " .. damage .. " Fire Damage to weapon attacks and " .. spellDamage .. " to spells" .. SpellEnchantShareText(pl) .. "\n\n"
							t.Description=StrColor(255,255,153,txt) .. t.Description
						end
					end
				end
			end
			if vars.MAWSETTINGS.buffRework=="ON" and vars.mawbuff[91] then --vampiric aura
				local s, m, level=getBuffSkill(91)
				if m>=1 then
					t.Description=StrColor(255,255,153,"Vampiric Aura: damage done will restore player HP.\n\n") .. t.Description
				end
			end
		end
	end
end

-- was zzMaw-Maps.lua
local function tooltipMapLevel(t)
	local it=t.Item
	if it.Number==290 and t.Enchantment then
		local baseMap=mapLevels[Game.MapStats[it.BonusStrength].Name]
		local baseLevel=round((baseMap.Low+baseMap.Mid+baseMap.High)/3)
		t.Enchantment="Map Level: " .. it.MaxCharges*10+20+baseLevel
		local power=0
		if it.Bonus==0 then
			if it.BonusExpireTime>0 then
				power=power+1
			end
			if it.Bonus2>0 then
				power=power+1
			end
			if it.Charges>0 then
				power=power+1
				if it.Charges>=1000 then
					power=power+1
				end
			end
		else
			power=it.Bonus
		end
		t.Enchantment=t.Enchantment .. StrColor(0, 127, 255,"\n+" .. round((it.MaxCharges*power+power*20)/8*1.5) .. "% craft items drop chances "  .. "\n+" .. round((it.MaxCharges*power+power*20)/4) .. "% item quality " .. "%\n+" .. round((it.MaxCharges*power+power*20)/3) .. "% monster density")	
	end
	if it.Number==290 and t.Name then
		t.Name=Game.MapStats[it.BonusStrength].Name .. " Map"
	end
	
	if it.Number==290 and t.Description then
		local power=it.MaxCharges
		local mapAffixes={
			[0]="",
			[1]="Monsters deal " .. getMapAffixPower(1, power) .. "% increased damage",
			[2]="Monsters have " .. getMapAffixPower(2, power) .. "% critical chance",
			[3]="Monsters have " .. getMapAffixPower(3, power) .. "% chance to cast fireball",
			[4]="Monsters have " .. getMapAffixPower(4, power) .. "% chance to cast dragon breath",
			[5]="Monsters reflect " .. getMapAffixPower(5, power) .. "% of physical damage",
			[6]="Monsters reflect " .. getMapAffixPower(6, power) .. "% of magic damage",
			[7]="Monsters regenerate " .. getMapAffixPower(7, power) .. "%HP per second",
			[8]="Monsters have " .. getMapAffixPower(8, power) .. "% chance to ignore status resistance",
			[9]="Monsters have " .. getMapAffixPower(9, power) .. "% chance to summon a monster upon death",
			[10]="Monsters deal " .. getMapAffixPower(10, power) .. "% of player hp as damage",
			[11]="Monsters have " .. getMapAffixPower(11, power) .. "% increased movement speed",
			[12]="Monsters resistances are increased by " .. getMapAffixPower(12, power),
			[13]="Monsters have " .. getMapAffixPower(13, power) .. "% extra chance to resist control effects",
			[14]="Monsters have " .. getMapAffixPower(14, power) .. "% chance to deal energy damage",
			[15]="Monsters have " .. getMapAffixPower(15, power) .. "% increased HP",
			[16]="Boss density increased by " .. getMapAffixPower(16, power) .. "%",
			[17]="Monsters have " .. getMapAffixPower(17, power) .. "% be an higher tier",
			[18]="Bosses have " .. getMapAffixPower(18, power) .. "% increased HP and damage",
			[19]="Monsters have " .. getMapAffixPower(19, power) .. "% chance to become a boss",
			[20]="Players critical chance reduced by " .. getMapAffixPower(20, power) .. "%",
			[21]="Players critical damage reduced by " .. getMapAffixPower(21, power) .. "%",
			[22]="Players HP/SP regen reduced by " .. getMapAffixPower(22, power) .. "%",
			[23]="Players physical damage reduced by " .. getMapAffixPower(23, power) .. "%",
			[24]="Players magic damage reduced by " .. getMapAffixPower(24, power) .. "%",
			[25]="Players movement speed reduced by " .. getMapAffixPower(25, power) .. "%",
			[26]="Players attack speed reduced by " .. getMapAffixPower(26, power) .. "%",
			[27]="Players spell recovery speed increased by " .. getMapAffixPower(27, power) .. "%",
			[28]="Players armor reduced by " .. getMapAffixPower(28, power) .. "%",
			[29]="Players resistances reduced by " .. getMapAffixPower(29, power) .. "%",
			[30]="Players have a " .. getMapAffixPower(30, power) .. "% chance to miss attacks",
			[31]="Healing reduced by " .. getMapAffixPower(31, power) .. "%",
			[32]="Leech reduced by " .. getMapAffixPower(32, power) .. "%",
			[33]="Buff effects reduced by " .. getMapAffixPower(33, power) .. "%",
		}
		
		local txt=""
		local bonus=it.Bonus
		if bonus==0 then
			bonus=4
		end
		if it.Charges>0 then
			if it.Charges>=1000 then
				if bonus>=4 then
					txt=StrColor(255,255,153,"- " .. mapAffixes[math.floor(it.Charges/1000)]) .. "\n\n" .. txt
				else
					txt=StrColor(100,100,100,"- " .. mapAffixes[math.floor(it.Charges/1000)]) .. "\n\n" .. txt
				end
			end
			if it.Charges%1000>0 then
				if bonus>=3 then
					txt=StrColor(255,255,153,"- " .. mapAffixes[it.Charges%1000]) .. "\n\n" .. txt
				else
					txt=StrColor(100,100,100,"- " .. mapAffixes[it.Charges%1000]) .. "\n\n" .. txt
				end
			end
		end
		if it.Bonus2>0 then
			if bonus>=2 then
				txt=StrColor(255,255,153,"- " .. mapAffixes[it.Bonus2]) .. "\n\n" .. txt
			else
				txt=StrColor(100,100,100,"- " .. mapAffixes[it.Bonus2]) .. "\n\n" .. txt
			end
		end
		if it.BonusExpireTime>0 then
			txt=StrColor(255,255,153,"- " .. mapAffixes[it.BonusExpireTime]) .. "\n\n" .. txt
		end
		t.Description="\n" .. txt .. "Creator's Hourglass and Eye of the void can be used to unlock new affixes, Crafting Cube to change the Map and emerald of power to increase the map Level.\nUsing this map will teleport you to the entrance."
	end
end

-- was zzMaw-MultiBag.lua, draws the bag buttons under the item box
local function tooltipMultibagButtons(t)
	drawBagButtonsUnderItemBox()
end

-- was zzMaw-Spells.lua
local mastery={"Novice","Expert","Master","Grandmaster"}
local function tooltipSkillBooks(t)
	local it=t.Item
	if it.Number>=971 and it.Number<980 then
		local identify=Game.ItemsTxt[it.BonusStrength].IdRepSt
		local m=1
		if identify>=15 then
			m=4
		elseif identify>=10 then
			m=3
		elseif identify>=5 then
			m=2
		end
		local id=Game.CurrentPlayer
		if id<0 or id>Party.High then return end
		local pl=Party[Game.CurrentPlayer]
		local s2,m2=SplitSkill(pl.Skills[t.Item.Number-959])
		if m2>=m then
			it.Number=it.BonusStrength
		end
		if t.Description then
			local name=Skillz.getName(t.Item.Number-959)
			t.Description=t.Description .. StrColor(255,0,0, "\n\nYou need at least " .. mastery[m] .. " skill in " ..  name .. " to open the book")
		end
	end
end

Tooltip.addSection("alchemy-potions", 100, tooltipPotions)
Tooltip.addSection("alchemy-reagent-power", 110, tooltipReagentPower)
Tooltip.addSection("alchemy-orbs-gems", 120, tooltipOrbsGems)
Tooltip.addSection("alchemy-craft-with-held-item", 130, tooltipCraftWithHeldItem)
Tooltip.addSection("items-enchant-stats", 200, tooltipEnchantStats)
Tooltip.addSection("items-artifact-scaling", 210, tooltipArtifactScaling)
Tooltip.addSection("items-artifact-base-stats", 220, tooltipArtifactBaseStats)
Tooltip.addSection("items-stat-compare", 230, tooltipStatCompare)
Tooltip.addSection("items-level-requirement", 240, tooltipLevelRequirement)
Tooltip.addSection("items-fire-aura", 250, tooltipFireAura)
Tooltip.addSection("maps-map-level", 300, tooltipMapLevel)
Tooltip.addSection("multibag-buttons", 310, tooltipMultibagButtons)
Tooltip.addSection("spells-skill-books", 320, tooltipSkillBooks)