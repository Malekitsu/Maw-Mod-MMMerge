--Item tooltip sections live in Scripts/Modules/MawCore/Tooltip.lua.
--Every successful craft ends the same way: glow the item on the paper doll
--and play the enchant sound. Also called from Global/zzMAWPotions.lua.
function ShowCraftedItemEffect(it)
	MawCore.Engine.showItemEffect(it)
	evt.PlaySound(12070)
end

function events.GameInitialized2()
	storePotionsNames={}
	for i=232,263 do
		storePotionsNames[i]=Game.ItemsTxt[i].Name
	end
	for i=252, 263 do
		Game.ItemsTxt[i].Picture="item182"
	end
	
	for i=264,299 do
		Game.ItemsTxt[i].Name="Potion Deleted in MAW"
	end
end
function events.LoadMap()
	if vars.AusterityMode then
		for i=232,237 do
			Game.ItemsTxt[i].Name="Potion Deleted in Austerity"
		end
		for i=252,256 do
			Game.ItemsTxt[i].Name="Potion Deleted in Austerity"
		end
		for i=261,263 do
			Game.ItemsTxt[i].Name="Potion Deleted in Austerity"
		end
	else
		for i=232,263 do
			Game.ItemsTxt[i].Name=storePotionsNames[i]
		end
	end
end

function events.LoadMap()
	if vars.AusterityMode == true then
		for i=0, Party.High do
			Party[i].Skills[const.Skills.IdentifyMonster] = JoinSkill(10, const.GM)
		end
	end
end

function events.LoadMap()
	vars.PlayerAlchemyBuffs=vars.PlayerAlchemyBuffs or {}
	for i=0,Party.High do
		local index=Party[i]:GetIndex()
		if not vars.PlayerAlchemyBuffs[index] or not vars.PlayerAlchemyBuffs[index]["Stoned"] then
			vars.PlayerAlchemyBuffs[index]={}
			for i=1,#itemImmunityMapping[246] do
				vars.PlayerAlchemyBuffs[index][itemImmunityMapping[246][i]]=0
			end
		end
	end
	vars.BlackPotions=vars.BlackPotions or {}
end

function events.UseMouseItem(t)
	--override
	local it=Mouse.Item
	if it.Number<221 or it.Number>=300 or it.Number==290 then return end
	t.Allow=false
	if it.Bonus>POTION_POWER_CAP then
		it.Bonus=POTION_POWER_CAP
	end
	local pl=Party[t.PlayerSlot]
	local index=pl:GetIndex()
	local delay=pl.RecoveryDelay
	local action=-1
	local currentPlayer=Game.CurrentPlayer
	vars.buffToIgnore=vars.buffToIgnore or {}
	vars.buffToIgnore[t.PlayerSlot]=vars.buffToIgnore[t.PlayerSlot] or {}
	
	local bonusDuration=0
	for i=0,Party.High do
		local s,m=SplitSkill(Party[i]:GetSkill(const.Skills.Alchemy))
		if m>=4 then
			bonusDuration = math.max(bonusDuration, const.Minute * 6 * s)
		end
	end
	local potionDuration = const.Hour*6 + bonusDuration
	
	if delay==0 then
		action=t.PlayerSlot
	else
		local id=Game.CurrentPlayer
		if id>=0 and id<=Party.High then
			delay=Party[id].RecoveryDelay
			if delay==0 then
				action=id
			end
		end
	end
	if action==-1 then
		for i=0,Party.High do
			if action==-1 then
				delay=Party[i].RecoveryDelay
				if delay==0 then
					action=i
				end
			end
		end
	end
	if action==-1 then
		Game.ShowStatusText("Player must be active to consume the potion")
		return
	end
	--check power
	if potionPowerRequirement[it.Number] and potionPowerRequirement[it.Number]>Mouse.Item.Bonus then
		Game.ShowStatusText("This potion has not enough power")
		return
	end
	--healing potion
	if it.Number==222 then
		pl.HP=math.min(pl:GetFullHP(),pl.HP+GetPotionHeal(222, it.Bonus))
	--mana potion
	elseif it.Number==223 then
		pl.SP=math.min(pl:GetFullSP(),pl.SP+GetPotionHeal(223, it.Bonus))
	end
	if it.Number==247 then
		pl.HP=math.min(pl:GetFullHP(),pl.HP+GetPotionHeal(247, it.Bonus))
	--mana potion
	elseif it.Number==248 then
		pl.SP=math.min(pl:GetFullSP(),pl.SP+GetPotionHeal(248, it.Bonus))
	end
	local heal=POTION_HEAL[it.Number]
	if heal and heal.pool=="HP" and pl.HP>0 then
		MawReviveRecovery(pl, const.Condition.Unconscious)
	end
	--Regen
	if it.Number==233 then
		Buff=pl.SpellBuffs[const.PlayerBuff.Regeneration]
		Buff.ExpireTime = Game.Time+potionDuration
		Buff.Skill=JoinSkill(it.Bonus/2,4)
		vars.buffToIgnore[t.PlayerSlot][const.PlayerBuff.Regeneration]=Game.Time+potionDuration
	end
	--mana regen
	if it.Number==232 then
		vars.bonusMeditation=vars.bonusMeditation or {}
		vars.bonusMeditation[index]={Game.Time+potionDuration, math.ceil(it.Bonus^0.5/1.5) + 1}
	end
	------------------------
	--STATUS IMMUNITY POTIONS--
	------------------------
	if it.Number==237 then
		Party.SpellBuffs[13].ExpireTime=Game.Time+potionDuration
		Party.SpellBuffs[13].Power=5+math.floor(it.Bonus/10)
		Party.SpellBuffs[13].Skill=3
		if it.Bonus>=50 then
			Party.SpellBuffs[13].Skill=4
		end
		vars.magicResistancePotionExpire=Game.Time+potionDuration
	end
	
	if itemImmunityMapping[it.Number] then 
		if table.find(itemImmunityMapping[it.Number], "Unconscious") then
			MawReviveRecovery(pl, const.Condition.Unconscious)
		end
		for i=1,#itemImmunityMapping[it.Number] do
			local txt=itemImmunityMapping[it.Number][i]
			vars.PlayerAlchemyBuffs[index][txt]=Game.Time+potionDuration
			pl[itemImmunityMapping[it.Number][i]]=0
		end
	end
	--------------------
	--BUFFS--
	--------------------
	if itemBuffMapping[it.Number] then
		local buff=itemBuffMapping[it.Number]
		if type(buff)~="table" then
			buff={buff}
		end
		for i=1,#buff do
			local buffID=buff[i]
			pl.SpellBuffs[buffID].ExpireTime=Game.Time+potionDuration
			pl.SpellBuffs[buffID].Skill=0
			vars.buffToIgnore[t.PlayerSlot][buffID]=Game.Time+potionDuration
		end
	end

	if potionBuffSpells[it.Number] then
		for i=1,#potionBuffSpells[it.Number] do
			setPotionBuff(pl, potionBuffSpells[it.Number][i], Game.Time+potionDuration, it.Bonus)
		end
	end
	
	
	-------------------------
	--PERMANENT BUFFS
	------------------------	
	if blackPermanentBuffs[it.Number] then
		--create vars if not in yet
		if not vars.BlackPotions[index] then
			vars.BlackPotions[index]={}
			for key,_ in pairs(blackPermanentBuffs) do 
				for key2,value2 in pairs(blackPermanentBuffs[key]) do
					vars.BlackPotions[index][value2]=0
				end
			end
		end
		--effect
		--it.Bonus was clamped to POTION_POWER_CAP on the way in, so the steps are capped
		--with it: 10 steps, BLACK_POTION_STAT_PER_STEP each
		local power=math.floor(it.Bonus/BLACK_POTION_POWER_PER_STEP)*BLACK_POTION_STAT_PER_STEP
		if it.Number==261 or it.Number==262 then
			power=power*1.5
		end
		for i=1,#blackPermanentBuffs[it.Number] do
			local stat=blackPermanentBuffs[it.Number][i]
			vars.BlackPotions[index][stat]=vars.BlackPotions[index][stat] or 0
			if power>vars.BlackPotions[index][stat] then
				vars.BlackPotions[index][stat]=power
			else
				Game.ShowStatusText("Can't benefit anymore")
				return
			end
		end
	end

	
	--age potions
	if it.Number==258 then
		pl.BirthYear=1172-60+math.floor(Game.Time/const.Year)
		pl.AgeBonus=0
	end
	if it.Number==260 then
		pl.BirthYear=1172-20+math.floor(Game.Time/const.Year)
		pl.AgeBonus=0
	end
	
	--Transcendence: permanent SKILL POINTS, on the same step ladder as the
	--black stat potions above -- one step per 50 power, non-stacking.
	--
	--It cannot be stored the way those are, though: a stat bonus is recomputed
	--from vars.BlackPotions on every read, while skill points are SPENT. So
	--what is remembered is the highest STEP reached, and each drink hands out
	--only the difference. A weaker potion afterwards gives nothing.
	if it.Number==TRANSCENDENCE_POTION then
		local step=math.floor(it.Bonus/BLACK_POTION_POWER_PER_STEP)
		vars.mawTranscendence=vars.mawTranscendence or {}
		local reached=vars.mawTranscendence[index] or 0
		if step<=reached then
			Game.ShowStatusText("Can't benefit anymore")
			return
		end
		pl.SkillPoints=pl.SkillPoints+GetTranscendenceSkillPoints(step)
			-GetTranscendenceSkillPoints(reached)
		vars.mawTranscendence[index]=step
	end
	
	--consume
	if table.find(potionUsingCharges,Mouse.Item.Number) then
		if Mouse.Item.Charges==0 then
			Mouse.Item.Charges=5
		elseif Mouse.Item.Charges>2 then
			Mouse.Item.Charges=Mouse.Item.Charges-1
		elseif Mouse.Item.Charges==2 then
			Mouse.Item.Number=0
		end
	else
		Mouse.Item.Number=0
	end	
	if Party.EnemyDetectorRed or Party.EnemyDetectorYellow then
		Party[action]:SetRecoveryDelay(60)
	end
	pl:ShowFaceAnimation(36)
	evt.PlaySound(143)
	--restore to previous player to avoid inventory issues
	RunNextTick(function()
		if Game.CurrentScreen~=0 then
			Game.CurrentPlayer=currentPlayer
		end
	end)
end

function events.GameInitialized2()
	function events.GetSkill(t)
		if t.Skill==const.Skills.Meditation then
			if vars and vars.bonusMeditation and vars.bonusMeditation[t.PlayerIndex] and vars.bonusMeditation[t.PlayerIndex][1]>Game.Time then
				local base,mastery=SplitSkill(t.Player.Skills[t.Skill])
				t.Result=math.min(t.Result+vars.bonusMeditation[t.PlayerIndex][2], JoinSkill(base*2,mastery))
			end
		end
	end
end

potionUsingCharges={228,229,230,231,232,233,234,235,237,240,241,242,245,247,248,249,250,251,257,263}
potionPowerRequirement={
	[231]=20,
	[235]=20,
	[239]=20,
	[246]=40,
	[256]=50,
}

TRANSCENDENCE_POTION=259
BLACK_POTION_POWER_PER_STEP=50
BLACK_POTION_STAT_PER_STEP=20	--permanent stat a full step buys, per stat in the group

REAGENT_LEVEL_DIVISOR=2
REAGENT_POWER_CAP=255
POTION_POWER_CAP=500

function GetTranscendenceSkillPoints(step)
	return 5*step*step + 15*step
end

blackPermanentBuffs={
	[252]={1,5},
	[253]={2,3},
	[254]={4,6,7},
	[261]={11,12,13,14},
	[262]={15,16},
}
itemBuffMapping = {
	[228] = 7,	 --haste
	[229] = 8, 	 --heroism
    [230] = 1,	 --bless
	[231] = {11,13}, -- shield, Preservation
    [234] = 14,  --stoneskin
    [235] = 23,  --water breathing
	
    [240] = {19,15},  --might, accuracy
    [241] = {17,20},  --intellect, personality
    [242] = {16,21,18},  --endurance, speed, luck
    [245] = {7,8,1},  --Champions
    [249] = {5,0,22,3}, --elemental
    [250] = {9,2},  --self
    [251] = {11,13,14},  --Paladins
    [257] = {19,15,17,20,16,21,18},  --stats
    [263] = {5,0,22,3,9,2},  --resistances
}

--spell ids as buffPower/buffSpell key them: 3 fire res, 14 air res, 25 water
--res, 36 earth res, 58 mind res, 69 body res, 50 preservation
potionBuffSpells = {
	[228] = {const.Spells.Haste},
	[229] = {const.Spells.Heroism},
	[230] = {const.Spells.Bless},
	[231] = {const.Spells.Shield, 50},
	[234] = {const.Spells.StoneSkin},
	[245] = {const.Spells.Haste, const.Spells.Heroism, const.Spells.Bless},	--Champions
	[249] = {3, 14, 25, 36},												--Elemental
	[250] = {58, 69},														--Self
	[251] = {const.Spells.Shield, 50, const.Spells.StoneSkin},				--Paladins
	[257] = {83},														--Day of the Gods: the 7 stats, as a %
	[263] = {85},														--Day of Protection: every resistance, no stats
}

itemImmunityMapping = {
	[224] = {"Weak","Asleep"},
	[225] = {"Disease1","Disease2","Disease3","Poison1","Poison2","Poison3"},
	[226] = {"Cursed","Paralyzed"},
	[227] = {"Afraid","Insane"},
	[239] = {"Stoned"},
	[246] = {"Weak","Asleep","Disease1","Disease2","Disease3","Poison1","Poison2","Poison3","Cursed","Paralyzed","Afraid","Insane","Stoned","Unconscious"}
}


function events.DoBadThingToPlayer(t)
	if t.Allow==true and vars.PlayerAlchemyBuffs[t.Player:GetIndex()] then
		if t.Thing==1 then
			if vars.PlayerAlchemyBuffs[t.Player:GetIndex()]["Cursed"]>Game.Time then
				t.Allow=false
				Game.ShowStatusText("Curse Immunity")
			end
		elseif t.Thing==2 then
			if vars.PlayerAlchemyBuffs[t.Player:GetIndex()]["Weak"]>Game.Time then
				t.Allow=false
				Game.ShowStatusText("Weakness Immunity")
			end 
		elseif t.Thing==3 then
			if vars.PlayerAlchemyBuffs[t.Player:GetIndex()]["Asleep"]>Game.Time then
				t.Allow=false
				Game.ShowStatusText("Forced Sleep Immunity")
			end 
		elseif t.Thing==5 then
			if vars.PlayerAlchemyBuffs[t.Player:GetIndex()]["Insane"]>Game.Time then
				t.Allow=false
				Game.ShowStatusText("Insanity Immunity")
			end 
		elseif t.Thing==6 or t.Thing==7 or t.Thing==8 then
			if vars.PlayerAlchemyBuffs[t.Player:GetIndex()]["Poison1"]>Game.Time then
				t.Allow=false
				Game.ShowStatusText("Poison Immunity")
			end 
		elseif t.Thing==9 or t.Thing==10 or t.Thing==11 then
			if vars.PlayerAlchemyBuffs[t.Player:GetIndex()]["Disease1"]>Game.Time then
				t.Allow=false
				Game.ShowStatusText("Disease Immunity")
			end 
		elseif t.Thing==12 then
			if vars.PlayerAlchemyBuffs[t.Player:GetIndex()]["Paralyzed"]>Game.Time then
				t.Allow=false
				Game.ShowStatusText("Paralysis Immunity")
			end 
		elseif t.Thing==13 then
			if vars.PlayerAlchemyBuffs[t.Player:GetIndex()]["Unconscious"] and vars.PlayerAlchemyBuffs[t.Player:GetIndex()]["Unconscious"]>Game.Time then
				t.Allow=false
				Game.ShowStatusText("Unconscious Immunity")
			end 
		elseif t.Thing==15 then
			if vars.PlayerAlchemyBuffs[t.Player:GetIndex()]["Stoned"]>Game.Time then
				t.Allow=false
				Game.ShowStatusText("Petrify Immunity")
			end 
		elseif t.Thing==23 then
			if vars.PlayerAlchemyBuffs[t.Player:GetIndex()]["Afraid"]>Game.Time then
				t.Allow=false
				Game.ShowStatusText("Fear Immunity")
			end
		end
	end
end

POTION_HEAL={
	[222]={pool="HP", flat=20, share=0.25},
	[223]={pool="SP", flat=10, share=0.25},
	[247]={pool="HP", flat=50, share=0.35},
	[248]={pool="SP", flat=50, share=0.35},
}

function GetPotionHeal(number, power)
	local h=POTION_HEAL[number]
	if not h then
		return 0
	end
	power=power or 0
	local pool=h.pool=="SP" and getPlayerEstimatedMana(power) or getPlayerEstimatedHealth(power)
	return round(h.flat + pool*h.share)
end

potionText={
	[222] = "",
	[223] = "",
	[224] = "Cures and prevents Weakness and inducted Sleep for 6 hours.",
	[225] = "Cures and prevents Disease and Poison for 6 hours.",
	[226] = "Cures and prevents Curse and Paralysis for 6 hours.",
	[227] = "Cures and prevents Fear and Insanity for 6 hours.",
	[228] = "Increases Speed for 6 Hours",
	[229] = "Increases Melee damage by 5+(0.5 x Power) for 6 Hours",
	[230] = "Increases Attack by 5+(0.5 x Power) for 6 Hours",
	[231] = "Grants Preservation and Shield (as the spell) for 6 Hours\nRequire 20 power to work.\n",
	[232] = "Grants bonus to Meditation skill for 6 hours.",
	[233] = "Regenerates Health for 6 hours.",
	[234] = "Increases Armor Class  by 5+(0.5 x Power) for 6 Hours",
	[235] = "Prevents drowning damage for 6 hours.\nRequire 20 power to work.\n",
	[236] = "Increases item's roughness, making it more resistant to breaking.\n",
	[237] = "Grant 5 +1 per 10 potion power charges of Magic Protection (as the spell) for 6 hours.\nFrom 50 power on will protect also from death and eradication.\n",
	[238] = "Grant 1 enchant to an unenchanted item, based on potion Power.\nRequire at least 20 power to work.\n",
	[239] = "Cures and prevent Stoned condition for 6 hours.\nRequire 20 power to work.\n",
	[240] = "Temporarily increases by 10+(1 x Power) Might and Accuracy for 6 hours.",
	[241] = "Temporarily increases by 10+(1 x Power) Intellect and Personality for 6 hours.",
	[242] = "Temporarily increases by 10+(1 x Power) Endurance, Speed and Luck for 6 hours.",
	[243] = "Adds a random tier 2 elemental damage enchant to a weapon\nRequire 40 power to work.\n",
	[244] = "Adds 'of Swiftness' property to a non-magic weapon.\nRequire 40 power to work.\n",
	[245] = "Provides Haste+Heroism+Bless.",
	[246] = "Removes and prevents all conditions, except Dead and Eradication, for 6 hours.\nRequire 40 power to work.\n",
	[247] = "Heals based on the potion's power of hit points.",
	[248] = "Restores based on the potion's power of spell points.",
	[249] = "Increases temporary Fire, Air, Water and Earth resistance. (Dark)",
	[250] = "Increases temporary Mind and Body resistance. (Light)",
	[251] = "Provides Shield+Stone Skin+Preservation.",
	[252] = "Permanently adds 20 per 50 potion power to permanent Might and Accuracy.\nPreviously gained bonus do not stack.\n",
	[253] = "Permanently adds 20 per 50 potion power to permanent Intellect and Wisdom.\nPreviously gained bonus do not stack.\n",
	[254] = "Permanently adds 20 per 50 potion power to permanent Endurance, Speed and Luck.\nPreviously gained bonus do not stack.\n",
	[255] = "Permanently adds a random tier 3 elemental damage enchant to a weapon.\nRequire 50 power to work.\n",
	[256] = "Permanently adds 'of Darkness' property to a non-magic weapon.\nRequire 100 power to work.\n",
	[257] = "Increases all Seven Statistics temporarily by 10+(1 x Power) for 6 hours.",
	[258] = "Fix caracter age at 60.\nRequire 50 power to work.\n",
	[259] = "Permanently grants Skill Points.",
	[260] = "Fix caracter age at 20.\nRequire 50 power to work.\n",
	[261] = "Permanently adds 30 per 50 potion power to Fire, Air, Water and Earth Resistance, single-use.\nRequire 50 power per step to work.\nPreviously gained bonus do not stack.\n",
	[262] = "Permanently adds 30 per 50 potion power to Mind and Body Resistance, single-use.\nRequire 50 power per step to work.\nPreviously gained bonus do not stack.\n",
	[263] = "Increases all resistances temporarily by 10+ (1 x Power) for 6 hours.",
}

function events.GameInitialized2()
	local function pct(spell, power)
		return round(GetBuffMultiplier(spell, GetPotionBuffSkill(power, spell),
			POTION_BUFF_MASTERY)*1000)/10
	end
	local function statPct(power)
		return round(GetBuffStatPct(GetPotionBuffSkill(power))*100)
	end
	--Day of the Gods: the 'light' curve, and the wide span that matches it
	local function statPctLight(power)
		return round(GetBuffStatPct(GetPotionBuffSkill(power, 83), true)*100)
	end
	--the fraction of a normal buff this potion's power is worth
	local function strength(power)
		return round(GetPotionBuffFraction(power)*100)
	end

	potionText[228]=function(power)
		return "Increases your Attack Speed by " .. pct(const.Spells.Haste, power) .. "% for 6 hours."
	end
	potionText[229]=function(power)
		return "Increases your Melee Damage by " .. pct(const.Spells.Heroism, power) .. "% for 6 hours."
	end
	potionText[230]=function(power)
		return "Increases your Attack, and your Accuracy by " .. statPct(power) .. "%, for 6 hours."
	end
	potionText[231]=function(power)
		return "Reduces magic damage taken by " .. pct(const.Spells.Shield, power) .. "% and grants Preservation for 6 hours.\nRequire 20 power to work.\n"
	end
	potionText[234]="Increases your Armor Class for 6 hours."
	potionText[245]=function(power)
		return "Grants Haste (+" .. pct(const.Spells.Haste, power) .. "% Attack Speed), Heroism (+"
			.. pct(const.Spells.Heroism, power) .. "% Melee Damage) and Bless (+" .. statPct(power)
			.. "% Accuracy) for 6 hours."
	end
	potionText[249]=function(power)
		return "Increases your Fire, Air, Water and Earth Resistance, and those stats by " .. statPct(power) .. "%, for 6 hours."
	end
	potionText[250]=function(power)
		return "Increases your Mind and Body Resistance, and those stats by " .. statPct(power) .. "%, for 6 hours."
	end
	potionText[251]=function(power)
		return "Grants Shield (-" .. pct(const.Spells.Shield, power)
			.. "% magic damage taken), Stone Skin and Preservation for 6 hours."
	end
	potionText[257]=function(power)
		return "Increases all seven of your Statistics by " .. statPctLight(power)
			.. "% for 6 hours."
	end
	potionText[TRANSCENDENCE_POTION]=function(power)
		local step=math.floor((power or 0)/BLACK_POTION_POWER_PER_STEP)
		if step<1 then
			return "Permanently grants Skill Points. Requires "
				.. BLACK_POTION_POWER_PER_STEP .. " power per step to work."
		end
		return "Permanently grants " .. GetTranscendenceSkillPoints(step)
			.. " Skill Points (step " .. step .. ").\nOnly the difference over the "
			.. "best one already drunk is granted."
	end
	potionText[263]=function(power)
		local bf=buffPower[85]
		local m=POTION_BUFF_MASTERY
		local lvl=GetPotionBuffLevel(power)
		local value=(bf.Base[m]+lvl/FLAT_BUFF_LEVEL_DIVISOR)
			*(1+bf.Scaling[m]/100*GetPotionBuffSkill(power, 85)
				/DAY_OF_PROTECTION_SKILL_PENALTY)
		return "Increases every one of your Resistances by " .. round(value) .. " for 6 hours."
	end
end

potionRecipeText={
	--orange
	[225]="Recipes:\nAdd Red: Haste\nAdd Blue: Protection\nAdd Yellow: Stone Skin\nAdd Purple: Magic Protection\nAdd Green: Stone to Flesh",
	--purple
	[226]="Recipes:\nAdd Red: Heroism\nAdd Blue: Meditation\nAdd Yellow: Water Breathing\nAdd Orange: Magic Protection\nAdd Green: Enchant Item",
	--green
	[227]="Recipes:\nAdd Red: Bless\nAdd Blue: Regeneration\nAdd Yellow: Harden Item\nAdd Orange: Stone to Flesh\nAdd Purple: Enchant Item",
	--7-8-9
	[228]="Recipes:\nAdd Orange: Champion's Potion\nAdd Purple: Power Boost\nAdd Green: Divine Cure",
	[229]="Recipes:\nAdd Orange: Champion's Potion\nAdd Purple: Power Boost\nAdd Green: Divine Cure",
	[230]="Recipes:\nAdd Orange: Champion's Potion\nAdd Purple: Power Boost\nAdd Green: Divine Cure",
	--10-11-12
	[231]="Recipes:\nAdd Orange: Lesser Element\nAdd Purple: Wisdom Boost\nAdd Green: Divine Magic",
	[232]="Recipes:\nAdd Orange: Lesser Element\nAdd Purple: Wisdom Boost\nAdd Green: Divine Magic",
	[233]="Recipes:\nAdd Orange: Lesser Element\nAdd Purple: Wisdom Boost\nAdd Green: Divine Magic",
	--13-14-15
	[234]="Recipes:\nAdd Orange: Swiftness\nAdd Purple: Resilience Boost\nAdd Green: Divine Restoration",
	[235]="Recipes:\nAdd Orange: Swiftness\nAdd Purple: Resilience Boost\nAdd Green: Divine Restoration",
	[236]="Recipes:\nAdd Orange: Swiftness\nAdd Purple: Resilience Boost\nAdd Green: Divine Restoration",
	--16-17-18
	[237]="Recipes:\nAdd Orange: Self Resistance\nAdd Purple: Elemental Resistance\nAdd Green: Paladin's Potion",
	[238]="Recipes:\nAdd Orange: Self Resistance\nAdd Purple: Elemental Resistance\nAdd Green: Paladin's Potion",
	[239]="Recipes:\nAdd Orange: Self Resistance\nAdd Purple: Elemental Resistance\nAdd Green: Paladin's Potion",
	--19-20-21
	[240]="Recipes:\nAdd Red: Pure Power\nAdd Blue: Pure Wisdom\nAdd Yellow: Pure Resilience",
	[241]="Recipes:\nAdd Red: Pure Power\nAdd Blue: Pure Wisdom\nAdd Yellow: Pure Resilience",
	[242]="Recipes:\nAdd Red: Pure Power\nAdd Blue: Pure Wisdom\nAdd Yellow: Pure Resilience",
	--22-23-24
	[243]="Recipes:\nAdd Red: Divine Blessing\nAdd Blue: Darkness\nAdd Yellow: Greater Element",
	[244]="Recipes:\nAdd Red: Divine Blessing\nAdd Blue: Darkness\nAdd Yellow: Greater Element",
	[245]="Recipes:\nAdd Red: Divine Blessing\nAdd Blue: Darkness\nAdd Yellow: Greater Element",
	--25-26-27
	[246]="Recipes:\nAdd Red: Twilight\nAdd Blue: Dawn\nAdd Yellow: Trascendance",
	[247]="Recipes:\nAdd Red: Twilight\nAdd Blue: Dawn\nAdd Yellow: Trascendance",
	[248]="Recipes:\nAdd Red: Twilight\nAdd Blue: Dawn\nAdd Yellow: Trascendance",
	--28-29-30
	[249]="Recipes:\nAdd Red: Pure Elemental Resistance\nAdd Blue: Divine Resistance\nAdd Yellow: Pure Self Resistance",
	[250]="Recipes:\nAdd Red: Pure Elemental Resistance\nAdd Blue: Divine Resistance\nAdd Yellow: Pure Self Resistance",
	[251]="Recipes:\nAdd Red: Pure Elemental Resistance\nAdd Blue: Divine Resistance\nAdd Yellow: Pure Self Resistance",
}


--rework to reagents
reagentList={
	--mm8
	[200] = 1, [201] = 5, [202] = 10, [203] = 20, [204] = 30, --red
	[205] = 1, [206] = 5, [207] = 10, [208] = 20, [209] = 30, --blue
	[210] = 1, [211] = 5, [212] = 10, [213] = 20, [214] = 30, --yellow
	[215] = 1, [216] = 5, [217] = 10, [218] = 20, [219] = 45, --gray
	--mm7
	[1002] = 1, [1003] = 5, [1004] = 10, [1005] = 20, [1006] = 30, --red
	[1007] = 1, [1008] = 5, [1009] = 10, [1010] = 20, [1011] = 30, --blue
	[1012] = 1, [1013] = 5, [1014] = 10, [1015] = 20, [1016] = 30, --yellow
	[1017] = 1, [1018] = 5, [1019] = 10, [1020] = 20, [1021] = 45, --gray
	--mm6
	[1762] = 1, [1763] = 1, [1764] = 1,
}
function mawTick_ReagentPower()
	alcBonus=alcBonus or {}
	if Game.CurrentPlayer<0 or Game.CurrentPlayer>Party.High then 
		return
	end
	alcBonus[Party[Game.CurrentPlayer]:GetIndex()]=0
	if lastModifiedReagent and lastModifiedReagent~=0 then
		Game.ItemsTxt[lastModifiedReagent].Mod1DiceCount=reagentList[lastModifiedReagent]
	end
	if reagentList[Mouse.Item.Number] then
		local it=Game.ItemsTxt[Mouse.Item.Number]
		if Mouse.Item.Bonus>0 then
			it.Mod1DiceCount=math.floor(reagentList[Mouse.Item.Number]*((Mouse.Item.Bonus*0.25)/20+1)+Mouse.Item.Bonus*0.75)
		end
		local alc=Party[Game.CurrentPlayer]:GetSkill(const.Skills.Alchemy)
		s,m=SplitSkill(alc)
		local bonus=0
		if m==3 then
			bonus=s*0.5
		elseif m>=4 then
			bonus=s
		end
		if it.Mod1DiceCount+bonus>REAGENT_POWER_CAP then
			local id=Party[Game.CurrentPlayer]:GetIndex()
			local over=(it.Mod1DiceCount+bonus-REAGENT_POWER_CAP)/2
			alcBonus[id]=math.min(math.floor(over), 900)
			it.Mod1DiceCount=REAGENT_POWER_CAP
		else
			it.Mod1DiceCount=it.Mod1DiceCount+bonus
		end
		lastModifiedReagent=Mouse.Item.Number
	end
end
function events.GameInitialized2()
	skillCapExtra[const.Skills.Alchemy]=function(playerIndex)
		return alcBonus and alcBonus[playerIndex] or 0
	end
end

--add scaling effect on reagents
function events.ItemGenerated(t)
	if Map.MapStatsIndex==0 then return end
	if t.Strength==7 then 
		return
	end
	if reagentList[t.Item.Number] then
		t.Handled=true
		--ADD MAX CHARGES BASED ON PARTY LEVEL
		t.Item.Bonus=math.min(math.floor(getPartyLevel()/5),255)
	end
end


function events.MonsterKilled(mon)
	if mon.Ally == 9999 then -- no drop from reanimated monsters
		return
	end
	local dropPossible=false
	local chance=0
	local s=0
	local m=0
	for i=0,Party.High do
		s1,m1 = SplitSkill(Party[i]:GetSkill(const.Skills.Alchemy))
		s=math.max(s1,s)
		if m1>=3 then
			dropPossible=true
			m=math.max(m,m1)
			chance=math.max(chance,(m1-2)/100)
		end
	end
	if dropPossible and math.random()<chance then
		--determine level
		local lvl=basetable[mon.Id].Level
		local tier=round(math.min(math.max((lvl/20)*(math.random()/2+1.75),1),5))
		local roll=math.random(1,#reagentDropTable[tier])
		local reagent=reagentDropTable[tier][roll]	
		local obj = SummonItem(reagent, mon.X, mon.Y, mon.Z + 100, 100)
		local alchemyPower=0
		local power=s*m/2
		if power>alchemyPower then
			alchemyPower=power
		end
		if obj then
			obj.Item.Bonus=round(getPartyLevel()/REAGENT_LEVEL_DIVISOR)
			if obj.Item.Bonus+alchemyPower>200 then
				obj.Item.Number=math.random(221,224)
				obj.Item.Bonus=round(obj.Item.Bonus+alchemyPower)
			end
		end
	end
	if dropPossible and m>=4 then
		local chance=0.002
		if chance>math.random() then
			local obj = SummonItem(1069, mon.X, mon.Y, mon.Z + 100, 100)
			obj.Item.BonusStrength=math.min(s+10, 100)
		end
	end
end

reagentDropTable={}
reagentDropTable[1]={200,205,210,215,1002,1007,1012,1017}
reagentDropTable[2]={201,206,211,216,1003,1008,1013,1018}
reagentDropTable[3]={202,207,212,217,1004,1009,1014,1019}
reagentDropTable[4]={203,208,213,218,1005,1010,1015,1020}
reagentDropTable[5]={204,209,214,219,1006,1011,1016,1021}
function events.GameInitialized2()
	Skillz.setDesc(const.Skills.Alchemy,1,Skillz.getDesc(const.Skills.Alchemy,1) .. "\n\nMaster will grant 1% to drop random reagents from Monsters.\nAt GM this chance is doubled.")
	Game.SkillDesMaster[const.Skills.Alchemy]="Allows to make white potions. Power when mixing will be increased to 1.5 per skill point."
	Game.SkillDesGM[const.Skills.Alchemy]="Allows to make black potions. Power when mixing will be increased to 2 and increases potion duration by 6 Minutes per skill point. Allows the Endless potion to be dropped by monsters, which power is determined by Alchemy level."
end

GEM_ITEM_TIERS=20
GEM_TIERS=40
GEM_DROP_MAX_TIER=16
GEM_CYCLE_LEVEL=500

function GetGemTier(it)
	return it.Number-1040+(it.BonusStrength==GEM_ITEM_TIERS and GEM_ITEM_TIERS or 0)
end

function SetGemTier(it, tier)
	local cycle=math.floor((tier-1)/GEM_ITEM_TIERS)
	it.Number=1040+tier-cycle*GEM_ITEM_TIERS
	it.BonusStrength=cycle*GEM_ITEM_TIERS
end

function GemDropTier(level, tierAt)
	local cycle=level>=GEM_CYCLE_LEVEL and 1 or 0
	local tier=tierAt(level-cycle*GEM_CYCLE_LEVEL)
	return math.max(math.min(tier,GEM_DROP_MAX_TIER),1)+cycle*GEM_ITEM_TIERS
end

function GetGemCap(tier, equipStat, skill)
	local cap=round(tier/GEM_TIERS*GetPrimordialMaxEnchantStrength())
	if skill then
		cap=MawCore.Formulas.skillEnchantPower(cap)
	end
	return math.ceil(cap*(slotMult[equipStat] or 1))
end

GEM_STEP=3
GEM_STEP_SKILL=1

local function upgradeGem(it, tier)
	local enchanted=false
	--2nd enchant value
	local bonus2,bonus2Strength=GetEnc2(it)
	local equipStat=GetItemEquipStat(it)
	local skill=it.Bonus>=17
	local maxValue1=GetGemCap(tier, equipStat, skill)
	local skill2=bonus2>=17
	local maxValue2=GetGemCap(tier, equipStat, skill2)
	local upgradeAmount1=skill and GEM_STEP_SKILL or GEM_STEP
	local upgradeAmount2=skill2 and GEM_STEP_SKILL or GEM_STEP
	--pick the lowest one
	local bonus1percent=it.BonusStrength/maxValue1
	local bonus2percent=bonus2Strength/maxValue2
	if it.Bonus==0 then
		bonus1percent=math.huge
	end
	if not HasEnc2(it) then
		bonus2percent=math.huge
	end
	if it.Bonus==0 and not HasEnc2(it) then
		return "no enchants"
	end
	--apply enchant
	if bonus1percent<=bonus2percent and it.BonusStrength<maxValue1 then
		enchanted=true
		it.BonusStrength=math.min(it.BonusStrength+upgradeAmount1,maxValue1)
	elseif bonus2percent<=bonus1percent and bonus2Strength<maxValue2 and bonus2Strength<ENC2_MAX_STRENGTH then
		enchanted=true
		SetEnc2(it,bonus2,math.min(bonus2Strength+upgradeAmount2,maxValue2,ENC2_MAX_STRENGTH))
	end
	return enchanted
end

for i=1,20 do
	evt.PotionEffects[70+i] = function(IsDrunk, t, Power)
		if IsBaseItemId(t.Number) then
			if craftWaitTime>0 or IsCelestialItem(t) then return end
			local levelRequired=GetLevelRquirement(t)
			--check if equippable
			local plLvl=Party[Game.CurrentPlayer].LevelBase
			if plLvl<levelRequired then
				Game.ShowStatusText("Your level is too low (Level " .. levelRequired .. " required)")
				return
			end
			local tier=GetGemTier(Mouse.Item)
			local enchanted=upgradeGem(t, tier)
			if enchanted=="no enchants" then
				Game.ShowStatusText("No enchants")
				return
			end
			if enchanted then
				Mouse.Item.Number=0
				ShowCraftedItemEffect(t)
			else
				Game.ShowStatusText("Gem power is not enough")
			end
		end
	end
end

function events.GameInitialized2()
	craftWaitTime=craftWaitTime or 0
end
function mawTick_CraftCooldown()
	if craftingItemUsed then
		craftWaitTime=60
		craftingItemUsed=false
	end
	if craftWaitTime>0 then
		craftWaitTime=craftWaitTime-1
	end
end

evt.PotionEffects[91] = function(IsDrunk, t, Power)
	if IsBaseItemId(t.Number) then
		if t.Bonus2~=0 then 
			return
		end
		t.Bonus2=CraftSpecialEnchant(t) or t.Bonus2
		Mouse.Item.Number=0
		ShowCraftedItemEffect(t)
	end
end

evt.PotionEffects[92] = function(IsDrunk, t, Power)
	if IsBaseItemId(t.Number) then
		if t.Bonus>0 and t.BonusStrength>0 and not HasEnc2(t) then
			local stat=CraftBaseEnchantType(t, t.Bonus)
			SetEnc2(t,stat,CraftBaseEnchantStrength(t, stat))
			Mouse.Item.Number=0
			ShowCraftedItemEffect(t)
		end
	end
end

evt.PotionEffects[93] = function(IsDrunk, t, Power)
	if not (IsBaseItemId(t.Number) or IsArtifactId(t.Number)) then return end
	local step=GetCubeQualityStep(t)
	if step<=0 then
		Game.ShowStatusText("Only weapons and armor can be refined")
		return
	end
	local levelRequired=GetLevelRquirement(t)
	local plLvl=Party[Game.CurrentPlayer].LevelBase
	if plLvl<levelRequired then
		Game.ShowStatusText("Your level is too low (Level " .. levelRequired .. " required)")
		return
	end
	local quality=GetItemQuality(t)
	if quality>=CUBE_QUALITY_MAX then
		Game.ShowStatusText("Item quality reached its limit")
		return
	end
	SetItemQuality(t, quality+step)
	Mouse.Item.Number=0
	ShowCraftedItemEffect(t)
end

evt.PotionEffects[94] = function(IsDrunk, t, Power)
	if IsBaseItemId(t.Number) or IsArtifactId(t.Number) then
		Mouse.Item.Number=t.Number
		Mouse.Item.Bonus=t.Bonus
		Mouse.Item.BonusStrength=t.BonusStrength
		Mouse.Item.Charges=t.Charges
		Mouse.Item.Bonus2=t.Bonus2
		Mouse.Item.MaxCharges=t.MaxCharges
		Mouse.Item.BonusExpireTime=t.BonusExpireTime
		
		ShowCraftedItemEffect(t)
	end
end

evt.PotionEffects[95] = function(IsDrunk, t, Power)
	if IsBaseItemId(t.Number) then
		local modified=false
		if Game.ItemsTxt[t.Number].NotIdentifiedName==Game.ItemsTxt[t.Number+1].NotIdentifiedName then
			t.Number=t.Number+1
			Mouse.Item.Number=0
			modified=true
		else
			if GetItemEquipStat(t)<=2 then --weapons
				local itemType=GetItemSkill(t)
				local itemSlot=GetItemEquipStat(t)
				local basePower=(t:T().Mod1DiceCount*t:T().Mod1DiceSides+1)/2+t:T().Mod2
				local upgradeItemId=false
				local upgradePower=math.huge
				for i=1, Game.ItemsTxt.High do
					if IsBaseItemId(i) then
						local it=Game.ItemsTxt[i]
						local power=(it.Mod1DiceCount*it.Mod1DiceSides+1)/2+it.Mod2
						if itemType==GetItemSkill(i) and itemSlot==it.EquipStat and power>basePower and power<upgradePower then
							upgradeItemId=i
							upgradePower=power
						end
					end
				end
				if upgradeItemId then
					t.Number=upgradeItemId
					modified=true
					Mouse.Item.Number=0
				end
			else --armors
				local itemType=t:T().Skill
				local itemSlot=GetItemEquipStat(t)
				local basePower=t:T().Mod1DiceCount+t:T().Mod2
				local upgradeItemId=false
				local upgradePower=math.huge
				for i=1, Game.ItemsTxt.High do
					if IsBaseItemId(i) then
						local it=Game.ItemsTxt[i]
						local power=it.Mod1DiceCount+it.Mod2
						if itemType==it.Skill and itemSlot==it.EquipStat and power>basePower and power<upgradePower then
							upgradeItemId=i
							upgradePower=power
						end
					end
				end
				if upgradeItemId then
					t.Number=upgradeItemId
					modified=true
					Mouse.Item.Number=0
				end
			end
		end
		if not modified then return end
		ShowCraftedItemEffect(t)
		Game:ExitHouseScreen()
	end
end

evt.PotionEffects[96] = function(IsDrunk, t, Power)
	if IsBaseItemId(t.Number) then
		if t.Bonus==0 and not HasEnc2(t) and t.Bonus2==0 then
			return
		end
		local done=false
		while not done do
			local roll=math.random(1,3)
			if roll==1 and t.Bonus~=0 then
				t.Bonus=0
				t.BonusStrength=0
				if HasEnc2(t) then
					t.Bonus,t.BonusStrength=GetEnc2(t)
					t.Charges=0
				end
				done=true
			elseif roll==2 and HasEnc2(t) then
				t.Charges=0
				done=true
			elseif roll==3 and t.Bonus2~=0 then
				t.Bonus2=0
				done=true
			end
		end
		Mouse.Item.Number=0
		ShowCraftedItemEffect(t)
	end
end

evt.PotionEffects[97] = function(IsDrunk, t, Power)
	if IsBaseItemId(t.Number) then
		if craftWaitTime>0 then return end
		craftingItemUsed=true
		--the potion carries an extracted affix in its own BonusStrength
		local stored=Mouse.Item.BonusStrength
		if stored==0 and HasLegendaryAffix(t) then
			Mouse.Item.BonusStrength=GetLegendaryAffix(t)
			SetLegendaryAffix(t,0)
		elseif stored>LEGENDARY_AFFIX_BASE and stored<1000 then
			--imprint; the item's own celestial status is kept
			SetLegendaryAffix(t,stored)
			Mouse.Item.Number=0
		else
			return
		end
		ShowCraftedItemEffect(t)
	end
end

evt.PotionEffects[98] = function(IsDrunk, t, Power)
	if IsBaseItemId(t.Number) then
		if craftWaitTime>0 then return end
		craftingItemUsed=true
		--the potion carries the celestial status in its own BonusStrength
		if Mouse.Item.BonusStrength==1 and SetCelestialItem(t,true) then
			Mouse.Item.Number=0
		elseif Mouse.Item.BonusStrength==0 and SetCelestialItem(t,false) then
			Mouse.Item.BonusStrength=1
		else
			Game.ShowStatusText("Invalid Item")
			return
		end
		ShowCraftedItemEffect(t)
	end
end

--manually use crafting items on maps
local overworldMaps={1,2,3,4,5,6,7,8,9,11,12,13,14,62,63,64,65,66,67,68,69,70,71,72,73,74,137,138,139,140,141,142,143,144,145,146,147,148,149,150,151}

local chargePotions={231, 232, 233, 237, 245, 251, 257, 263}
CRAFTING_CUBE_POWER=4
CRAFTING_CUBE_POWER_WEAPON_ARMOR=2
local MAP_REROLL_SHIFT=16
local MAP_REROLL_MASK=0xFF

function GetCraftingCubeCap(level)
	return math.min(math.floor(math.max(level,0)/MawCore.ItemLevel.PerPower), GetPrimordialCharges(math.huge))
end

local function craftingCubeOnItem(it)
	if not IsBaseItemId(it.Number) or IsCelestialItem(it) then return end
	local id=Game.CurrentPlayer
	if id<0 then return end
	local maxChargesCap=GetCraftingCubeCap(Party[id].LevelBase)
	if it.MaxCharges>=maxChargesCap then
		Game.ShowStatusText("Item power reached the limit for your level (" .. maxChargesCap .. ")")
		return
	end
	local increase=CRAFTING_CUBE_POWER
	if it:T().EquipStat<=3 then
		increase=CRAFTING_CUBE_POWER_WEAPON_ARMOR
	end
	it.MaxCharges=math.min(it.MaxCharges+increase,GetCraftingCubeCap(math.huge))
	Mouse.Item.Number=0
	ShowCraftedItemEffect(it)
end

function UseItem(it, usedIt)
	if it.Number==290 then
		local id=usedIt.Number
		local craftUsed=false
		if id==1061 then
			if it.Bonus>0 and it.Bonus<4 then
				it.Bonus=it.Bonus+1
				craftUsed=true
			end
		elseif id==1062 then
			if it.Bonus>0 and it.Bonus<4 then
				it.Bonus=it.Bonus+1
				craftUsed=true
			end
		elseif id==1065 then
			if it.MaxCharges<255 then
				it.MaxCharges=math.min(it.MaxCharges+5,255)
				craftUsed=true
			end
		elseif id==1070 then
			local outside=table.find(overworldMaps,it.BonusStrength)~=nil
			local rerolls=bit.band(bit.rshift(it.Condition, MAP_REROLL_SHIFT), MAP_REROLL_MASK)
			math.randomseed(it.BonusStrength+it.Bonus2*1000+it.Charges+1000000+rerolls*100000)
			local possibleMaps={}
			for _, mapId in ipairs(getDimensionMapPool()) do
				if mapId~=it.BonusStrength and (table.find(overworldMaps,mapId)~=nil)==outside then
					table.insert(possibleMaps, mapId)
				end
			end
			if #possibleMaps>0 then
				it.BonusStrength=possibleMaps[math.random(1,#possibleMaps)]
				it.Condition=bit.bor(bit.band(it.Condition, bit.bnot(bit.lshift(MAP_REROLL_MASK, MAP_REROLL_SHIFT))),
					bit.lshift(math.min(rerolls+1, MAP_REROLL_MASK), MAP_REROLL_SHIFT))
				craftUsed=true
			else
				Game.ShowStatusText("No other completed dungeon to move this map to")
			end
			math.randomseed(os.time())
		end
		if craftUsed then
			Mouse.Item.Number=0
			ShowCraftedItemEffect(it)
		end
	end

	if usedIt.Number==1070 then
		craftingCubeOnItem(it)
	end

	if usedIt.Number==1069 and table.find(chargePotions, it.Number) then
		local baseCharges=it.Charges==0 and 6 or it.Charges
		it.Charges=baseCharges+usedIt.BonusStrength
		Mouse.Item.Number=0
		evt.PlaySound(12070)
	end
end

craftDropChances={
		["gems"]=0.006,
		[1061]=0.0002,
		[1062]=0.0002,
		[1063]=0.001,
		[1064]=0.00001,
		[1065]=0.00025,
		[1066]=0.0003,
		[1067]=0.00006,
		[1068]=0.0000025,
		[1070]=0.001,
	}
	
-- Function to generate normally distributed random numbers
function normal_random(mean, stddev)
    local u1 = math.random()
    local u2 = math.random()
    
    -- Avoid taking log of zero
    if u1 == 0 then u1 = 1e-10 end

    local z0 = math.sqrt(-2 * math.log(u1)) * math.cos(2 * math.pi * u2)
    return z0 * stddev + mean
end

local noCorpseMonsters={82,83,84,97,98,99,241,242,243,523,524,525,529,530,531,532,533,534,622,623,624,625,626,627}
local waterMonsters={244,245,246,532,533,534,625,626,627}
skilledBossDrop=656
skilledBossDropMark=0x1000000
function events.MonsterKilled(mon)
	if mon.Ally == 9999 or mon.NameId>300 then -- no drop from reanimated monsters
		return
	end
	if vars.madnessMode then
		if mapvars.mawBounty or Map.Name=="zarena.blv" or Map.Name=="d42.blv" or Map.Name=="7d05.blv" then
			return
		end
	end
	if getBossSkill(mon)=="Skilled" then
		for i=1,4 do
			local obj=SummonItem(skilledBossDrop, mon.X, mon.Y, mon.Z + 100, 100)
			if obj then
				obj.Item.Condition=bit.bor(obj.Item.Condition, skilledBossDropMark)
			end
		end
	end

	-- Apply seeding for deterministic drops (use same system as loot drops)
	if vars.insanityMode then
		-- Use the same deterministic monster-type seeding as loot drops
		-- This ensures crafting drops use the same seed sequence as regular loot
		local seed = getMonsterSeed(mon.Id)
		Game.RandSeed = seed
		math.randomseed(seed)
	else
		-- Use old position-based seeding for other modes
		local monsterIndex = mon:GetIndex()
		if mapvars.MonsterSeed and mapvars.MonsterSeed[monsterIndex] then
			Game.RandSeed = mapvars.MonsterSeed[monsterIndex]
			math.randomseed(mapvars.MonsterSeed[monsterIndex])
			RunNextTick(function()
				mapvars.MonsterSeed[monsterIndex] = Game.RandSeed
			end)
		end
	end
	if getMapAffixPower(9) and math.random()<getMapAffixPower(9)/100 then
		pseudoSpawnpoint{monster = mon.Id,  x = mon.X, y = mon.Y, z = mon.Z, count = 1, powerChances = {55, 30, 15}, radius = 128, group = 2,transform = function(mon) mon.Hostile = true mon.ShowAsHostile = true mon.Velocity=350 end}
	end
	
	--level bonus
	local lvl=getMonsterLevel(mon)
	
	bonusRoll=(lvl/10)^0.5
	local extraRoll=1
	if mon.NameId>=220 and mon.NameId <300 then
		extraRoll=extraRoll*10
	end
	local skill = string.match(Game.PlaceMonTxt[mon.NameId], "([^%s]+)")
	if skill=="Broodling" then
		local tier=(mon.Id-1)%3+1
		extraRoll=extraRoll/(5-tier)
	end
	if Multiplayer and Multiplayer.in_game then
		bonusRoll=bonusRoll/PlayersInGame()
	end
	
	if mapvars.mapAffixes then
		local nAff=0
		for i=1,4 do
			if mapvars.mapAffixes[i]>0 then
				nAff=nAff+1
			end
		end
		extraRoll=extraRoll*(1+(mapvars.mapAffixes.Power*nAff+nAff*20)/800*1.5)
	end
	--pick base craft material
	local baseCraftDrop=false
	local gemTier
	local ascendedGem=false
	local gemChance=craftDropChances.gems
	local insanityMult=1
	if vars.insanityMode then
		insanityMult=1.5
	end
	--no corpse monster Buff
	if table.find(noCorpseMonsters,mon.Id) then
		extraRoll=extraRoll*3
	end
	if vars.AusterityMode then
		bonusRoll=0
	end
	bonusRoll=bonusRoll*extraRoll
	if math.random()<craftDropChances.gems*bonusRoll*insanityMult then
		baseCraftDrop=true
		gemTier=GemDropTier(lvl, function(l)
			return math.floor(normal_random(math.max(l^0.6/4+1,l/40), 2))
		end)
	end	
	if baseCraftDrop then
		if table.find(waterMonsters, mon.Id) then
			evt.Add("Items", 1041)
			SetGemTier(Mouse.Item, gemTier)
		else
			obj = SummonItem(1041, mon.X, mon.Y, mon.Z + 100, 100)
			if obj then
				SetGemTier(obj.Item, gemTier)
			end
		end
	end
	--pick special drop with pity protection
	for i=1061,1070 do
		if craftDropChances[i] then
			-- Advance seed for each crafting item to get different rolls
			local currentSeed = Game.RandSeed
			local newSeed = (currentSeed * 1664525 + 1013904223) % 4294967296
			Game.RandSeed = newSeed
			math.randomseed(newSeed)

			-- Initialize pity counter for this crafting material
			vars.craftPityCounters = vars.craftPityCounters or {}
			vars.craftPityCounters[i] = vars.craftPityCounters[i] or 0

			-- Apply pity protection using new pity system
			local pityAdjustedChance = pity_chance(craftDropChances[i], vars.craftPityCounters[i])
			local pityAdjustedChance = pityAdjustedChance * bonusRoll
			if math.random() < pityAdjustedChance then
				-- Reset pity counter on successful drop
				vars.craftPityCounters[i] = 0

				if table.find(waterMonsters, mon.Id) then
					evt.Add("Items", i)
				else
					obj = SummonItem(i, mon.X, mon.Y, mon.Z + 100, 100)
				end
			else
				-- Increment pity counter on failed drop
				vars.craftPityCounters[i] = vars.craftPityCounters[i] + round(bonusRoll)
			end
		end
	end
	
end

local names={"vCraft1",
"vCraft2",
"vCraft3",
"vCraft4",
"vCraft5",
"vCraft6",
"vCraft7",
"vCraft8",
"vCraft9",
"vCraft10",
"vCraft1Asc",
"vCraft2Asc",
"vCraft3Asc",
"vCraft4Asc",
"vCraft5Asc",
"vCraft6Asc",
"vCraft7Asc",
"vCraft8Asc",
"vCraft9Asc",
"vCraft10Asc",
"vEye1",
"vHour1",
"vCraft11",
"vMirror",
"vCraft12",
"vCraft13",
"vEternal2",
"vEternal1"}
local descNames={
    "Lunar Shard",
    "Fire Topaz",
    "Amethyst Chunk",
    "Amber Droplet",
    "Royal Amethyst",
    "Gemcutter's Ruby",
    "Solarstone",
    "Erudite Crystal",
    "Erathian Sapphire",
    "Queen's Diamond",
    "Ascended Lunar Shard",
    "Ascended Fire Topaz",
    "Ascended Amethyst Chunk",
    "Ascended Amber Droplet",
    "Ascended Royal Amethyst",
    "Ascended Gemcutter's Ruby",
    "Ascended Solarstone",
    "Ascended Erudite Crystal",
    "Ascended Erathian Sapphire",
    "Ascended Queen's Diamond",
    "Eye of Void",
    "Creator's Hourglass",
    "Pandora's Cube",
    "Archibald's Mirror",
    "Emerald of Power",
    "Pearl of Memory",
    "Orb of Creation",
    "Celestial Orb",
}
function events.GameInitialized2()
	--special crafting items
	local txt=Game.ItemsTxt
	txt[1061].Notes="This Eye allows to add a Special enchant to any equipment that has already 2 base enchants\n(right-click on an item with a base enchant to use)"
	txt[1062].Notes="This Hourglass allows to add a second base enchant to any equipment that has 1 base and a special enchant\n(right-click on an item with a base enchant to use)"
	txt[1063].Notes="Pandora's Cube refines the base damage of a weapon or the base armor of a piece of armor, up to " .. CUBE_QUALITY_MAX .. "% above what the item is worth. On artifacts it also raises their stat and resistance bonuses by the same percentage.\nThe better the item, the less one Cube adds to it: " .. cubeQualityStep[const.Rarity.Common] .. "% on plain and enchanted items, " .. cubeQualityStep[const.Rarity.Rare] .. "% on rare, " .. cubeQualityStep[const.Rarity.Epic] .. "% on epic, " .. cubeQualityStep[const.Rarity.Ancient] .. "% on ancient, " .. cubeQualityStep[const.Rarity.Primordial] .. "% on primordial and legendary, " .. CUBE_QUALITY_STEP_ARTIFACT .. "% on artifacts, " .. cubeQualityStep[const.Rarity.Celestial] .. "% on celestial.\n(right-click on a weapon or armor to use)"
	txt[1066].Notes="The Pearl of Memory is a mystical item valued for its power to erase one random enchant from any enchanted item."
	txt[1067].Notes="Oracle's Orb is a mysterious and powerful artifact, a large, purple orb with a haunting face suspended within its core. This enigmatic relic is known for storing legendary abilities upon items it enchants.\n\n Adds the following legendary power to an item:"
	for i=1, #names do
		txt[i+1040].Picture=names[i]
		txt[i+1040].Name=descNames[i]
	end
	for i=1041, 1068 do
		Game.ItemsTxt[i].NotIdentifiedName="Crafting Item"
	end
	for i=1,10 do
		Game.ItemsTxt[1040+i].SpriteIndex=141+i
		Game.ItemsTxt[1050+i].SpriteIndex=141+i
	end
	Game.ItemsTxt[1068].SpriteIndex=411
	
	--potion
	Game.ItemsTxt[1069].Name="Endless Potion"
	Game.ItemsTxt[1069].NotIdentifiedName="Potion Bottle"
	Game.ItemsTxt[1069].Notes="This items allows to increase the number of charges of Protection, Meditation, Regeneration, Magic Protection, Champion's, Paladin's, Divine Blessing and Divine Resistance potions."
	Game.ItemsTxt[1069].Picture="item280"
	Game.ItemsTxt[1069].Skill=40
	Game.ItemsTxt[1069].SpriteIndex=130

	--crafting cube
	local cube=txt[1070]
	cube.Name="Crafting Cube"
	cube.NotIdentifiedName="Crafting Item"
	cube.Picture=txt[2076].Picture
	cube.SpriteIndex=txt[1063].SpriteIndex
	txt[1063].SpriteIndex=txt[2076].SpriteIndex
	cube.EquipStat=txt[1063].EquipStat
	cube.Skill=txt[1063].Skill
	cube.Mod1DiceCount=txt[1063].Mod1DiceCount
	cube.Mod1DiceSides=txt[1063].Mod1DiceSides
	cube.Mod2=txt[1063].Mod2
	cube.Material=txt[1063].Material
	cube.Value=15000
	cube.Notes="The Crafting Cube raises the Item Bonus Power of any equipment by " .. CRAFTING_CUBE_POWER .. " (" .. CRAFTING_CUBE_POWER_WEAPON_ARMOR .. " on weapons and body armor), up to 1 Bonus Power every " .. MawCore.ItemLevel.PerPower .. " levels of the character using it, max " .. GetPrimordialCharges(math.huge) .. " (the most a Primordial item can drop with). Each point of Bonus Power is worth " .. MawCore.ItemLevel.PerPower .. " item levels.\nUsed on a Dimension Map, it moves the map to another dungeon you have already completed, of the same kind (outdoor or indoor).\n(right-click on an item or a map to use)"
	itemSizeMap[1070]={itemSizeMap[2076][1], itemSizeMap[2076][2]}
end

--Tick handlers above run as MawCore scheduler tasks (ms; 0=frame, -1=poke only)
function events.GameInitialized2()
	local every=MawCore.Scheduler.every
	every("alchemy/reagent-power", -1, mawTick_ReagentPower)	--poked by stats/label-watch
	every("alchemy/craft-cooldown", 0, mawTick_CraftCooldown)
end
