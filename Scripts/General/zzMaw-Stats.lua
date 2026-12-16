-- ne pas créer de globales ni de tables à l'avance
map_data_reset_confirmation = map_data_reset_confirmation or 0

-- --- SAFETY SHIM: ne change pas l'équilibrage
if not rawget(_G, "safeGetMonsterLevel") then
  function safeGetMonsterLevel(mon)
    if type(getMonsterLevel) == "function" then
      return getMonsterLevel(mon)  -- logique d'origine
    end
    return (mon and mon.Level) or 0  -- fallback neutre
  end
end

local function ensureDamageTrackIfMapvars()
  if not mapvars then return false end
  mapvars.damageTrack       = mapvars.damageTrack       or {}
  mapvars.damageTrackRanged = mapvars.damageTrackRanged or {}
  return true
end

function events.KeyDown(t)
  if Game.CurrentScreen == 7 and Game.CurrentCharScreen == 100 then
    if t.Key == 82 then -- "R"
      Game.ShowStatusText("Map data reset, press Y to continue...")
      map_data_reset_confirmation = 1
    end

    if (t.Key ~= 89) and (t.Key ~= 82) and (map_data_reset_confirmation == 1) then
      map_data_reset_confirmation = 0
    end

    if t.Key == 89 and (map_data_reset_confirmation == 1) then -- "Y"
      map_data_reset_confirmation = 0
      pcall(function()
        if ensureDamageTrackIfMapvars() and Party and Party.High then
          for i = 0, Party.High do
            local p = Party[i]
            if p and p.GetIndex then
              local idx = p:GetIndex()
              mapvars.damageTrack[idx] = 0
              mapvars.damageTrackRanged[idx] = 0
            end
          end
        end
      end)
      Game.ShowStatusText("Current map data reset.")
    end
  end
end


AXE_CRIT_DAMAGE_PER_SKILL = 0.01

function MawReferenceLevel()
	if not vars.MMLVL then
		return 0
	end
	return round(getTotalLevel())
end

function getCritInfo(pl, dmgType, monLvl)
	if not pl then return 0, 1, false end
	monLvl = monLvl or MawReferenceLevel()

	local F = MawCore.Formulas
	local luck = pl.GetLuck and pl:GetLuck() or 0
	local totalCrit = F.critChance(luck, monLvl)
	local critDamageMultiplier = 1

	if dmgType == "spell" then
		local intellect = pl.GetIntellect and pl:GetIntellect() or 0
		critDamageMultiplier = F.critDamageMult(intellect, monLvl, vars.madnessMode, true)
	elseif dmgType == "heal" then
		--local intellect = pl.GetIntellect and pl:GetIntellect() or 0
		--critDamageMultiplier = intellect*3/4000 + 1.25
		return 0, 0, false
	else
		local accuracy = pl.GetAccuracy and pl:GetAccuracy() or 0
		critDamageMultiplier = F.critDamageMult(accuracy, monLvl, vars.madnessMode)
	end
	critDamageMultiplier=round(critDamageMultiplier*100)/100
	-- dagger bonus
	if not dmgType then
		for i = 0, 1 do
			local it = pl:GetActiveItem(i)
			if it then
				if GetItemSkill(it) == const.Skills.Dagger then
					local s, m = SplitSkill(pl:GetSkill(const.Skills.Dagger))
					if m > 2 then
						totalCrit = totalCrit + 0.05 + 0.01*s / math.min(1 + monLvl/200, 4)
					end
				end
			end
		end
	end

	-- axe bonus: either hand grants it, a second axe does not grant it again
	-- (unlike the dagger crit chance above, which is per hand on purpose)
	if not dmgType then
		for i = 0, 1 do
			local it = pl:GetActiveItem(i)
			if it and GetWeaponSkillFor(pl, it)==const.Skills.Axe then
				local s, m = SplitSkill(pl:GetSkill(const.Skills.Axe))
				if m >= 4 then
					critDamageMultiplier = critDamageMultiplier + AXE_CRIT_DAMAGE_PER_SKILL*s
				end
				break
			end
		end
	end

	-- Fate / HoP (buff rework)
	if vars.MAWSETTINGS == nil or vars.MAWSETTINGS.buffRework == "ON" then
		local potion = pl.GetIndex and potionBuffActive(pl, const.Spells.Fate)
		if potion or (pl.SpellBuffs and pl.SpellBuffs[4] and pl.SpellBuffs[4].ExpireTime >= Game.Time) then
			local s, m	= getBuffSkill(47, potion and pl)
			local s2, m2 = getBuffSkill(86)
			s = math.max(s, s2/1.5)
			m = math.max(m, m2)
			totalCrit = totalCrit + GetBuffMultiplier(const.Spells.Fate, s, m)
		end
	end

	if getMapAffixPower then
		if getMapAffixPower(20) then 
			totalCrit = totalCrit - getMapAffixPower(20)/100 
		end
		if getMapAffixPower(21) then
			critDamageMultiplier = (critDamageMultiplier - 1) * (1 - getMapAffixPower(21)/100) + 1
		end
	end

	local id = pl:GetIndex()
	if not (vars.legendaries and table.find(vars.legendaries[id], 14)) then
		totalCrit = math.min(totalCrit, 1)
	else
		totalCrit=totalCrit+0.1
	end

	local success = math.random() < totalCrit
	return totalCrit, critDamageMultiplier, success
end


--speed
--SPEED WILL NOW REDUCE RECOVERY TIME
oldTable={}
function events.GameInitialized2()
	for i=0,132 do 
		oldTable[i]={}
		for v=1,4 do
			oldTable[i][v]=Game.Spells[i]["Delay" .. masteryName[v]]
		end
	end
end
function events.PlayerCastSpell(t)
	local spell=t.SpellId
	local m=math.max(1,t.Mastery)
	Game.Spells[spell]["Delay" .. masteryName[m]]=getSpellDelay(t.Player,spell)
end

function getSpellDelay(pl,spell)
	if table.find(assassinClass, pl.Class) then
		return GetAssassinSpellDelay(pl,spell)
	end

	local soloMult=vars and vars.soloMode and MawCore.Formulas.soloRecoveryMult or 1
	if spell==122 then return round(120*soloMult) end

	local s,m=SplitSkill(pl.Skills[math.ceil(spell/11)+11])
	if m==0 then return round(150*soloMult) end
	local haste=math.floor(pl:GetSpeed()/SPELL_HASTE_DIVISOR)
	local enchantMult=1
	if HasSpellHasteEnchant(pl) then
		enchantMult=SPELL_HASTE_ENCHANT_MULT
	end
	local ascensionSkill=0
	local skill=SplitSkill(pl:GetSkill(const.Skills.Learning))
	if table.find(spells, spell) or (healingSpells and healingSpells[spell]) or CCMAP[spell] then
		ascensionSkill=skill
		if table.find(elementalistClass, pl.Class) then
			ascensionSkill=0
			for i=12, 15 do
				local s,m=SplitSkill(pl.Skills[i])
				ascensionSkill=ascensionSkill+s/4
			end
			ascensionSkill=math.floor(ascensionSkill)
		end
	end
	--Austerity, Mass Distortion: slowed by character level instead of Ascension, about the
	--average character's Ascension at that level (Estimates: 4.6 + level/6.9)
	if spell==44 and vars.AusterityMode then
		ascensionSkill=pl.LevelBase/7+4
	end
	

	--shield/armor impair
	--slow depending on item
	armorDelay=1
	local it=pl:GetActiveItem(0)
	if it then
		local skill=it:T().Skill
		if weaponImpair[skill] then
			local s,m=SplitSkill(pl:GetSkill(skill))
			armorDelay=armorDelay+weaponImpair[skill][m]/100
		end
	end
	local it=pl:GetActiveItem(3)
	if it then
		local skill=it:T().Skill
		if weaponImpair[skill] then
			local s,m=SplitSkill(pl:GetSkill(skill))
			armorDelay=armorDelay+weaponImpair[skill][m]/100
		end
	end

	--Austerity keeps the old CC: recovery like any other spell
	if CCMAP[spell] and not vars.AusterityMode then
		local school=math.ceil(spell/11)+11
		local s,m=SplitSkill(pl:GetSkill(school))
		local speedMultiplier=1.015^(ascensionSkill-s)
		local delay=round(oldTable[spell][m]*speedMultiplier*soloMult)
		return delay
	end
	
	local hasteDiv=1
	if vars.MAWSETTINGS.buffRework=="ON" then
		local hasteMult=1
		if Party.SpellBuffs[8].ExpireTime>=Game.Time or potionBuffActive(pl, const.Spells.Haste) then
			local s, m=bestBuffSource(5, pl, buffValueMult)
			hasteDiv=math.max(1+GetBuffMultiplier(const.Spells.Haste, s, m), hasteDiv)
		end
	end
	--Austerity rules v3 damage spells: 1% slower per Ascension rank (their damage and mana take the
	--same factor, Formulas.austSlow); everything else keeps ascensionRecoveryMult
	local slow=MawCore.Formulas.ascensionRecoveryMult(ascensionSkill)
	if austerityNewSpellCurve and austerityNewSpellCurve(pl, spell) then
		slow=MawCore.Formulas.austSlow(ascensionSkill)
	end
	local delay=round(oldTable[spell][m]/(1+haste/100)*slow/hasteDiv/enchantMult*soloMult)*armorDelay
	if table.find(elementalistClass, pl.Class) then
		delay=delay*1.5
		local id=pl:GetIndex()
		vars.eleStacks=vars.eleStacks or {}
		vars.eleStacks[id]=vars.eleStacks[id] or 0
		local stacks=vars.eleStacks[id]
		local speedIncrease=1+stacks*0.05
		delay=delay/speedIncrease
	end
	if spell==123 then
		delay=round(pl:GetAttackDelay(true)*1.5)
	end
	if getMapAffixPower(27) then
		delay=delay/(1-getMapAffixPower(27)/100)
	end
	delay=round(delay)
	return delay
end
function events.PlayerAttacked(t)
	if t.Attacker and t.Attacker.Monster then
		mon=t.Attacker.Monster --don't set local
	end
end


function CalcHitOrMiss(monLvl, speed)
	return MawCore.Formulas.chanceToBeHit(speed, monLvl)>=math.random()
end

--body building description
function events.GameInitialized2()
	txt=Skillz.getDesc(27,1) .. "\n\nHit Points are also increased " .. bodybuildingHP[1] .. "-" .. bodybuildingHP[2] .. "-" .. bodybuildingHP[3] .. "-" .. bodybuildingHP[4] .. "% per skill point, depending on mastery."
	Skillz.setDesc(27,1,txt)
end

STAT_DAMAGE_DIVISOR = 1000

function GetMightDamageMultiplier(mightAmount, playerLevel)
	return mightAmount/STAT_DAMAGE_DIVISOR
end

--The Leech block at the bottom of the Power tooltip. Reads the same lifeLeech
--table stage_leech spends, so the shown percentages are the ones applied.
function leechAllText(pl)
	local id=pl:GetIndex()
	if not (lifeLeech and lifeLeech[id]) then
		return ""
	end
	local m=lifeLeech[id].Melee or 0
	local r=lifeLeech[id].Ranged or 0
	local s=lifeLeech[id].Spell or 0
	if m==0 and r==0 and s==0 then
		return ""
	end
	--a negative leech (Hades) drains: red, not healing green
	local function pct(v)
		if v<0 then
			return StrColor(255,64,64, round(v*100) .. "%")
		end
		return StrColor(0,255,0, round(v*100) .. "%")
	end
	return string.format("\n\nPhysical Leech: %s\nMagical Leech: %s",
			pct(m), pct(s))
		.. "\nLeech done with bow is halved. Magical Leech also includes damage done with weapons enchants."
		.. "\nLeech counts health bars, not damage: take away 50% of a monster's health with 10% leech, and you heal 5% of your own."
		.. "\nEvery monster is measured with the bar of the middle variant of its family: weak variants leech for less, strong ones and bosses for more."
end

function getIntellectDamageMultiplier(intellectAmount, playerLevel)
	return intellectAmount/STAT_DAMAGE_DIVISOR
end

function events.Regeneration(t)
	--HP
	if t.PlayerIndex<=Party.High then
		totHP=Party[t.PlayerIndex]:GetFullHP()
			for it in Party[t.PlayerIndex]:EnumActiveItems() do
				if it.Bonus2 == 37 or it.Bonus2==44 or it.Bonus2==50 or it.Bonus2==54 then			
					t.HP=t.HP+math.max(totHP*0.01-1,0)
				end
			end
		t.HP=round(t.HP)
		--SP
		totSP=Party[t.PlayerIndex]:GetFullSP()
			for it in Party[t.PlayerIndex]:EnumActiveItems() do
				if it.Bonus2 == 38 or it.Bonus2==47 or it.Bonus2==55 then		
					t.SP=t.SP+math.max(totSP*0.01-1,0)
				end
			end
		t.SP=round(t.SP)
	end
end
--mistform
--
--The engine has its own mist-form rule. The mod replaces it with a flat 0.25
--to physical damage in the damage pipeline, so the buff is zeroed for the
--duration of the hit -- PlayerAttacked fires before the engine resolves it --
--and put back next tick. The pipeline keys the 0.25 off "a restore is
--pending on this character".
--
--That flag used to be a single boolean raised on EVERY attack, mist form or
--not, so the 0.25 applied to every physical hit in the game on every
--character: monsters landed at a quarter of what their tooltip advertised.
--Two things fix it -- the buff has to actually be up, and the flag is per
--character, since one party member in mist form must not quarter the hits
--the other four take. The saved expiry lives in the same table for the same
--reason: as a lone global, two characters hit in one tick overwrote it.
restoringMistformTime = {}
function events.PlayerAttacked(t)
	local pl=t.Player
	local id=pl:GetIndex()
	if restoringMistformTime[id] then return end
	if pl.SpellBuffs[26].ExpireTime<=Game.Time then return end
	restoringMistformTime[id]=pl.SpellBuffs[26].ExpireTime
	pl.SpellBuffs[26].ExpireTime=0
	RunNextTick(function()
		pl.SpellBuffs[26].ExpireTime=restoringMistformTime[id]
		restoringMistformTime[id]=nil
	end)
end

--shaman Air / DK Body-or-Dark damage reduction; the % printed in tooltips
--comes from MawCore.Formulas.reductionPercent

--legendary 22: 3% per active monster within 512, never past half.
local function legendaryCrowdMultiplier(pl)
	local id=pl:GetIndex()
	if not (vars and vars.legendaries and vars.legendaries[id]
			and table.find(vars.legendaries[id], 22)) then
		return 1
	end
	--Global/ owns getDistanceToMonster, so it can be absent outside a game
	if not getDistanceToMonster then
		return 1
	end
	local count=0
	for i=0, Map.Monsters.High do
		if Map.Monsters[i].Active and getDistanceToMonster(Map.Monsters[i])<=512 then
			count=count+1
		end
	end
	return math.max(0.97^count, 0.5)
end

--Shaman Water outside Austerity and Seraph Spirit take a share of the hit an average character of
--the level whose expected skill is the school rank takes; Water is also cut by an Air of that
--expected skill. In Austerity, Shaman Water at the reference rank takes
--Formulas.shamanAusterity.waterPct of an average hit at the Shaman's own level off every hit
--taken, growing with (Water/reference)^1.25. Never below 1 - Formulas.flatClassCap() of the hit:
--50% outside Austerity, 20% in Austerity (applyPostMitigation)
local levelHitCache, levelHitDifficulty={}, nil
function events.LoadMap()
	levelHitCache={}
end

local function levelHit(skill)
	local difficulty=GetDifficulty()
	if difficulty~=levelHitDifficulty then
		levelHitCache, levelHitDifficulty={}, difficulty
	end
	local cached=levelHitCache[skill]
	if not cached then
		local referenceLevel=levelAtSkill(skill)
		local _,_,_,avgTaken=getPlayerEstimatedVitality(referenceLevel+1)
		cached={getMonsterDamage(false,referenceLevel+1)*avgTaken, estimateSkill(referenceLevel)}
		levelHitCache[skill]=cached
	end
	return cached[1], cached[2]
end

--Austerity: Shaman Water and Mana Shield efficiency are divided by this in a party of one or two
function MawLowPartyDivisor()
	if not (vars and vars.AusterityMode) then
		return 1
	end
	return MawCore.Formulas.lowPartyDivisor(Party.High+1)
end

function shamanWaterFlat(pl)
	local skill=SplitSkill(pl.Skills[const.Skills.Water])
	if not (vars and vars.AusterityMode) then
		if skill<=0 then
			return 0
		end
		local hit, referenceSkill=levelHit(skill)
		return round(hit*MawCore.Formulas.shamanWaterPctNonAusterity/(1+0.01*referenceSkill))
	end
	--the Shaman's own level for both the hit and the reference rank
	local lvl=pl.LevelBase
	local _,_,_,avgTaken=getPlayerEstimatedVitality(lvl+1)
	return round(getMonsterDamage(false,(lvl+1))*avgTaken*MawCore.Formulas.shamanAusterity.waterPct
		*MawCore.Formulas.shamanSchoolFactor(skill, lvl)/MawLowPartyDivisor())
end

function seraphSpiritFlat(pl)
	local skill=SplitSkill(pl.Skills[const.Skills.Spirit])
	if skill<=0 then
		return 0
	end
	return round(levelHit(skill)*MawCore.Formulas.seraphSpiritPct)
end

local function flatClassReduction(pl)
	if pl.Unconscious~=0 or pl.Dead~=0 or pl.Eradicated~=0 then
		return 0
	end
	if table.find(shamanClass, pl.Class) then
		return shamanWaterFlat(pl)
	elseif table.find(seraphClass, pl.Class) then
		return seraphSpiritFlat(pl)
	end
	return 0
end

local function applyPostMitigation(pl, damage, originalDamage, ratioOnly)
	damage=math.max(damage, originalDamage*MawCore.Formulas.damageFloor)
	local id=pl:GetIndex()
	if vars and vars.legendaries and vars.legendaries[id]
			and table.find(vars.legendaries[id], 18) then
		damage=damage*0.9
	end
	damage=damage*legendaryCrowdMultiplier(pl)
	local shamanFloor
	if table.find(shamanClass, pl.Class) and not (vars and vars.AusterityMode) then
		local air=SplitSkill(pl.Skills[const.Skills.Air])
		shamanFloor=damage*MawCore.Formulas.shamanAirDiv(air)*(1-MawCore.Formulas.shamanMaxReduction)
	end
	if not ratioOnly then
		local flat=flatClassReduction(pl)
		if flat>0 then
			damage=math.max(damage-flat, damage*(1-MawCore.Formulas.flatClassCap()))
		end
	end
	--Austerity Shaman: Air divides after Water's flat reduction (classDamageReduction leaves it here)
	if table.find(shamanClass, pl.Class) and vars and vars.AusterityMode then
		local air=SplitSkill(pl.Skills[const.Skills.Air])
		damage=math.max(damage/MawCore.Formulas.shamanAirDiv(air), originalDamage*MawCore.Formulas.damageFloor)
	end
	if shamanFloor then
		damage=math.max(damage, shamanFloor)
	end
	return damage
end

local function classDamageReduction(pl, damage, dkSkill)
	if table.find(shamanClass, pl.Class) then
		if vars and vars.AusterityMode then
			return damage	--Austerity: Air divides after Water, in applyPostMitigation
		end
		local s=SplitSkill(pl.Skills[const.Skills.Air])
		damage=damage/MawCore.Formulas.shamanAirDiv(s)
	elseif table.find(dkClass, pl.Class) then
		local s=SplitSkill(pl.Skills[dkSkill])
		damage=damage/(1+0.01*s)
	end
	return damage
end

--reduce damage by %

--pokes the throttled label tasks whenever something they display changes
--(player, screen, char tab, mouse-held item) -- NOTES.md
local lastLabelScreen, lastLabelCharScreen, labelPokes = nil, nil, 0
local lmNum, lmBonus, lmStr, lmB2, lmChg, lmMax, lmExp, lmCond
mawTick_LabelWatch=function()
	local mi=Mouse.Item
	local changed = Game.CurrentScreen~=lastLabelScreen
		or Game.CurrentCharScreen~=lastLabelCharScreen
		or mi.Number~=lmNum or mi.Bonus~=lmBonus or mi.BonusStrength~=lmStr
		or mi.Bonus2~=lmB2 or mi.Charges~=lmChg or mi.MaxCharges~=lmMax
		or mi.BonusExpireTime~=lmExp or mi.Condition~=lmCond
	if changed then
		--two poke frames: the deferred itemStats refresh (mawRefresh via
		--RunNextTick) may land a frame behind the first poke
		labelPokes=2
		lastLabelScreen = Game.CurrentScreen
		lastLabelCharScreen = Game.CurrentCharScreen
		lmNum, lmBonus, lmStr, lmB2 = mi.Number, mi.Bonus, mi.BonusStrength, mi.Bonus2
		lmChg, lmMax, lmExp, lmCond = mi.Charges, mi.MaxCharges, mi.BonusExpireTime, mi.Condition
	end
	if labelPokes>0 then
		labelPokes=labelPokes-1
		local now=MawCore.Scheduler.now
		now("stats/pool-labels")
		now("stats/power-labels")
		now("classes/dragon-charscreen")
		--poke-only tasks (interval -1): they run ONLY from here, on the same
		--signals -- player, screen, char tab, mouse-held item
		now("skills/misc-skills-ui")
		now("alchemy/reagent-power")
	end
end

function events.SelectedPlayerChanged()
	labelPokes=2
end

--TOOLTIPS
function events.Action(t)
	if vars.MAWSETTINGS.buffRework=="ON" then
		if t.Action==94 and Game.CurrentScreen==0 then
			local i=t.Param-1
			if i>=0 and i<=Party.High and vars.currentManaPool[i] and vars.maxManaPool[i]>0 then
				local manaPool=round(vars.currentManaPool[i]/vars.maxManaPool[i]*1000)/10
				Game.GlobalTxt[212]=StrColor(0,100,255,"Mana " .. manaPool .. "%")
				if manaPool==100 then
					Game.GlobalTxt[212]=StrColor(0,100,255,"Mana")
				end
			end
			if i>=0 and i<=Party.High and vars.currentHPPool[i] and vars.maxHPPool[i]>0 then
				local hpPool=round(vars.currentHPPool[i]/vars.maxHPPool[i]*1000)/10
				Game.GlobalTxt[108]=StrColor(0,255, 0,"HP " .. hpPool .. "%")
				if hpPool==100 then
					Game.GlobalTxt[108]=StrColor(0,255, 0,"Hit Points")
				end
			end
		end
	end
end
function mawTick_PoolLabels()
	if Game.CurrentCharScreen==100 and Game.CurrentScreen==7 then
		i=Game.CurrentPlayer 
		if i<0 or i>Party.High then return end --prevent bug message
		if vars.MAWSETTINGS.buffRework=="ON" and vars.maxManaPool and (vars.maxManaPool[i] or 0)>0 then
			local manaPool=round(vars.currentManaPool[i]/vars.maxManaPool[i]*1000)/10
			Game.GlobalTxt[212]=StrColor(0,100,255,"Mana " .. manaPool .. "%")
			if manaPool==100 then
				Game.GlobalTxt[212]=StrColor(0,100,255,"Mana")
			end
		end
		
		if vars.MAWSETTINGS.buffRework=="ON" and vars.maxHPPool and (vars.maxHPPool[i] or 0)>0 then
			local hpPool=round(vars.currentHPPool[i]/vars.maxHPPool[i]*1000)/10
			Game.GlobalTxt[108]=StrColor(0,255, 0,"HP " .. hpPool .. "%")
			if hpPool==100 then
				Game.GlobalTxt[108]=StrColor(0,255, 0,"Hit Points")
			end
		end
		
		pl=Party[i]
		local resistances={}
		local resistances2={}
		local damageList={0,1,2,3,7,8}
		for i=10,15 do
			resistances[i]=pl:GetResistance(i)
			if resistances[i]>=64000 then
				resistances[i]="Immune"
			end
			resistances2[i]=100-math.max(round(calcMawDamage(pl,damageList[i-9],1000,false,MawReferenceLevel(),true))/10, 0)
			resistances2[i]=round(resistances2[i]*100)/100
			if resistances2[i]%1==0 then
				resistances2[i]=resistances2[i] .. ".0"
			end
		end
		local resistanceText={}
		local id=pl:GetIndex()
		for i=1,6 do
			if vars.normalEnchantResistance[id][10+i]>0 then
				resistanceText[i]=StrColor(0,255,0,string.format("%6s", resistances[9+i]))
			else
				resistanceText[i]=string.format("%6s", resistances[9+i])
			end
		end
		Game.GlobalTxt[87]=StrColor(255, 70, 70,    string.format(resListBackup[1] .. "\t            %s%s ",resistances2[10],"%")) .. resistanceText[1] .. "\n\n\n\n\n\n\n\n\n"
		Game.GlobalTxt[6]=StrColor(173, 216, 230,   string.format(resListBackup[2] .. "\t            %s%s ",resistances2[11],"%")) .. resistanceText[2] .. "\n\n\n\n\n\n\n\n\n"
		Game.GlobalTxt[240]=StrColor(100, 180, 255, string.format(resListBackup[3] .. "\t            %s%s ",resistances2[12],"%")) .. resistanceText[3] .. "\n\n\n\n\n\n\n\n\n"
		Game.GlobalTxt[70]=StrColor(153, 76, 0,     string.format(resListBackup[4] .. "\t            %s%s ",resistances2[13],"%")) .. resistanceText[4] .. "\n\n\n\n\n\n\n\n\n"
		Game.GlobalTxt[142]=StrColor(200, 200, 255, string.format(resListBackup[5] .. "\t            %s%s ",resistances2[14],"%")) .. resistanceText[5] .. "\n\n\n\n\n\n\n\n\n"
		Game.GlobalTxt[29]=StrColor(255, 192, 203,  string.format(resListBackup[6] .. "\t            %s%s ",resistances2[15],"%"))	 .. resistanceText[6] .. "\n\n\n\n\n\n\n\n\n"
		statsChanged=true
	elseif statsChanged and (Game.CurrentCharScreen~=100 or Game.CurrentScreen~=7) then
		Game.GlobalTxt[87]=resListBackup[1]
		Game.GlobalTxt[6]=resListBackup[2]
		Game.GlobalTxt[240]=resListBackup[3]
		Game.GlobalTxt[70]=resListBackup[4]
		Game.GlobalTxt[142]=resListBackup[5]
		Game.GlobalTxt[29]=resListBackup[6]
		statsChanged=false
	end
end

function events.BeforeLoadMap()
	if not resListBackup then
		resListBackup={}
		resListBackup[1]=Game.GlobalTxt[87]
		resListBackup[2]=Game.GlobalTxt[6]
		resListBackup[3]=Game.GlobalTxt[240]
		resListBackup[4]=Game.GlobalTxt[70]
		resListBackup[5]=Game.GlobalTxt[142]
		resListBackup[6]=Game.GlobalTxt[29]
	end
end

damageKindMap={
	[0]=const.Damage.Fire,
	[1]=const.Damage.Air,
	[2]=const.Damage.Water,
	[3]=const.Damage.Earth,
	[4]=const.Damage.Phys,
	[6]=const.Damage.Spirit,
	[7]=const.Damage.Mind,
	[8]=const.Damage.Body,
	[9]=const.Damage.Light,
	[10]=const.Damage.Dark,
}

--spear reset stacks after kill
function events.MonsterKilled(mon)
	local id=mon:GetIndex()
	if mapvars.spearDamageIncrease and mapvars.spearDamageIncrease[id] then
		mapvars.spearDamageIncrease[id]=0
	end
	if mapvars.legendaryDamageTaken and mapvars.legendaryDamageTaken[id] then
		mapvars.legendaryDamageTaken[id]=0
	end
end

--stats breakpoints
function events.GetStatisticEffect(t)
	if t.Value >=25 then
		t.Result=math.floor(t.Value/5)
	end
end


--crit message
local hook, autohook, autohook2, asmpatch = mem.hook, mem.autohook, mem.autohook2, mem.asmpatch
local u1, u2, u4, i1, i2, i4 = mem.u1, mem.u2, mem.u4, mem.i1, mem.i2, mem.i4
local critAttackMsg = "" 
local critShootMsg = "" 
local critKillMsg = "" 

autohook(0x4376AC, function(d)
	local addr, result = u4[d.esp + 4]
	if addr == u4[0x6016D8] then -- attack
		result = mem.topointer(critAttackMsg)
	elseif addr == u4[0x60173C] then -- shoot
		result = mem.topointer(critShootMsg)
	elseif addr == u4[0x601704] then -- kill
		result = mem.topointer(critKillMsg)
	else
		error("Unknown attack message type")
	end
	u4[d.esp + 4] = result
	MawCore.DamageState.setCrit(false)
end)

--resistance map
damageKindResistance={
	[0] = {10},
	[1] = {11},
	[2] = {12},
	[3] = {13},
	[6] = {14},
	[7] = {14},
	[8] = {15},
	[9] = {14,15},
	[10] = {10,11,12,13},
	[12] = {10,11,12,13,14,15},
}

buffToResistance={
	[0] = 6,
	[1] = 0,
	[2] = 17,
	[3] = 4,
	[6] = 12,
	[7] = 12,
	[8] = 1,
	[9] = {12,1},
	[10] = {6,0,17,4},
	[12] = {12,1,6,0,17,4},
}

buffToSpell={
	[0] = 3,
	[1] = 14,
	[2] = 25,
	[3] = 36,
	[6] = 58,
	[7] = 58,
	[8] = 69,
	[9] = {58,69},
	[10] = {3,14,25,36},
	[12] = {58,69,3,14,25,36},
}

--[[UNUSED
function compute_damage(x)
    -- Start with the base damage multiplier
    local damage = 1
	x=math.max(x,0)
    -- Loop through each step from 1 to the floor of x
    for i = 1, math.floor(x) do
        -- Multiply the damage by (2 - i*0.2)
        damage = damage * math.max(2.2 - i * 0.1, 1.8)
    end

    -- If x is not an integer, handle the fractional part
    local fractional_part = x - math.floor(x)
    if fractional_part > 0 then
        damage = damage * math.max(2.2 - (math.floor(x) + 1) * 0.1,1.8) ^ fractional_part
    end
	
    return damage
end
]]

function calcMawDamage(pl,damageKind,originalDamage,rand,monLvl,ratioOnly)
	local monLvl=monLvl or pl.LevelBase

	local id=pl:GetIndex()
	--AC for phys
	local damage = originalDamage
	
	--PHYSICAL DAMAGE CALCULATION
	if damageKind==4 then 		
		local AC=pl:GetArmorClass()
		if getMapAffixPower(28) then
			AC=AC*(1-getMapAffixPower(28)/100)
		end
		local damage=round(damage*MawCore.Formulas.armorDamageTaken(AC, monLvl))
		
		--dk/shaman
		damage=classDamageReduction(pl, damage, const.Skills.Body)
		--enchant reduction
		if vars.shieldEnchant and vars.shieldEnchant[id] then
			damage=damage*0.85
		end
		return applyPostMitigation(pl, damage, originalDamage, ratioOnly)
	end
	
	
	damage=classDamageReduction(pl, damage, const.Skills.Dark)

	--MAGIC DAMAGE CALCULATION
	--shield buff
	if vars.MAWSETTINGS.buffRework=="ON" then
		if Party.SpellBuffs[14].ExpireTime>=Game.Time or potionBuffActive(pl, const.Spells.Shield) then
			local s,m=bestBuffSource(17, pl, buffValueMult)
			damage=damage*math.max(1-GetBuffMultiplier(const.Spells.Shield, s, m),0.7)
		end
	else
		if pl.SpellBuffs[11].ExpireTime>Game.Time or Party.SpellBuffs[14].ExpireTime>Game.Time  then --shield buff
			damage=damage*0.85
		end
	end
	--shield skill
	if pl:GetActiveItem(0) then
		local it=pl:GetActiveItem(0)
		if it and it:T().Skill==const.Skills.Shield then --shield skill
			s,m=SplitSkill(pl.Skills[const.Skills.Shield])
			if m>=4 then
				damage=damage*0.85
			end
		end
	end
	
	--get resistances
	if not damageKindResistance[damageKind] then
		local damage=round(damage)
		return applyPostMitigation(pl, damage, originalDamage, ratioOnly)
	end
	local res=math.huge
	local resList=damageKindResistance[damageKind]
	
	-- Initialize enchant resistance table
	vars.normalEnchantResistance=vars.normalEnchantResistance or {}
	vars.normalEnchantResistance[id]=vars.normalEnchantResistance[id] or {}
	
	-- Find the resistance type that provides the highest effective protection
	local bestEffectiveRes = 0
	local effectiveBaseRes=0
	local baseRes=0
	for i=1,#resList do
		baseRes = pl:GetResistance(resList[i])
		
		-- Get item enchant resistance for this resistance type
		vars.normalEnchantResistance[id][resList[i]+1]=vars.normalEnchantResistance[id][resList[i]+1] or 0
		local itemRes = vars.normalEnchantResistance[id][resList[i]+1]
		
		-- Apply legendary power 16 to item resistance
		if vars.legendaries and vars.legendaries[id] and table.find(vars.legendaries[id], 16) then
			itemRes=itemRes*1.5
		end
		
		-- Calculate total resistance for this type (base resistance with item enchant multiplier)
		local itemResMultiplier = MawCore.Formulas.enchantResistanceDamageTaken(itemRes)
		local totalRes = baseRes 
		
		-- Apply map affix reduction if present
		if getMapAffixPower(29) then
			totalRes=totalRes*(1-getMapAffixPower(29)/100)
		end
		
		-- Calculate the effective resistance using the proper formula
		local effectiveRes=MawCore.Formulas.resistanceDamageTaken(totalRes, monLvl)*itemResMultiplier
		
		-- Keep track of the highest effective resistance (best protection)
		if effectiveRes > bestEffectiveRes then
			bestEffectiveRes = effectiveRes
			effectiveBaseRes = baseRes
		end
	end
	
	-- Skip if this resistance is immune
	if effectiveBaseRes>=65000 then
		return 0
	end

	local res = bestEffectiveRes
	--randomize resistance
	if res>0 and rand then
		local roll=(math.random()+math.random())-1
		res=math.max(0, res+(math.min(res,1-res)*roll))
	end
	
	local damage=round(damage*res)
	return applyPostMitigation(pl, damage, originalDamage, ratioOnly)
end


function mawTick_PowerLabels()
	if Game.CurrentCharScreen==100 and Game.CurrentScreen==7 then
		local i=Game.CurrentPlayer
		if i<0 or i>Party.High then return end
		local pl=Party[i]
		local shownVitality
		DPS1, DPS2, DPS3, vitality, shownVitality=calcPowerVitality(pl, true)
		--get spell and its damage
		spellIndex = pl.AttackSpell==0 and pl.QuickSpell or pl.AttackSpell
		
        if spellPowers[spellIndex] or (healingSpells and healingSpells[spellIndex]) then 		
			Game.GlobalTxt[47]=string.format("M/R/S:%s/%s/%s\n\n\n\n\n\n\n",StrColor(255,0,0,DPS1),StrColor(200,200,0,DPS2),StrColor(50,50,220,DPS3))
		else
		    Game.GlobalTxt[47]=string.format("M/R:%s/%s\n\n\n\n\n\n\n",StrColor(255,0,0,DPS1),StrColor(200,200,0,DPS2))
		end
		if vars.AusterityMode then
			--Austerity: vitality / sustained vitality (with healing, see calcPowerVitality)
			Game.GlobalTxt[172]=string.format("Vit/Sus: %s/%s\n\n\n\n\n\n\n\n",StrColor(0,255,0,vitality),StrColor(0,200,255,shownVitality))
		else
			Game.GlobalTxt[172]=string.format("Vitality: %s\n\n\n\n\n\n\n\n",StrColor(0,255,0,vitality))
		end
	else
		Game.GlobalTxt[47]="Condition"
		Game.GlobalTxt[172]="Quick Spell"
	end
end


function events.GameInitialized2()
	for i=12,38 do
		Skillz.setDesc(i,1,Skillz.getDesc(i,1) .. "\n")
	end
end

function calcPowerVitality(pl, statsMenu)
	local DPS1=0
	local DPS2=0
	local DPS3=0
	--get spell and its damage
	spellIndex = pl.AttackSpell==0 and pl.QuickSpell or pl.AttackSpell
	--MELEE
	local low=pl:GetMeleeDamageMin()
	local high=pl:GetMeleeDamageMax()
	local accuracy=pl:GetAccuracy()
	local luck=pl:GetLuck()
	local delay=pl:GetAttackDelay()
	local dmg=(low+high)/2
	--hit chance
	local atk=pl:GetMeleeAttack()
	local lvl=MawReferenceLevel()
	local hitChance= MawCore.Formulas.mawHitChance(atk, lvl,
		MawCore.Formulas.blessHitBonus(pl)) or 0
	local critChance, critMult=getCritInfo(pl,false,lvl)
	local enchantDamage=0
	for i=0,1 do
		local it=pl:GetActiveItem(i)
		if it and it:T().EquipStat<=2 then
			local dmg1=calcEnchantDamage(pl, it, 0, false, false, "power")
			local dmg2=calcFireAuraDamage(pl, it, 0, true, false, "power")
			enchantDamage=enchantDamage+dmg1+dmg2+MawArtifactOnHitPower(it, pl)
		end
	end
	DPS1=round((dmg*(1+math.min(critChance,1)*(critMult-1))*damageMultiplier[pl:GetIndex()]["Melee"]+enchantDamage)/(delay/100)*hitChance*math.max(critChance,1))
	

	--RANGED
	local low=pl:GetRangedDamageMin()
	local high=pl:GetRangedDamageMax()
	local delay=pl:GetAttackDelay(true)
	local dmg=(low+high)/2
	--hit chance
	local atk=pl:GetRangedAttack()
	local hitChance= MawCore.Formulas.mawHitChance(atk, lvl,
		MawCore.Formulas.blessHitBonus(pl)) or 0
	local it=pl:GetActiveItem(2)
	enchantDamage=0
	if it and it:T().EquipStat<=2 then
		local dmg=calcEnchantDamage(pl, it, 0, false, false, "power")
		local dmg2=calcFireAuraDamage(pl, it, 0, true, false, "power")
		enchantDamage=enchantDamage+dmg+dmg2+MawArtifactOnHitPower(it, pl)
	end
	local s,m=SplitSkill(pl.Skills[const.Skills.Bow])
	local arrows=m>=3 and 2 or 1
	if m>=3 and vars.AusterityMode then	--Austerity: each of the two arrows does 25% less
		arrows=2*MawCore.Formulas.austerityDoubleArrowMult
	end
	local DPS2=round((dmg*(1+math.min(critChance,1)*(critMult-1))*damageMultiplier[pl:GetIndex()]["Ranged"]+enchantDamage)*arrows/(delay/100)*hitChance*math.max(critChance,1))
	if spellPowers[spellIndex] or (healingSpells and healingSpells[spellIndex]) then 
		--calculate damage
		--skill
		skillType=math.floor((spellIndex-1)/11)+12
		skill, mastery=SplitSkill(pl:GetSkill(skillType))
		local mastery=math.max(1,mastery)
		--SPELLS
		local ascensionSkill, m = SplitSkill(pl:GetSkill(const.Skills.Learning))
		if spellPowers[spellIndex] then
			diceMin, diceMax, damageAdd = ascendSpellDamage(ascensionSkill, m, spellIndex, nil, nil, mastery)
		else
			diceMin, diceMax, damageAdd = healingSpells[spellIndex].Scaling[mastery], healingSpells[spellIndex].Scaling[mastery], healingSpells[spellIndex].Base[mastery]
		end
		
		power=damageAdd + skill*(diceMin+diceMax)/2
		intellect=pl:GetIntellect()	
		personality=pl:GetPersonality()
		if healingSpells and healingSpells[spellIndex] then
			critChance, critDamage=getCritInfo(pl, "heal")
			local level = pl.LevelBase
			power=power*(1+personality/math.min(1000+level*3, 4000))  -- Personality affects healing
		else
			critChance, critDamage=getCritInfo(pl, "spell",lvl)
			power=power*(1+getIntellectDamageMultiplier(intellect, lvl))   -- Intellect affects spell damage, might curve
		end
		enchantDamage=0
		for i=0,2 do 
			local it=pl:GetActiveItem(i)
			if it and it:T().EquipStat<=2 then
				local dmg=calcEnchantDamage(pl, it, 0, false, true, "power")
				local dmg2=calcFireAuraDamage(pl, it, 0, false, true, "power")
				enchantDamage=enchantDamage+dmg+dmg2
			end
		end
		enchantDamage=enchantDamage*GetSpellEnchantMult(spellIndex, ascensionSkill, mastery, pl)
		haste=math.floor(pl:GetSpeed()/10)/100+1
		delay=getSpellDelay(pl,spellIndex) or 100
		DPS3=round((power*(1+math.min(critChance,1)*(critDamage-1))+enchantDamage)/(delay/100)*math.max(critChance,1))			
	end
	
	buffManaLock()
	local fullHP=GetMaxHP(pl)
	local id=pl:GetIndex()
	for i=0,Party.High do
		if Party[i]:GetIndex()==id then
			local s, m= SplitSkill(Skillz.get(pl, 51))
			local share=s>0 and manaShieldShare(i, m) or 0
			if share>0 then
				local sp=getMaxMana(pl)
				--character sheet: the shield holds the mana you have now, not a full pool
				--(item tooltips and Retaliation keep the full pool)
				if statsMenu then
					sp=math.max(math.min(pl.SP, sp), 0)
				end
				local efficiency=round(manaShieldManaEfficiency(false, s)/MawLowPartyDivisor()*100)/100
				local absorb=share
				--Austerity Grandmaster takes lethal hits whole, so the whole shield counts
				if vars.AusterityMode and m>=4 then
					absorb=1
				end
				local shield=sp*efficiency
				if absorb<1 then
					shield=math.min(shield, fullHP*absorb/(1-absorb))
				end
				fullHP=fullHP+shield
			end
		end
	end
	--AC
	local lvl=MawReferenceLevel()
	local acReduction=1-calcMawDamage(pl,4,10000,false,lvl,true)/10000
	local chanceToGetHit=MawCore.Formulas.chanceToBeHit(pl:GetSpeed(), lvl)
	--dodging
	local speed=pl:GetSpeed()
	local dodging=0
	local Skill, Mas = SplitSkill(pl:GetSkill(const.Skills.Dodging))
	if Mas == 4 then
		dodging=Skill
	end
	--local speed=pl:GetSpeed()
	--local speedEffect=speed/10
	local dodgeChance=1/(1+dodging/128)
	if Game.CharacterPortraits[pl.Face].Race==const.Race.Dragon then
		dodgeChance = 1
	end
	local shieldedHP=fullHP
	local fullHP=fullHP/dodgeChance
	--resistances
	res={0,1,2,3,7,8,12}
	for v=1,7 do
		res[v]=1-calcMawDamage(pl,res[v],10000,false,lvl,true)/10000
	end
	
	--calculation
	local physShare=MawCore.Formulas.physicalVitalityShare
	local magicShare=(1-physShare)/8
	local magicTaken=(1-res[1])+(1-res[2])+(1-res[3])+(1-res[4])+(1-res[5])+(1-res[6])
	local reduction= ((1-acReduction)*physShare + magicTaken*magicShare
		+ (1-res[7])*magicShare*2)*chanceToGetHit
	
	vitality=round(fullHP/reduction)
	--share of an average hit that gets through, and of a hit of the type you resist worst
	local taken=reduction*dodgeChance
	local worst=1-acReduction
	for v=1,7 do
		worst=math.max(worst, 1-res[v])
	end
	worst=worst*chanceToGetHit*dodgeChance
	--Austerity sustained vitality, shown next to vitality on the character sheet: (HP + six
	--average Cure Diseases at the reference level) / damage taken / 3, so mitigation, which
	--every heal is multiplied by, counts for more than raw HP; vitality itself is unchanged
	local shown=vitality
	if vars.AusterityMode and getPlayerEstimatedCureDisease then
		shown=round((shieldedHP+6*getPlayerEstimatedCureDisease(lvl))/taken/3)
	end
	if statsMenu then
		DPS1=shortenNumber(DPS1, 3)
		DPS2=shortenNumber(DPS2, 3)
		DPS3=shortenNumber(DPS3, 3)
		vitality=shortenNumber(vitality, 3)
		shown=shortenNumber(shown, 3)
	end
	return DPS1, DPS2, DPS3, vitality, shown, taken, worst
end

--racial skills down below
function events.CalcStatBonusByItems(t)

	local Res = t.Stat
	if not (Res >= 10 and Res <= 15) then
		return
	end
	
	local Race = GetRace(t.Player, t.PlayerIndex)
	local lvl=t.Player.LevelBase
	if Race == 6 and (Res == 15 or Res == 14) then -- Lich's immunities
		t.Result = 65000
		t.Player.Resistances[6].Base = 65000
		t.Player.Resistances[7].Base = 65000
	
	elseif Race == 1 and Res == 14 then -- Vampire's mind immunity
		t.Result = 65000
		t.Player.Resistances[7].Base = 65000
	
	elseif (Race == 2 or Race == 7) and (Res == 10 or Res == 11 or Res == 12 or Res == 13) then -- elves
		t.Result = t.Result+25 + lvl
	
	elseif Race == 4 and (Res == 12 or Res == 13) then -- Troll's Water and Earth resistance.
		t.Result = t.Result + 25 + lvl
		
	elseif Race == 8 and (Res == 11 or Res == 13) then -- Goblins's Air and Earth resistance.
		t.Result = t.Result + 25 + lvl

	elseif Race == 9 and (Res == 13 or Res == 14) then -- Dwarf's Mind and Earth resistance.
		t.Result = t.Result + 25 + lvl
	elseif Race == 5 and Res == 10 then -- Dragon's bonus
		t.Result = t.Result + 100 + math.floor(lvl*2)

	end	
	
end

function events.PlayerAttacked(t)
	setUnarmedToZero=2
end

function events.GetSkill(t)
	if t.Skill==33 and setUnarmedToZero and setUnarmedToZero>0 then
		t.Result=0
		setUnarmedToZero=setUnarmedToZero-1
	end
end




function GetHealParams(id)
	local base, scaling = healingSpells[id].Base[1], healingSpells[id].Scaling[1]
	
	-- Collect actual levels for each mastery
	local masteryLevels = {{}, {}, {}, {}}
	for j=1,1000 do
		local mastery = masteryPerLevel(j)
		table.insert(masteryLevels[mastery], j)
	end
	
	local averageRatios = {}
	for i=1,4 do
		local totalRatio = 0
		local count = 0
		local levelList = masteryLevels[i]
		
		-- If mastery has 50+ levels, print averages for every 50 levels
		if #levelList >= 50 then
			local segmentCount = math.floor(#levelList / 50)
			for segment = 1, segmentCount do
				local segmentStart = (segment - 1) * 50 + 1
				local segmentEnd = math.min(segment * 50, #levelList)
				local segmentTotal = 0
				local segmentSize = segmentEnd - segmentStart + 1
				
				for idx = segmentStart, segmentEnd do
					local k = levelList[idx]
					local base, scaling = healingSpells[id].Base[masteryPerLevel(k)], healingSpells[id].Scaling[masteryPerLevel(k)]
					local heal = getBodyHealing(k, id, masteryPerLevel(k))
					local health = getPlayerExtimatedHealth(k)
					local rateo = round(heal/health*100)/100
					segmentTotal = segmentTotal + rateo
				end
				
				if segmentSize > 0 then
					local segmentAverage = round(segmentTotal / segmentSize * 100) / 100
					local actualStartLevel = levelList[segmentStart]
					local actualEndLevel = levelList[segmentEnd]
					print("Mastery " .. i .. " levels " .. actualStartLevel .. "-" .. actualEndLevel .. ": " .. segmentAverage)
				end
			end
		end	
		
		-- Calculate overall average for the mastery
		for _, k in ipairs(levelList) do
			local base, scaling = healingSpells[id].Base[masteryPerLevel(k)], healingSpells[id].Scaling[masteryPerLevel(k)]
			local heal=getBodyHealing(k, id, masteryPerLevel(k))
			local health=getPlayerExtimatedHealth(k)
			local rateo=round(heal/health*100)/100
			totalRatio = totalRatio + rateo
			count = count + 1
		end
		if count > 0 then
			averageRatios[i] = round(totalRatio / count*100)/100
		else
			averageRatios[i] = 0
		end
		print(averageRatios[i])
	end

	return base, scaling
end

function masteryForSkill(S)
	local th = masteryThresholds()
	local m = 1
	for i = 4, 1, -1 do
	  if S >= th[i] then m = i; break end
	end
	return m
end

function masteryPerLevel(lvl)
	return masteryForSkill(estimateSkill(lvl))
end

--A mastery bonus phases in instead of jumping. The value a rank grants ramps
--from that rank's skill threshold to the next rank's (GM has no next rank, so
--it ramps to 1.4x its own: skill 10->14, or 50->70 in madness). Training a
--mastery is then a gradual gain rather than a step.
--tbl is any mastery-indexed table (armsmasterSkill.Damage, skillRecovery[x], ...)
function GetGradualMasteryValue(tbl, s, m)
	m = math.max(m or 0, 0)
	if m < 1 then
		return tbl[0] or 0
	end
	local th = masteryThresholds()
	local i = math.min(m, #th)
	local from = th[i]
	local to = th[i+1] or from*1.4
	local prev = tbl[m-1] or 0
	local cur = tbl[m] or prev
	if to <= from then
		return cur
	end
	return prev + (cur-prev)*math.min(math.max((s-from)/(to-from), 0), 1)
end

function masteryThresholds()
	if vars.madnessMode then
	  return {0, 10, 24, 40}
	elseif vars.insanityMode then
	  return {0, 8, 16, 25}
	else
	  return {0, 4, 7, 10}
	end
end

function GetDifficulty()
	local difficulty=3 --baseline
	local bolster=Game.BolsterAmount or 100
	if vars.madnessMode then
		difficulty=9
	elseif vars.insanityMode then
		difficulty=8
	elseif vars.Mode==2 then
		difficulty=7
	elseif bolster>=300 then
		difficulty=6
	elseif bolster>=200 then
		difficulty=5
	elseif bolster>=150 then
		difficulty=4
	elseif bolster>=100 then
		difficulty=3
	elseif bolster>=70 then
		difficulty=2
	else
		difficulty=1
	end
	return difficulty
end

--Tick handlers above run as MawCore scheduler tasks (ms; 0=frame, -1=poke only)
function events.GameInitialized2()
	local every=MawCore.Scheduler.every
	every("stats/label-watch", 0, mawTick_LabelWatch)
	every("stats/pool-labels", 250, mawTick_PoolLabels)
	every("stats/power-labels", 250, mawTick_PowerLabels)
end
