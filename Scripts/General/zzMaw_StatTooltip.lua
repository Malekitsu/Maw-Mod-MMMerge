function events.BuildStatInformationBox(t)
	if t.Stat==0 then
		i=Game.CurrentPlayer
		might=Party[i]:GetMight()
		local bonus=round(GetMightDamageMultiplier(might, Party[i].LevelBase)*1000)/10
		t.Text=string.format("%s\n\nBonus Melee/Bow Damage: %s%s",Game.StatsDescriptions[0],bonus,"%")
	end
	if t.Stat==1 then
		i=Game.CurrentPlayer
		intellect=Party[i]:GetIntellect()
		_,critDmg=getCritInfo(Party[i],"spell")
		local baseText="Intellect represents a character's ability to reason and understand complex, abstract concepts.\nSpell Damage and Spell Critical Damage are based on Intellect."
		local bonus=round(getIntellectDamageMultiplier(intellect, Party[i].LevelBase)*1000)/10
		t.Text=string.format("%s\n\nBonus magic damage: %s%s\n\nCritical spell strike damage: %s%s",baseText,bonus,"%",critDmg*100-100,"%")
	end
	if t.Stat==2 then
		i=Game.CurrentPlayer
		personality=Party[i]:GetPersonality()
		_,critDmg=getCritInfo(Party[i],"spell")
		-- Calculate spell cost reduction percentage
		local level = Party[i].LevelBase
		local spellCostReduction = round((1-getPersonalityManaCostReduction(Party[i]))*1000)/10
		local healingBonus = round(personality/math.min(1000+level*3, 4000)*1000)/10
		local baseText="Personality represents both a character's strength of will and personal charm. Maximum spell points, Mana cost and Healing Power are based on Personality."
		t.Text=string.format("%s\n\nBonus healing: %s%s\n\nSpell cost reduction: %s%s\n\nIncrease the mana by 2 levels worth of mana per 5 personality",baseText,healingBonus,"%",spellCostReduction,"%")
	end
	if t.Stat==3 then
		i=Game.CurrentPlayer
		endurance=Party[i]:GetEndurance()
		HPScaling=Game.Classes.HPFactor[Party[i].Class]
		level=Party[i]:GetLevel()
		t.Text=string.format("%s\n\nHealth bonus from Endurance: %s%s\n\nFlat HP bonus from Endurance: %s",Game.StatsDescriptions[3],round(endurance/STAT_DAMAGE_DIVISOR*1000)/10,"%",Game.GetStatisticEffect(endurance)*HPScaling)
	end
	if t.Stat==4 then
		i=Game.CurrentPlayer
		accuracy=Party[i]:GetAccuracy()
		_,critDmg=getCritInfo(Party[i])
		t.Text=string.format("%s\n\nCritical melee and bow strike damage bonus: %s%s",Game.StatsDescriptions[4],critDmg*100-100,"%")
	end
	if t.Stat==5 then
		i=Game.CurrentPlayer
		speed=Party[i]:GetSpeed()
		dodging=0
		Skill, Mas = SplitSkill(Party[i]:GetSkill(const.Skills.Dodging))
		if Mas == 4 and Game.CharacterPortraits[Party[i].Face].Race~=const.Race.Dragon then
			dodging=Skill
			dodgeChance=1-1/(1+dodging/128)
			t.Text=string.format("%s\n\nDodge chance: %s%%",Game.StatsDescriptions[5],math.floor(dodgeChance*1000)/10)
		end
		--spell haste
		speed=Party[i]:GetSpeed()
		spellSpeedEffect=math.floor(speed/10)
		if HasSpellHasteEnchant(Party[i]) then
			spellSpeedEffect=spellSpeedEffect+20
		end
		--melee haste
		delay=math.max(Party[i]:GetAttackDelay())
		meleeHaste=bonusSpeed
		--bow haste
		delay=Party[i]:GetAttackDelay(true)
		bowHaste=bonusSpeed
		--Speed is what decides whether a swing lands (Formulas.chanceToBeHit),
		--so the block chance is reported here and not under Armor Class
		local refLvl=MawReferenceLevel()
		local blockChance=100-round(MawCore.Formulas.chanceToBeHit(speed, refLvl)*10000)/100
		t.Text=string.format("%s\n\nMelee Haste:   %s%%\nRanged Haste: %s%%\nSpell Haste:   %s%%\n\nChance to Dodge Physical Attacks vs level %s: %s%%",t.Text,meleeHaste,bowHaste,spellSpeedEffect,refLvl,blockChance)
	end
	if t.Stat==6 then
		local i=Game.CurrentPlayer
		local lvl=MawReferenceLevel()
		local critChance=round(getCritInfo(Party[i], "ranged",lvl)*10000)/100
		local daggerCritBonus=round(getCritInfo(Party[i],false,lvl)*10000)/100
		t.Text=string.format("%s\n\nCritical strike chance vs level %s: %s%%",Game.StatsDescriptions[6],lvl,critChance)
		daggerBonus=daggerCritBonus~=critChance
		if daggerBonus then
			t.Text=string.format("%s\n\nCritical strike chance vs level %s: %s%%(%s%% with dagger)",Game.StatsDescriptions[6],lvl,critChance, daggerCritBonus)
		end
	end
	if t.Stat==7 then
		local i=Game.CurrentPlayer
		local pl=Party[i]
		HPregenItem=HPregenItem
		local rawRegen=getBuffHealthRegen(pl)
		regen=math.round(rawRegen*10)/10
		local maxHP=GetMaxHP(pl)
		local regenPct=maxHP>0 and round(rawRegen/maxHP*1000)/10 or 0

		hpMap=hpStatsMap[i]

		t.Text=string.format("%s\n\nHP bonus from Endurance: %s\nHP bonus from Body building: %s\nHP bonus from items: %s\nBase HP: %s\n\n HP Regen per second: %s (%s)",t.Text,StrColor(0,255,0,hpMap.totalEnduranceBonus), StrColor(0,255,0,hpMap.totalBBBonus),StrColor(0,255,0,round(hpMap.totalhpFromItems)),StrColor(0,255,0,hpMap.totalBaseHP),StrColor(0,255,0,regen),StrColor(0,255,0,regenPct .. "%"))
	end
	if t.Stat==8 then
		local i=Game.CurrentPlayer
		local medRegen, fullSP = getMeditationRegen(i)
		medRegen = medRegen*10
		--meditation buff
		if vars.MAWSETTINGS.buffRework=="ON" and vars.mawbuff[56] then
			local s, m, level=getBuffSkill(56)
			local level=estimateSkill(level)
			medRegen = medRegen + round((fullSP^0.35*level^1.4*((buffPower[56].Base[m])/100) +10)*(1+buffPower[56].Scaling[m]/100*s))
		end
		
		local SPregenItem=0
		local bonusregen=0
		for it in Party[i]:EnumActiveItems() do
			if it.Bonus2 == 38 or it.Bonus2==47 or it.Bonus2==55 or it.Bonus2==66 then		
				--SPregenItem=SPregenItem+1
				--bonusregen=1
				--such enchants now increase meditation instead
			end
			if table.find(artifactSpRegen, it.Number) then
				SPregenItem=SPregenItem+1
				bonusregen=1
			end
		end
		regen=math.ceil(Party[i]:GetFullSP()*SPregenItem*0.01)+medRegen+bonusregen
		--regen is a float now that medRegen is not pre-rounded: one decimal
		local perSec=round(regen)/10
		t.Text=string.format("%s\n\nSpell point regen per second: %s",t.Text,StrColor(40,100,255,perSec))
	end
	
	if t.Stat==9 then
		i=Game.CurrentPlayer
		local lvl=MawReferenceLevel()
		local acReduction=round((100-calcMawDamage(Party[i],4,10000,false,lvl,true)/100)*100)/100
		--the block chance itself is reported under Speed, which is what buys it;
		--it is still needed here because the total combines the two
		blockChance= 100-round(MawCore.Formulas.chanceToBeHit(Party[i]:GetSpeed(), lvl)*10000)/100
		totRed= 100-round((100-blockChance)*(100-acReduction))/100
		t.Text=string.format("%s\n\nPhysical damage reduction vs level %s: %s%s",t.Text,lvl,StrColor(255,255,100,acReduction),StrColor(255,255,100,"%") .. "\n\nTotal average damage reduction: " .. StrColor(255,255,100,totRed) .. "%")
	end
	
	if t.Stat==5234672 then
		i=Game.CurrentPlayer
		local pl=Party[i]
		--get spell and its damage
		DPS1, DPS2, DPS3, vitality=calcPowerVitality(pl)
		local txt=string.format("Melee Power: %s\nRanged Power: %s\nSpell Power: %s",StrColor(255,0,0,DPS1),StrColor(200,200,0,DPS2),StrColor(50,50,220,DPS3))

		t.Text=string.format("%s\n%s",t.Text,txt) .. leechAllText(pl)

	end
	
	if t.Stat==11 then
		local i=Game.CurrentPlayer
		local pl=Party[i]
		local id=pl:GetIndex()
		--check and add equipped legendaries
		local legTxt="Currently Active Legendary effects:"
		for i=1,LEGENDARY_AFFIX_COUNT do
			local legId=i+LEGENDARY_AFFIX_BASE
			if vars.legendaries and vars.legendaries[id] and table.find(vars.legendaries[id], legId) then
				legTxt= legTxt .. StrColor(255,255,30,"\n\n - " .. legendaryEffects[legId])
			end
		end
		
		t.Text=legTxt
	end
	
	if t.Stat==13 or t.Stat==14 then
		local bolsterLevel8=getPartyLevel(1)
		local bolsterLevel7=getPartyLevel(2)
		local bolsterLevel6=getPartyLevel(3)
		local bolsterLevel8=math.max(bolsterLevel8-4,0)
		local bolsterLevel7=math.max(bolsterLevel7-4,0)
		local bolsterLevel6=math.max(bolsterLevel6-4,0)
		t.Text=t.Text .."\n\nTotal Levels gained: " .. StrColor(255,255,153,round(getTotalLevel())).. "\n\nLevels gained in MM6: " .. StrColor(255,255,153,round(vars.MMLVL[3]*100)/100) .. "\nLevels gained in MM7: " .. StrColor(255,255,153,round(vars.MMLVL[2]*100)/100) .. "\nLevels gained in MM8: " .. StrColor(255,255,153,round(vars.MMLVL[1]*100)/100) .. "\n\nBolster Level in MM6: " .. StrColor(255,255,153,round(bolsterLevel6)) .."\nBolster Level in MM7: " .. StrColor(255,255,153,round(bolsterLevel7)) .."\nBolster Level in MM8: " .. StrColor(255,255,153,round(bolsterLevel8))
	end
	if t.Stat==15 then
		local i=Game.CurrentPlayer
		local atk=Party[i]:GetMeleeAttack()
		local lvl=MawReferenceLevel()
		local bless=MawCore.Formulas.blessHitBonus(Party[i])
		local hitChance= round((MawCore.Formulas.mawHitChance(atk, lvl, bless) or 0)*10000)/100
		local capLvl=MawCore.Formulas.hitCapLevel(atk, bless, lvl)
		if capLvl then
			t.Text=string.format("%s\n\nHit chance: %s up to level %s monsters",t.Text,StrColor(255,255,100,"100%"),StrColor(255,255,100,capLvl))
		else
			t.Text=string.format("%s\n\nHit chance vs level %s monsters: %s%s",t.Text,lvl,StrColor(255,255,100,hitChance),StrColor(255,255,100,"%"))
		end
	end
	
	if t.Stat==16 then
		local i=Game.CurrentPlayer
		--damage tracker
		vars.damageTrack=vars.damageTrack or {}
		vars.damageTrack[Party[i]:GetIndex()]=vars.damageTrack[Party[i]:GetIndex()] or 0

		vars.damageTrack=vars.damageTrack or {}
		vars.damageTrack[Party[i]:GetIndex()]=vars.damageTrack[Party[i]:GetIndex()] or 0
		vars.damageTrackRanged=vars.damageTrackRanged or {}
		vars.damageTrackRanged[Party[i]:GetIndex()]=vars.damageTrackRanged[Party[i]:GetIndex()] or 0
				
		local damage= vars.damageTrack[Party[Game.CurrentPlayer]:GetIndex()] or 0
		t.Text=string.format("%s\n\nTOTAL DAMAGE RECOUNT\nTotal Damage done: %s",t.Text,StrColor(255,255,100,round(damage)))
		local damage= vars.damageTrackRanged[Party[Game.CurrentPlayer]:GetIndex()] or 0
		t.Text=string.format("%s\nTotal Ranged Damage done: %s",t.Text,StrColor(255,255,100,round(damage)))

        t.Text = string.format("%s\n\nTotal percentage, Melee/Ranged/Total:", t.Text)
		local total_map_damage_m = 0
		local total_map_damage_r = 0                
		local player_damage_m = {}
		local player_damage_r = {}
		for i = 0, Party.High do
			player_damage_m[i] = (vars.damageTrack[Party[i]:GetIndex()] or 0)
			player_damage_r[i] = (vars.damageTrackRanged[Party[i]:GetIndex()] or 0)
			total_map_damage_m = total_map_damage_m + player_damage_m[i]
			total_map_damage_r = total_map_damage_r + player_damage_r[i]
		end
		
		total_map_damage_m=math.max(total_map_damage_m,1)
		total_map_damage_r=math.max(total_map_damage_r,1)
        for i = 0, Party.High do
            t.Text = string.format("%s\n %s\t %29s\t%32s %s\t%37s %s\t%42s", t.Text, Party[i].Name,
			round(100 * player_damage_m[i] / total_map_damage_m),'/', 
			round(100 * player_damage_r[i] / total_map_damage_r),'/',
			round(100 * (player_damage_m[i] + player_damage_r[i]) / (total_map_damage_m + total_map_damage_r)),' %')
        end
		
		--HEALING RECOUNT
		for i=0,Party.High do
			local id=Party[i]:GetIndex()
			--initialize
			vars.regenerationHeal=vars.regenerationHeal or {}
			vars.regenerationHeal[id]=vars.regenerationHeal[id] or 0
			
			vars.healingDone=vars.healingDone or {}
			vars.healingDone[id]=vars.healingDone[id] or 0
			
			vars.leechDone=vars.leechDone or {}
			vars.leechDone[id]=vars.leechDone[id] or 0
		end
		local id=Party[Game.CurrentPlayer]:GetIndex()
		--show
		t.Text = t.Text .. "\n\nTOTAL HEALING RECOUNT:\nTotal Healing Done:  " .. StrColor(0,255,0,vars.healingDone[id]) .. "\nTotal Regen Healing: " .. StrColor(0,255,0,vars.regenerationHeal[id]) .. "\nTotal Leech Healing: " .. StrColor(0,255,0,vars.leechDone[id])
		
		--matrix
		t.Text = t.Text .. "\n\nTotal percentage, Heal/Regen/Leech/Total:"

		--totals
		local tot1=0
		local tot2=0
		local tot3=0
		for i=0,Party.High do
			local id=Party[i]:GetIndex()
			tot1=tot1+vars.healingDone[id]
			tot2=tot2+vars.regenerationHeal[id]
			tot3=tot3+vars.leechDone[id]
		end
		tot1=math.max(tot1,1)
		tot2=math.max(tot2,1)
		tot3=math.max(tot3,1)
		local tot4=tot1+tot2+tot3
		
        for i = 0, Party.High do
			local id=Party[i]:GetIndex()
            t.Text = string.format("%s\n %s\t %29s\t%32s %s\t%37s %s\t%42s %s\t%47s", t.Text, Party[i].Name,
			round(100 * vars.healingDone[id] / tot1),'/', 
			round(100 * vars.regenerationHeal[id] / tot2),'/',
			round(100 * vars.leechDone[id] / tot3),'/',
			round(100 * (vars.healingDone[id]+vars.regenerationHeal[id]+vars.leechDone[id]) / tot4),' %')
        end
		
		t.Text = t.Text .. "\n\nOnly healing done when monsters are in the nearbies is counted" 
		
	end
	
	
	if t.Stat==17 then
		local i=Game.CurrentPlayer
		local atk=Party[i]:GetRangedAttack()
		local lvl=MawReferenceLevel()
		local bless=MawCore.Formulas.blessHitBonus(Party[i])
		local hitChance= round((MawCore.Formulas.mawHitChance(atk, lvl, bless) or 0)*10000)/100
		local capLvl=MawCore.Formulas.hitCapLevel(atk, bless, lvl)
		if capLvl then
			t.Text=string.format("%s\n\nHit chance: %s up to level %s monsters",t.Text,StrColor(255,255,100,"100%"),StrColor(255,255,100,capLvl))
		else
			t.Text=string.format("%s\n\nHit chance vs level %s monsters: %s%s",t.Text,lvl,StrColor(255,255,100,hitChance),StrColor(255,255,100,"%"))
		end
	end
	
	if t.Stat==18 then
		local i=Game.CurrentPlayer
		mapvars.damageTrackRanged=mapvars.damageTrackRanged or {}
		mapvars.damageTrackRanged[Party[i]:GetIndex()]=mapvars.damageTrackRanged[Party[i]:GetIndex()] or 0

		mapvars.damageTrack=mapvars.damageTrack or {}
		mapvars.damageTrack[Party[i]:GetIndex()]=mapvars.damageTrack[Party[i]:GetIndex()] or 0
		mapvars.damageTrackRanged=mapvars.damageTrackRanged or {}
		mapvars.damageTrackRanged[Party[i]:GetIndex()]=mapvars.damageTrackRanged[Party[i]:GetIndex()] or 0

		local damage= mapvars.damageTrack[Party[Game.CurrentPlayer]:GetIndex()] or 0
		t.Text=string.format("%s\n\nCURRENT MAP DAMAGE RECOUNT\nMelee Damage done in current map: %s",t.Text,StrColor(255,255,100,round(damage)))
		local damage= mapvars.damageTrackRanged[Party[Game.CurrentPlayer]:GetIndex()] or 0
		t.Text=string.format("%s\nRanged Damage done in current map: %s",t.Text,StrColor(255,255,100,round(damage)))

            	t.Text = string.format("%s\n\nMap percentage, Melee/Ranged/Total:", t.Text)
		local total_map_damage_m = 0
		local total_map_damage_r = 0                
		local player_damage_m = {}
		local player_damage_r = {}
		for i = 0, Party.High do
			player_damage_m[i] = (mapvars.damageTrack[Party[i]:GetIndex()] or 0)
			player_damage_r[i] = (mapvars.damageTrackRanged[Party[i]:GetIndex()] or 0)
			total_map_damage_m = total_map_damage_m + player_damage_m[i]
			total_map_damage_r = total_map_damage_r + player_damage_r[i]
		end
		
		total_map_damage_m=math.max(total_map_damage_m,1)
		total_map_damage_r=math.max(total_map_damage_r,1)
        for i = 0, Party.High do
            t.Text = string.format("%s\n %s\t %29s\t%32s %s\t%37s %s\t%42s", t.Text, Party[i].Name,
			round(100 * player_damage_m[i] / total_map_damage_m),'/', 
			round(100 * player_damage_r[i] / total_map_damage_r),'/',
			round(100 * (player_damage_m[i] + player_damage_r[i]) / (total_map_damage_m + total_map_damage_r)),' %')
        end
		
		
		--HEALING RECOUNT
		for i=0,Party.High do
			local id=Party[i]:GetIndex()
			--initialize
			mapvars.regenerationHeal=mapvars.regenerationHeal or {}
			mapvars.regenerationHeal[id]=mapvars.regenerationHeal[id] or 0
			
			mapvars.healingDone=mapvars.healingDone or {}
			mapvars.healingDone[id]=mapvars.healingDone[id] or 0
			
			mapvars.leechDone=mapvars.leechDone or {}
			mapvars.leechDone[id]=mapvars.leechDone[id] or 0
		end
		local id=Party[Game.CurrentPlayer]:GetIndex()
		--show
		t.Text = t.Text .. "\n\nCURRENT MAP HEALING RECOUNT:\nHealing Done in current Map:  " .. StrColor(0,255,0,mapvars.healingDone[id]) .. "\nRegen Healing in current Map: " .. StrColor(0,255,0,mapvars.regenerationHeal[id]) .. "\nLeech Healing in current Map: " .. StrColor(0,255,0,mapvars.leechDone[id])
		
		--matrix
		t.Text = t.Text .. "\n\nMap percentage, Heal/Regen/Leech/Total:"

		--totals
		local tot1=0
		local tot2=0
		local tot3=0
		for i=0,Party.High do
			local id=Party[i]:GetIndex()
			tot1=tot1+mapvars.healingDone[id]
			tot2=tot2+mapvars.regenerationHeal[id]
			tot3=tot3+mapvars.leechDone[id]
		end
		tot1=math.max(tot1,1)
		tot2=math.max(tot2,1)
		tot3=math.max(tot3,1)
		local tot4=tot1+tot2+tot3
		
        for i = 0, Party.High do
			local id=Party[i]:GetIndex()
            t.Text = string.format("%s\n %s\t %29s\t%32s %s\t%37s %s\t%42s %s\t%47s", t.Text, Party[i].Name,
			round(100 * mapvars.healingDone[id] / tot1),'/', 
			round(100 * mapvars.regenerationHeal[id] / tot2),'/',
			round(100 * mapvars.leechDone[id] / tot3),'/',
			round(100 * (mapvars.healingDone[id]+mapvars.regenerationHeal[id]+mapvars.leechDone[id]) / tot4),' %')
        end
		t.Text = t.Text .. "\n\nOnly healing done when monsters are in the nearbies is counted" 
	end
	
	if t.Stat>=19 and t.Stat<=24 then
		t.Text=t.Text .. "\n\nDamage is reduced by an amount equal to % shown.\n\nLight resistance is equal to the lowest between Mind and Body resistances.\nDark resistance is equal to the lowest between elemental resistances.\nEnergy resistance is equal to the lowest resistance."
	end
end

function events.BuildStatInformationBox(t)
	if vars and vars.AusterityMode and t.Header and t.Header:lower():find("skill points", 1, true) then
		local needs=""
		if MawStackedMasteryNeeds and t.Player then
			local n=MawStackedMasteryNeeds(t.Player)
			needs=string.format("\n\nAuto-mastery now needs rank %s for Expert (%d skills at Expert or better), %s for Master (%d at Master or better) and %s for Grandmaster (%d at Grandmaster). Every skill already there raises it, except Identify Monster.",
				StrColor(255, 255, 100, n[2].rank), n[2].held, StrColor(255, 255, 100, n[3].rank), n[3].held, StrColor(255, 255, 100, n[4].rank), n[4].held)
		end
		t.Text = (t.Text or "") .. needs .. MawCore.Spellstrike.skillPointsText(t.Player)
	end
end
