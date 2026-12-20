--monster tooltips
local spellToDamageKind={
	[1]=0,
	[2]=1,
	[3]=2,
	[4]=3,
	[5]=6,
	[6]=7,
	[7]=8,
	[8]=9,
	[9]=10,
	[0]=12,
}

function events.BuildMonsterInformationBox(t)
	lastMonsterNumber=lastMonsterNumber or Map.Monsters.High
	if lastMonsterNumber~=Map.Monsters.High then
		lastMonsterNumber=Map.Monsters.High
		recalculateMawMonster()
	end
	local detectLife=Party.SpellBuffs[const.PartyBuff.DetectLife].ExpireTime>Game.Time
	if t.Tooltip and (detectLife or t.IdentifiedHitPoints) then
		MawCore.Engine.drawDetectLifeLine(t.Tooltip, shortenNumber(round(MawCore.MonsterHP.current(t.Monster)), 3, true))
	end
	--mon = t.Monster
	local id=Mouse:GetTarget().Index
	if id>Map.Monsters.High then return end
	local mon=Map.Monsters[id]
	--real HP for monsters over the engine cap (MawCore.MonsterHP ledger)
	if t.IdentifiedHitPoints and MawCore and MawCore.MonsterHP then
		local cur=MawCore.MonsterHP.max(mon)
		if cur~=mon.HP then
			t.HitPoints.Text="Hit Points \t100" .. shortenNumber(round(cur), 3, true)
		end
	end
	--show level Below HP
	mapvars.uniqueMonsterLevel=mapvars.uniqueMonsterLevel or {}
	local lvl=getMonsterLevel(mon)
	if t.IdentifiedHitPoints then
		t.ArmorClass.Text=string.format("Level:          " .. lvl .. "\n" .. t.ArmorClass.Text)
	end
	--difficulty multiplier
	local affixMult=1
	if getMapAffixPower(1) then
		affixMult=1+getMapAffixPower(1)/100
	end
	local damage=getMonsterDamage(mon, nil, mon.Attack1.Type)*affixMult
	
	--some statistics here, calculate the standard deviation of dices to get the range of which 95% will fall into
	mean=damage
	range=((damage*1.25-damage*0.75)^2/12/2)^0.5*1.96
	lowerLimit=round(math.max(mean-range, damage*0.75))
	upperLimit=round(math.min(mean+range, damage*1.25))
	
	text=string.format(table.find(const.Damage,mon.Attack1.Type))
	if not baseDamageValue and Game.CurrentPlayer>=0 then
		lowerLimit=round(calcMawDamage(Party[Game.CurrentPlayer],mon.Attack1.Type,lowerLimit,false,lvl))
		upperLimit=round(calcMawDamage(Party[Game.CurrentPlayer],mon.Attack1.Type,upperLimit,false,lvl))
	end
	lowerLimit=shortenNumber(lowerLimit, 3, true)
	upperLimit=shortenNumber(upperLimit, 3, true)
	if t.IdentifiedDamage or t.IdentifiedAttack then
		t.Damage.Text=string.format("Attack 00000	050" .. lowerLimit .. "-" .. upperLimit .. " " .. text)
		if mon.Attack2Chance>0 and Game.CurrentPlayer>=0 then
			damage=getMonsterDamage(mon, nil, mon.Attack2.Type)*affixMult
			mean=damage
			range=((damage*1.25-damage*0.75)^2*2/12)^0.5*1.96
			lowerLimit=round(math.max(mean-range, damage*0.75))
			upperLimit=round(math.min(mean+range, damage*1.25))
			
			text=string.format(table.find(const.Damage,mon.Attack1.Type))
			if not baseDamageValue and Game.CurrentPlayer>=0 then
				lowerLimit=round(calcMawDamage(Party[Game.CurrentPlayer],mon.Attack2.Type,lowerLimit,false,lvl))
				upperLimit=round(calcMawDamage(Party[Game.CurrentPlayer],mon.Attack2.Type,upperLimit,false,lvl))
			end
			text=string.format(table.find(const.Damage,mon.Attack2.Type))
			lowerLimit=shortenNumber(lowerLimit, 3, true)
			upperLimit=shortenNumber(upperLimit, 3, true)
			t.Damage.Text=string.format(t.Damage.Text .. "\n" .. lowerLimit .. "-" .. upperLimit .. " " .. text)
		end
		--spell
		if mon.SpellChance>0 and mon.Spell>0 then
			spellId=mon.Spell
			spell=Game.Spells[spellId]
			--the spell's own name, not a Weapon Mastery ability shown in its slot
			local school=MawCore and MawCore.MeleeSchool
			name=school and school.realName and school.realName(spellId) or Game.SpellsTxt[spellId].Name
			skill=SplitSkill(mon.SpellSkill)
			--damageType
			damageType=spellToDamageKind[math.ceil(mon.Spell/11)]
			if not damageType then
				damageType=12
			end
			--get damage multiplier
			damage=getMonsterDamage(mon, nil, damageType)*affixMult
			--Austerity area and spray spells: their own multiplier, and the selected
			--character's Perception when the tooltip shows damage taken
			local aoeBase=MawCore.Formulas.austerity() and MawCore.Formulas.austerityAoeSpellMult(spellId)
			if aoeBase then
				damage=damage*aoeBase
				if not baseDamageValue and Game.CurrentPlayer>=0 then
					damage=damage*MawCore.Formulas.perceptionAoeMult(Party[Game.CurrentPlayer])
				end
			elseif monsterSpellMultiplierList[spellId] then
				damage=damage*monsterSpellMultiplierList[spellId]
			end
			--calculate
			mean=damage
			range=((damage*1.25-damage*0.75)^2/2/12)^0.5*1.96
			lowerLimit=round(math.max(mean-range, damage*0.75))
			upperLimit=round(math.min(mean+range, damage*1.25))
			if not baseDamageValue and Game.CurrentPlayer>=0 then
				lowerLimit=round(calcMawDamage(Party[Game.CurrentPlayer],damageType,lowerLimit,false,lvl))
				upperLimit=round(calcMawDamage(Party[Game.CurrentPlayer],damageType,upperLimit,false,lvl))
			end
			lowerLimit=shortenNumber(lowerLimit, 3, true)
			upperLimit=shortenNumber(upperLimit, 3, true)
			t.SpellFirst.Text=string.format("Spell00000	040" .. name .. " " .. lowerLimit .. "-" .. upperLimit)
		end
	end
	if t.IdentifiedHitPoints then
		if mon.Resistances[0]>=1000 then
			local res=mon.Resistances
			if t.IdentifiedResistances then
				t.Resistances[1].Text=string.format("Fire\01200000	070" .. res[0]%1000)
				if resistanceRework then
					t.Resistances[2].Text=string.format("Elec\01200000	070" .. res[1])
					t.Resistances[3].Text=string.format("Cold\01200000	070" .. res[2])
					t.Resistances[4].Text=string.format("Poison\01200000	070" .. res[10])
					t.Resistances[5].Text=t.Resistances[10].Text
					local magicRes=(res[3]+res[6]+res[7]+res[8]+res[9])/5
					t.Resistances[4].Text=string.format("Magic\01200000	070" .. magicRes)
					for i=6,10 do
						t.Resistances[i].Text=""
					end
				end
			end
			hp=t.Monster.FullHP*2^math.floor(res[0]/1000)
			hp=shortenNumber(hp, 4)
			t.HitPoints.Text=string.format("02016Hit Points0000000000	100" .. hp)
		end
	end
	--show effects
	if t.IdentifiedDamage or t.IdentifiedAttack then
		if effectNames[mon.Bonus] then
			t.EffectsHeader.Text=t.EffectsHeader.Text .. string.format("\n\n\t15 ") .. effectNames[mon.Bonus]
		end
		local partyLvl=getTotalLevel()
		local experience=mon.Experience/expShareCount(Party.count)
		local id=Game.CurrentPlayer
		if id<0 or id>Party.High then
			id=0
		end
		local pl=Party[id]
		local playerLevel=math.min(calcLevel(pl.Experience),partyLvl) 
		local healthRateo=MawExpLevelFactor(getMonsterHealth(mon, nil, true)/getMonsterHealth(false,playerLevel), playerLevel)
					
		local experienceAwarded=experience*healthRateo
		local lvl=pl.LevelBase
		experienceAwarded=round(math.min((lvl+1)*1000, experienceAwarded))
		t.EffectsHeader.Text=t.EffectsHeader.Text .. "\n\nExperience: " .. experienceAwarded
		
		-- Display active debuffs
		local debuffNames = {
			[const.MonsterBuff.Slow] = "Slow",
			[const.MonsterBuff.Charm] = "Charm",
			[const.MonsterBuff.Berserk] = "Berserk",
			[const.MonsterBuff.Fear] = "Fear",
			[const.MonsterBuff.Enslave] = "Enslave",
			[const.MonsterBuff.Paralyze] = "Paralyze",
			[const.MonsterBuff.ShrinkingRay] = "Shrinking",
			[const.MonsterBuff.ArmorHalved] = "Armor Halved",
			[const.MonsterBuff.DamageHalved] = "Damage Halved",
			[const.MonsterBuff.MeleeOnly] = "Melee Only",
		}
		local activeDebuffs = ""
		for buffId, buffName in pairs(debuffNames) do
			local buff = mon.SpellBuffs[buffId]
			if buff.ExpireTime > Game.Time then
				local remaining = math.ceil((buff.ExpireTime - Game.Time) / const.Minute * 2)
				activeDebuffs = activeDebuffs .. "\n" .. buffName .. ": " .. remaining .. "s"
			end
		end
		local monIndex = mon:GetIndex()
		local spearStack = mapvars.spearDamageIncrease and mapvars.spearDamageIncrease[monIndex] or 0
		if spearStack > 0 then
			activeDebuffs = activeDebuffs .. "\nPhysical damage taken: +" .. round(spearStack) .. "%"
		end
		local legendaryStack = mapvars.legendaryDamageTaken and mapvars.legendaryDamageTaken[monIndex] or 0
		if legendaryStack > 0 then
			activeDebuffs = activeDebuffs .. "\nAll damage taken: +" .. string.format("%.1f", legendaryStack) .. "%"
		end
		if activeDebuffs ~= "" then
			t.EffectsHeader.Text = t.EffectsHeader.Text .. "\n\n" .. StrColor(255,200,0, "Debuffs:" .. activeDebuffs)
		end
	end
end
