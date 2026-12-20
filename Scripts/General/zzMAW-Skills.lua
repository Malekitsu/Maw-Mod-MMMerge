local function UncapSkills(char)
	for _,skill in pairs(const.Skills) do
		local value = char.Skills[skill]
		
		if value > 0x100 then
			char.Skills[skill] = value - 0x100 + 0x1000
		elseif value > 0x80 then
			char.Skills[skill] = value - 0x80 + 0x800
		elseif value > 0x40 then
			char.Skills[skill] = value - 0x40 + 0x400
		end
	end
end

function events.LoadMap(wasInGame)
	if not vars.UncappedSkills then
		vars.UncappedSkills = 1
		for i=0,Party.PlayersArray.High do
			UncapSkills(Party.PlayersArray[i])
		end
	end
end
--a spellstrike character can ask auto-mastery to hold back masteries that raise its
--divisor (H on the Stats or Skills page, Spellstrike.lua); a trainer still sells them
function MawHoldsBackMastery(pl, skill, mastery)
    local ss=MawCore and MawCore.Spellstrike
    return ss~=nil and ss.holdsMasteries(pl) and ss.raisesDivisor(pl, skill, mastery)
end

--Austerity: raising a skill past 3/6/9 grants the next mastery the class allows.
--Every other skill already at that mastery or higher raises the requirement, rounded up:
--Expert needs rank 4 + 0.5 per skill at Expert or higher, Master 7 + 1.5 per skill at
--Master or higher, Grandmaster 10 + 3 per Grandmaster (with 10 Grandmasters: Expert 9,
--Master 22, GM 40). The steps are masteryStackStep below.
--Only the skill being raised is checked against it. Every skill counts, utility ones
--included, except Identify Monster (Austerity gives everyone GM10 in it). Masteries
--already held are never taken away. Trainers are not affected.
local masteryRequirement={3,6,9}
local masteryStackStep={0.5,1.5,3}	--Expert, Master, Grandmaster; the total is rounded up
local SKILL_IDS=128

--skills other than `self` (and Identify Monster) already at mastery `target` or higher
local function stackedMasteryHeld(pl, target, self)
	local held=0
	for id=0,SKILL_IDS-1 do
		if id~=self and id~=const.Skills.IdentifyMonster then
			local v=Skillz.get(pl,id)
			if v and v>0 then
				local s,m=SplitSkill(v)
				if m>=target then
					held=held+1
				end
			end
		end
	end
	return held
end

--true if a skill at `rank` (the skill `self`, left out of the count) can reach mastery
--`target`: rank >= base + 1 + step per other skill already at `target` or higher (rounded up)
function MawStackedMasteryAllows(pl, target, rank, self)
	local base=masteryRequirement[target-1]
	if not base then
		return true
	end
	return rank>=base+1+math.ceil(stackedMasteryHeld(pl, target, self)*masteryStackStep[target-1])
end

--the rank a skill not yet at each mastery needs now (Expert, Master, Grandmaster = 2, 3, 4)
--and how many skills already hold it; shown on the Skill Points description
function MawStackedMasteryNeeds(pl)
	local needs={}
	for target=2,4 do
		local held=stackedMasteryHeld(pl, target)
		needs[target]={rank=masteryRequirement[target-1]+1+math.ceil(held*masteryStackStep[target-1]), held=held}
	end
	return needs
end

local function canAutoMaster(pl, skill, rank, m)
	return masteryRequirement[m] and rank>masteryRequirement[m] and Skillz.MasteryLimit(pl,skill)>m
		and not MawHoldsBackMastery(pl, skill, m+1)
		and MawStackedMasteryAllows(pl, m+1, rank, skill)
end

--a skill held back (class limit, spellstrike hold-back, the count rule) may be several
--masteries behind, so after a raise every skill is checked again, highest rank first
local function recheckAutoMasteries(index)
	local pl=Party[index]
	if not pl or not vars.AusterityMode then
		return
	end
	local granted=true
	while granted do
		granted=false
		local list={}
		for id=0,SKILL_IDS-1 do
			local v=Skillz.get(pl,id)
			if v and v>0 then
				local s,m=SplitSkill(v)
				list[#list+1]={id=id, s=s, m=m}
			end
		end
		table.sort(list, function(a, b) return a.s>b.s end)
		for _, e in ipairs(list) do
			if canAutoMaster(pl, e.id, e.s, e.m) then
				Skillz.set(pl,e.id,JoinSkill(e.s, e.m+1))
				granted=true
			end
		end
	end
end

function events.Action(t)
    if t.Action==121 and vars.AusterityMode then
        local skill=t.Param
        local index=Game.CurrentPlayer
        local pl=Party[index]
        local s,m=SplitSkill(Skillz.get(pl,skill))
        local currentSkill=s
        if pl.SkillPoints>s then
            currentSkill=currentSkill+1
        end
        if canAutoMaster(pl, skill, currentSkill, m) then
            Skillz.set(pl,skill,JoinSkill(s, m+1))
        end
        RunNextTick(function()
            recheckAutoMasteries(index)
        end)
    end
end


-- weapon base recovery bonuses
baseRecovery =
{
	[const.Skills.Bow] = 100,
	[const.Skills.Blaster] = 40,
	[const.Skills.Staff] = 120,
	[const.Skills.Axe] = 140,
	[const.Skills.Sword] = 80,
	[const.Skills.Spear] = 120,
	[const.Skills.Mace] = 100,
	[const.Skills.Dagger] = 60,
}

weaponImpair =
{
	[const.Skills.Leather]	= {[0]=10, 10, 0, 0, 0,},
	[const.Skills.Chain]	= {[0]=20, 20, 10, 0, 0,},
	[const.Skills.Plate]	= {[0]=20, 20, 10, 10, 0,},
	[const.Skills.Shield]	= {[0]=10, 10, 0, 0, 0,},
}

skillAttack =
{
	[const.Skills.Staff]	= {[0]=0, 1, 2, 3, 4,},
	[const.Skills.Sword]	= {[0]=0, 1, 2, 3, 4,},
	[const.Skills.Dagger]	= {[0]=0, 1, 2, 3, 4,},
	[const.Skills.Axe]		= {[0]=0, 1, 2, 3, 4,},
	[const.Skills.Spear]	= {[0]=0, 2, 4, 6, 8,},
	[const.Skills.Bow]		= {[0]=0, 1, 2, 3, 4,},
	[const.Skills.Mace]		= {[0]=0, 1, 2, 3, 4,},
	[const.Skills.Blaster]	= {[0]=0, 1, 2, 3, 4,},
	[const.Skills.Unarmed]	= {[0]=0, 2, 2, 3, 3,},
}
-- weapon skill recovery bonuses (by rank)

skillRecovery =
{
	[const.Skills.Staff]	= {[0]=0, 0, 0, 0, 0,},
	[const.Skills.Sword]	= {[0]=0, 0, 1, 1, 2,},
	[const.Skills.Dagger]	= {[0]=0, 0, 0, 0, 1,},
	[const.Skills.Axe]		= {[0]=0, 0, 1, 1, 1,},
	[const.Skills.Spear]	= {[0]=0, 0, 0, 0, 0,},
	[const.Skills.Bow]		= {[0]=0, 0, 1, 1, 2,},
	[const.Skills.Mace]		= {[0]=0, 0, 0, 0, 0,},
	[const.Skills.Blaster]	= {[0]=0, 0, 0, 0, 0,},
	[const.Skills.Unarmed]	= {[0]=0, 0, 1, 1, 2,},
}

skillDamage =
{
	[const.Skills.Staff]	= 4,
	[const.Skills.Sword]	= 4,
	[const.Skills.Dagger]	= 4,
	[const.Skills.Axe]		= 4,
	[const.Skills.Spear]	= 4,
	[const.Skills.Bow]		= 4,
	[const.Skills.Mace]		= 4,
	[const.Skills.Blaster]	= 4,
	[const.Skills.Unarmed]	= 4,
}
-- weapon skill AC bonuses (by rank)

skillAC =
{
	[const.Skills.Staff]	= {[0]=0, 0, 2, 3, 4,},
	[const.Skills.Sword]	= {[0]=0, 0, 0, 1, 2,},
	[const.Skills.Dagger]	= {[0]=0, 0, 0, 0, 0,},
	[const.Skills.Axe]		= {[0]=0, 0, 0, 0, 0,},
	[const.Skills.Spear]	= {[0]=0, 0, 4, 6, 8,},
	[const.Skills.Bow]		= {[0]=0, 0, 0, 0, 0,},
	[const.Skills.Mace]		= {[0]=0, 0, 0, 0, 0,},
	[const.Skills.Blaster]	= {[0]=0, 0, 0, 0, 0,},
	[const.Skills.Unarmed]	= {[0]=0, 0, 0, 0, 0,},
	
	--[const.Skills.Shield]	= {[0]=0, 1, 2, 2, 3,},
	--[const.Skills.Leather]	= {[0]=0, 1, 1, 2, 2,},
	--[const.Skills.Chain]	= {[0]=0, 1, 2, 3, 3,},
	--[const.Skills.Plate]	= {[0]=0, 2, 2, 3, 4,},
	[const.Skills.Dodging]	= {[0]=0, 6, 8, 10, 10,},
}
-- bodybuilding % bonus HP per skill point (by rank)
bodybuildingHP = {[0]=0, 0.5, 1, 1.5, 2,}

skillResistance =
{
	[const.Skills.Staff]	= {[0]=0, 0, 2, 3, 4},
	[const.Skills.Sword]	= {[0]=0, 0, 0, 0, 0},
	[const.Skills.Dagger]	= {[0]=0, 0, 0, 0, 0},
	[const.Skills.Axe]		= {[0]=0, 0, 0, 0, 0},
	[const.Skills.Spear]	= {[0]=0, 0, 0, 0, 0},
	[const.Skills.Bow]		= {[0]=0, 0, 0, 0, 0},
	[const.Skills.Mace]		= {[0]=0, 0, 0, 0, 0},
	[const.Skills.Blaster]	= {[0]=0, 0, 0, 0, 0},
	[const.Skills.Unarmed]	= {[0]=0, 0, 0, 0, 0,},
	
	--[const.Skills.Leather]	= {[0]=0, 1, 2, 3, 4,},
	--[const.Skills.Chain]	= {[0]=0, 1, 2, 2, 3,},
	--[const.Skills.Plate]	= {[0]=0, 1, 1, 2, 2,},
	--[const.Skills.Shield]	= {[0]=0, 1, 2, 3, 4,},
	[const.Skills.Dodging]	= {[0]=0, 0, 0, 0, 0,},
}
skillItemAC={
	[const.Skills.Leather]	= {[0]=0, 3, 4, 5, 6,},
	[const.Skills.Chain]	= {[0]=0, 3, 4, 5, 6,},
	[const.Skills.Plate]	= {[0]=0, 3, 4, 5, 6,},
	[const.Skills.Shield]	= {[0]=0, 4, 6, 8, 10,},
	[const.Skills.Dodging]	= {[0]=0, 5, 5, 10, 10,},
}
skillItemRes={
	[const.Skills.Leather]	= {[0]=0, 2, 3, 4, 5,},
	[const.Skills.Chain]	= {[0]=0, 1, 2, 3, 4,},
	[const.Skills.Plate]	= {[0]=0, 0, 1, 2, 3,},
	[const.Skills.Shield]	= {[0]=0, 4, 6, 8, 10,},
	[const.Skills.Dodging]	= {[0]=0, 0, 5, 5, 10,},
}
	

twoHandedWeaponDamageBonusByMastery = {
	[0]=0, 
	[const.Novice] = 1, 
	[const.Expert] = 2, 
	[const.Master] = 3, 
	[const.GM] = 4 
}

armsmasterSkill={
	["Damage"]={2,3,3,4,5,[0]=0},
	["Speed"]={0,0,1,1,1,[0]=0},
	["Attack"]={1,1,1,1,1,[0]=0},
}

dkDamageSkill={1.5,2,2.5,3,[0]=0}
assassinationDamageSkill={4,6,9,12,[0]=0}

function MawArmsmasterApplies(pl)
	local main=pl:GetActiveItem(1)
	return main~=nil and main:T().Skill~=const.Skills.Staff
end

skillCap={
	[const.Skills.Alchemy]=60,
	[50]=30,	--Cover: the chance is 10% +1% per point, so it tops out at 40%
	[51]=40,	--Mana Shield: its mana efficiency stops growing there anyway
	[53]=50,	--Retaliation
}

--the cap that applies now: Austerity has no Mana Shield cap (efficiency keeps growing, 1 + 0.1 per rank)
function skillCapFor(skill)
	if skill==51 and vars and vars.AusterityMode then
		return nil
	end
	return skillCap[skill]
end

skillEffectCap={
	buff=50,	--caster skill a buff counts, whatever the school (getBuffSkill)
	dayBuff=75,	--Day of the Gods, Day of Protection, Hour of Power
}

skillCapExtra={}

skillMasteryLadder={
	[50]={normal={6,12,20}, insanity={8,20,30}},	--Cover
	[51]={normal={6,12,20}, insanity={8,20,32}},	--Mana Shield
	[52]={normal={6,12,20}},						--Enlightenment
	[53]={normal={10,24,40}},						--Retaliation
}

skillTrainHook={}

skillTrainHook[50]=function(pl, s)
	local cap=skillCap[50]
	if s<cap-1 or (s==cap-1 and pl.SkillPoints<=s) then
		return
	end
	if SplitSkill(Skillz.get(pl, 53))~=0 then
		return
	end
	Skillz.set(pl, 53, 1)
	Game.ShowStatusText("YOU LEARNED RETALIATION!!")
	return true
end

function events.GameInitialized2()
	function events.GetSkill(t)
		local cap=skillCapFor(t.Skill)
		if not cap then
			return
		end
		local s,m=SplitSkill(t.Result)
		if s>cap*2 then
			t.Result=JoinSkill(cap*2, m)
		end
		local extra=skillCapExtra[t.Skill]
		if extra then
			t.Result=t.Result+extra(t.PlayerIndex)
		end
	end
end

local learningRequirementsNormal={0,4,7,10}
local learningRequirements={0,6,12,20}
local learningRequirementsInsanity={0,8,16,25}
local learningRequirementsMadness={0,10,24,40}
local horizontalSkills={0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,27,28,30,32,33,35,38}

function GetLearningRequirements(skill)
	if skill and not table.find(horizontalSkills, skill) then
		return learningRequirementsNormal
	end
	if vars.madnessMode then
		return learningRequirementsMadness
	elseif vars.insanityMode then
		return learningRequirementsInsanity
	elseif vars.Mode==2 or not Game.freeProgression then
		return learningRequirements
	end
	return learningRequirementsNormal
end

--------------------------------------
--THE SKILL "+" BUTTON (action 121)
--------------------------------------
local function refundSharedCost(pl, skill)
	--Austerity Shamans pay full price for their magic schools (their school bonuses
	--already reward specializing; Formulas.shamanAusterity)
	if vars.AusterityMode and table.find(shamanClass, pl.Class) and skill>=12 and skill<=22 then
		return
	end
	local shared=sharedSkills
	if table.find(shamanClass, pl.Class) or table.find(seraphClass, pl.Class)
			or table.find(dkClass, pl.Class) or table.find(assassinClass, pl.Class) then
		shared={12,13,14,15,16,17,18,19,20,21,22}
	end
	if not table.find(shared, skill) then
		return
	end
	local currentCost=SplitSkill(pl.Skills[skill])+1
	if currentCost>1000 then
		return
	end
	local n=1
	for i=1,#shared do
		local s=SplitSkill(pl.Skills[shared[i]])
		if s>=currentCost then
			n=n+1
		end
	end
	local actualCost=math.ceil(currentCost/n)
	if pl.SkillPoints>=actualCost then
		pl.SkillPoints=pl.SkillPoints+currentCost-actualCost
	end
end

local function restoreMasteries(pl, skill)
	if skill>39 then	-- to do it better later
		return
	end
	if vars.AusterityMode then	--Austerity: auto-mastery gives masteries back as skills are raised
		return
	end
	local currentCost=SplitSkill(pl.Skills[skill])+1
	local n=1
	if skill>=12 and skill<=23 then
		for i=1,11 do
			local s=SplitSkill(pl.Skills[11+i])
			if s>=currentCost then
				n=n+1
			end
		end
	end
	if pl.SkillPoints<math.ceil(currentCost/n) then
		return
	end
	local id=pl:GetIndex()
	local s,m=SplitSkill(pl.Skills[skill])
	local requirements=GetLearningRequirements(skill)
	if table.find(horizontalSkills, skill) and vars.storedMasteries and vars.storedMasteries[id]
			and vars.storedMasteries[id][skill] then
		while m<4 and vars.storedMasteries[id][skill]>m
				and s+1>=requirements[m+1] do
			pl.Skills[skill]=JoinSkill(s,m+1)
			m=m+1
		end
	end
	if vars.oldPlayerMasteries and vars.oldPlayerMasteries[id]
			and m<4 and vars.oldPlayerMasteries[id][skill]>m then
		if s+1>=requirements[m+1] then
			pl.Skills[skill]=JoinSkill(s,m+1)
		end
	end
end

local function applyCap(pl, t)
	local cap=skillCapFor(t.Param)
	if not cap then
		return
	end
	local s,m=SplitSkill(Skillz.get(pl, t.Param))
	local hook=skillTrainHook[t.Param]
	local swallow=hook and hook(pl, s, m, cap)
	if s<cap then
		return
	end
	t.Handled=true
	while s>cap do
		pl.SkillPoints=pl.SkillPoints+s
		s=s-1
	end
	Skillz.set(pl, t.Param, JoinSkill(s, m))
	if not swallow then
		Game.ShowStatusText("This skill has reached its limit (" .. cap .. ")")
	end
end

local function autoLearnMastery(pl, skill)
	local ladder=skillMasteryLadder[skill]
	if not ladder then
		return
	end
	local req=(vars.insanityMode and ladder.insanity) or ladder.normal
	local s,m=SplitSkill(Skillz.get(pl, skill))
	if not req[m] or Skillz.MasteryLimit(pl, skill)<=m then
		return
	end
	if s>=req[m] or (pl.SkillPoints>s and s+1>=req[m]) then
		Skillz.set(pl, skill, JoinSkill(s, m+1))
	end
end

local function armsmasterSupreme(pl, id, skill)
	if skill~=35 or pl.Class<16 or pl.Class>19 then
		return
	end
	local s=SplitSkill(pl.Skills[35])
	if pl.SkillPoints>s and s+1==GetArmsmasterSupremeRequirement() then
		Game.ShowStatusText("SUPREME UNLOCKED!!!")
		evt[id].Add("HP", 0) --graphic
	end
end

function events.Action(t)
	if t.Action~=121 then
		return
	end
	local id=Game.CurrentPlayer
	if id<0 or id>Party.High then
		return
	end
	local pl=Party[id]
	vars.checkSoloMastery=true --makes skills to be automatically learned if solo

	refundSharedCost(pl, t.Param)
	restoreMasteries(pl, t.Param)
	applyCap(pl, t)
	autoLearnMastery(pl, t.Param)
	armsmasterSupreme(pl, id, t.Param)
end

		--[[  skill share system, disabled, fix at the bottom
		if table.find(partySharedSkills,t.Param) then
			maxS=0
			maxM=0
			increased=-1
			for i=0,Party.High do
				skill=partySharedSkills[table.find(partySharedSkills,t.Param)]
				s,m=SplitSkill(Party[i].Skills[skill])
				if Game.CurrentPlayer==i then
					if Party[i].SkillPoints>s and (s<10 or m~=4) then
						s=s+1
						increased=i
					end
				end
				if s>maxS then
					maxS=s
				end
				if m>maxM then
					maxM=m
				end
			end
			for i=0,Party.High do
				if increased==i then
					Party[i].Skills[skill]=JoinSkill(maxS-1,maxM)
				else
					Party[i].Skills[skill]=JoinSkill(maxS,maxM)
				end
			end
			if maxS>=10 and maxM==4 then
				t.Handled=true
				Game.ShowStatusText("This skill is already as good as it will ever get")
			end
		end
		]]

--all stats bonus are calculated in Maw Items, as this function only changes hp,sp,ac,attack and damage
function events.CalcStatBonusBySkills(t)
	t.Result=0
end

--speed stat -> recovery bonus in percentage points; the estimator feeds it a
--modeled speed, so the curve stays in one place
SPELL_HASTE_DIVISOR = 20

function GetSpeedBonusFromStat(speed, level)
	local speedEffect=0
	if speed<=21 then
		speedEffect=(speed-13)/4
	else
		speedEffect=math.floor(speed/10)
	end
	return speedEffect
end

function GetSpeedBonus(pl)
	return GetSpeedBonusFromStat(pl:GetSpeed(), pl.LevelBase)
end

ITEM_RECOVERY_LEVEL_CAP = 600
function getItemRecovery(it, playerLevel, skill)
	skill=skill or GetItemSkill(it)
	local baseSpeed=100
	if baseRecovery[skill] then
		local itemLevel=math.min(MawCore.ItemLevel.OfItem(it), ITEM_RECOVERY_LEVEL_CAP)
		baseSpeed=baseRecovery[skill] * (0.75+itemLevel/500)
		baseSpeed=round(baseSpeed/10)*10
	end
	if it:T().EquipStat==1 then
		baseSpeed=round(baseSpeed*1.25/10)*10
	end
	return baseSpeed
end

function events.GetAttackDelay(t)
	t.Result=100
	baseSpeed=0
	bonusSpeed=0
	count=0
	currentSpeed=0
	local swiftnessMultiplier=1
	damageMultiplier=damageMultiplier or {}
	damageMultiplier[t.PlayerIndex]=damageMultiplier[t.PlayerIndex] or {}
	
	if t.Ranged then
		local it=t.Player:GetActiveItem(2)
		if it then
			local skill=it:T().Skill
			if baseRecovery[skill] then
				baseSpeed=getItemRecovery(it, t.Player.LevelBase)
			end
			local s,m = SplitSkill(t.Player:GetSkill(skill))
			if skillRecovery[skill] and skillRecovery[skill][m] then
				local row=skillRecovery[skill]
				--Austerity bow: its own recovery row (Formulas.austerityBowRecovery)
				if skill==const.Skills.Bow and vars.AusterityMode then
					row=MawCore.Formulas.austerityBowRecovery
				end
				bonusSpeed=row[m]*s
			end
			if it.Bonus2==41 or it.Bonus2==59 then
				swiftnessMultiplier=swiftnessMultiplier+0.3
			end
		end
	else
		local speed={}
		--a weapon skill pays its recovery bonus once, not once per hand
		local speedSkillPaid={}
		for i=0,1 do
			local it=t.Player:GetActiveItem(i)
			if it then
				local skill=it:T().Skill
				if skill==7 then
					t.Result=40
					damageMultiplier[t.PlayerIndex]["Melee"]=0.4
					return
				end
				if skill<8 then
					skill=GetWeaponSkillFor(t.Player, it)
					speed[i]=getItemRecovery(it, t.Player.LevelBase, skill)
					local s,m = SplitSkill(t.Player:GetSkill(skill))
					if skillRecovery[skill] and skillRecovery[skill][m] and not speedSkillPaid[skill] then
						if not (table.find(twoHandedAxes, it.Number) or table.find(halberdItems, it.Number)) or i~=0 then
							bonusSpeed=bonusSpeed+skillRecovery[skill][m]*s
							speedSkillPaid[skill]=true
						end
					end
					if it.Bonus2==41 or it.Bonus2==59 then
						local equipStat=GetItemEquipStat(it)
						if equipStat==1 then
							swiftnessMultiplier=swiftnessMultiplier+0.3
						else
							swiftnessMultiplier=swiftnessMultiplier+0.15
						end
					end
					
					--unarmed working with staff GM
					if skill==0 and m>=4 and not speedSkillPaid[const.Skills.Unarmed] then
						speedSkillPaid[const.Skills.Unarmed]=true
						local s,m=SplitSkill(t.Player:GetSkill(const.Skills.Unarmed))
						bonusSpeed=bonusSpeed+skillRecovery[const.Skills.Unarmed][m]*s
					end
				end
			elseif i==1 and Game.CharacterPortraits[t.Player.Face].Race~=const.Race.Dragon
					and not speedSkillPaid[const.Skills.Unarmed] then
				speedSkillPaid[const.Skills.Unarmed]=true
				local s,m=SplitSkill(t.Player:GetSkill(const.Skills.Unarmed))
				bonusSpeed=bonusSpeed+skillRecovery[const.Skills.Unarmed][m]*s
			end
		end
		local count=0
		for i=0,1 do
			if speed[i] then
				baseSpeed=baseSpeed+speed[i]
				count=count+1
			end
		end
		if count==2 then
			baseSpeed=baseSpeed/2
		end
		
		if MawArmsmasterApplies(t.Player) then
			local s,m = SplitSkill(t.Player:GetSkill(const.Skills.Armsmaster))
			bonusSpeed=bonusSpeed+s*armsmasterSkill.Speed[m]
		end
	end
	--class speed bonuses are halved like skillRecovery/armsmasterSkill.Speed
	if table.find(dkClass, t.Player.Class) then
		local s, m=SplitSkill(t.Player.Skills[const.Skills.Water])
		bonusSpeed=bonusSpeed+s
	end
	if table.find(seraphClass, t.Player.Class) then
		local s, m=SplitSkill(t.Player.Skills[const.Skills.Light])
		bonusSpeed=bonusSpeed+s*m/2
	end
	if table.find(assassinClass, t.Player.Class) then
		local id=t.Player:GetIndex()
		if vars.AttackSpeedStackDecay and vars.AttackSpeedStackDecay[id] then
			if vars.AttackSpeedStackDecay[id]>=Game.Time then
				local s, m=SplitSkill(t.Player.Skills[const.Skills.Air])
				bonusSpeed=bonusSpeed+s*vars.AttackSpeedStack[id]/2
			else
				vars.AttackSpeedStack[id]=0
			end
		end
	end
	
	if baseSpeed==0 then
		baseSpeed=100
	end
	local speedEffect = GetSpeedBonus(t.Player)
	bonusSpeed=bonusSpeed+speedEffect
	if vars.MAWSETTINGS.buffRework~="ON" and (t.Player.SpellBuffs[const.PlayerBuff.Haste].ExpireTime>Game.Time or Party.SpellBuffs[const.PartyBuff.Haste].ExpireTime>Game.Time) then
		bonusSpeed=bonusSpeed+20
	end
	
	if t.Ranged and disableBow then --mostly for tooltip
		baseSpeed=100
		bonusSpeed=0
	end
	
	bonusSpeedMult=(100+bonusSpeed)/100
	local totalSpeed=1/bonusSpeedMult/swiftnessMultiplier
	
	--slow depending on item
	delay=0
	local it=t.Player:GetActiveItem(0)
	if it then
		local skill=it:T().Skill
		if weaponImpair[skill] then
			local s,m=SplitSkill(t.Player:GetSkill(skill))
			delay=delay+weaponImpair[skill][m]
		end
	end
	local it=t.Player:GetActiveItem(3)
	if it then
		local skill=it:T().Skill
		if weaponImpair[skill] then
			local s,m=SplitSkill(t.Player:GetSkill(skill))
			delay=delay+weaponImpair[skill][m]
		end
	end
	delayMult=1+delay/100
	totalSpeed=totalSpeed*delayMult
	
	if vars.MAWSETTINGS.buffRework=="ON" then
		local hasteMult=1
		if Party.SpellBuffs[8].ExpireTime>=Game.Time or potionBuffActive(t.Player, const.Spells.Haste) then
			--getBuffSkill already returns the stronger of caster and potion
			local s, m=bestBuffSource(5, t.Player, buffValueMult)
			hasteMult=math.max(1+GetBuffMultiplier(const.Spells.Haste, s, m), hasteMult)
		end
		totalSpeed=totalSpeed/hasteMult
	end
	
	local speedBefore=round(100*totalSpeed)
	local totalSpeed=round(baseSpeed*totalSpeed)
	t.Result=totalSpeed
	
	if t.Ranged then
		damageMultiplier[t.PlayerIndex]["Ranged"]=totalSpeed/speedBefore
		damageMultiplier[t.PlayerIndex]["bonusSpeedRanged"]=bonusSpeed
		damageMultiplier[t.PlayerIndex]["baseSpeedRanged"]=baseSpeed
	else
		damageMultiplier[t.PlayerIndex]["Melee"]=totalSpeed/speedBefore
		damageMultiplier[t.PlayerIndex]["bonusSpeedMelee"]=bonusSpeed
		damageMultiplier[t.PlayerIndex]["baseSpeedMelee"]=baseSpeed
	end
	
	if t.Ranged and disableBow then --makes melee attack delay instead of bow
		t.Result=t.Player:GetAttackDelay()
	end
end

function calculateAngle(vector1, vector2)
    local dotProduct = vector1.x * vector2.x + vector1.y * vector2.y + vector1.z * vector2.z
    local magnitude1 = math.sqrt(vector1.x^2 + vector1.y^2 + vector1.z^2)
    local magnitude2 = math.sqrt(vector2.x^2 + vector2.y^2 + vector2.z^2)
    
    local cosineTheta = dotProduct / (magnitude1 * magnitude2)
    local angleRadians = math.acos(cosineTheta)
    local angleDegrees = math.deg(angleRadians)
    
    return angleDegrees
end

local unhittableStates = {
	[const.AIState.Dying] = true,
	[const.AIState.Dead] = true,
	[const.AIState.Removed] = true,
	[const.AIState.Summoned] = true,
	[const.AIState.Invisible] = true,
}

local HOMING_DEGREES_PER_TICK=0.5/3
local HOMING_MAX_TICKS=32
local lastHomingTime

local function navigateMissile(object, homingDegree)

	-- exclude some special non targeting spells
	if
		-- Meteor Shower
		object.SpellType == 9
		or
		-- Sparks
		object.SpellType == 15
		or
		-- Starburst
		object.SpellType == 22
		or
		-- Poison Spray
		object.SpellType == 24
		or
		-- Ice Blast
		object.SpellType == 32
		or
		-- Shrapmetal
		object.SpellType == 93
	then
		return
	end
	-- another player's projectile flies by his aim, not ours
	if MawCore.Sync.inGame() and bit.band(object.Bits, Multiplayer.REMOTE_OWNER_BIT) ~= 0 then
		return
	end
	-- object parameters
	local ownerKind = bit.band(object.Owner, 7)
	local targetKind = bit.band(object.Target, 7)
	local targetIndex = bit.rshift(object.Target, 3)
	
	if targetIndex > Map.Monsters.high then
		return
	end
	
	-- current position
	local currentPosition = {["X"] = object.X, ["Y"] = object.Y, ["Z"] = object.Z, }
	
	-- process only missiles between party and monster
	-- target position
	local targetPosition
	if ownerKind == const.ObjectRefKind.Party and targetKind == const.ObjectRefKind.Monster then
		local mapMonster = Map.Monsters[targetIndex]
		-- target only alive monster
		if mapMonster.HitPoints > 0 and not unhittableStates[mapMonster.AIState] then
			targetPosition = {["X"] = mapMonster.X, ["Y"] = mapMonster.Y, ["Z"] = mapMonster.Z + mapMonster.BodyHeight * 0.75, }
		else
			return
		end
	-- assume all objects not owned by party and without target are targetting party
	-- this creates issues with cosmetic projectiles like CI Obelisk Arena Paralyze and Gharik/Baa lava fireballs
	elseif ownerKind == const.ObjectRefKind.Monster or ownerKind == 2 then
		local delta_x = Party.X - object.X
		local delta_y = Party.Y - object.Y
		local delta_z = Party.Z - object.Z
		angleDegrees = calculateAngle({ x = delta_x, y = delta_y, z = 0 }, { x = object.VelocityX, y = object.VelocityY, z = 0 })
		if angleDegrees<homingDegree then
			targetPosition = {["X"] = Party.X, ["Y"] = Party.Y, ["Z"] = Party.Z + 120, }
		else
			return
		end
	else
		-- ignore other missiles targetting
		return
	end
	
	-- speed
	local speed = math.sqrt(object.VelocityX * object.VelocityX + object.VelocityY * object.VelocityY + object.VelocityZ * object.VelocityZ)
	
	-- process only objects with non zero speed
	if speed == 0 then
		return
	end
	
	-- direction
	local direction = {["X"] = targetPosition.X - currentPosition.X, ["Y"] = targetPosition.Y - currentPosition.Y, ["Z"] = targetPosition.Z - currentPosition.Z, }
	-- directionLength
	local directionLength = math.sqrt(direction.X * direction.X + direction.Y * direction.Y + direction.Z * direction.Z)
	
	-- normalization koefficient
	local koefficient = speed / directionLength
	
	-- new velocity
	local newVelocity = {["X"] = koefficient * direction.X, ["Y"] = koefficient * direction.Y, ["Z"] = koefficient * direction.Z, }
	
	-- set new velocity
	object.VelocityX = newVelocity.X
	object.VelocityY = newVelocity.Y
	object.VelocityZ = newVelocity.Z
	
end

-- game tick related functionality
function mawTick_HomingProjectiles()
	-- navigateMissiles
	if vars.MAWSETTINGS.homingProjectiles == "ON" then
		local dt=Game.TimeDelta
		if not Game.TurnBased and lastHomingTime and Game.Time>lastHomingTime then
			dt=math.min(Game.Time-lastHomingTime, HOMING_MAX_TICKS)
		end
		lastHomingTime=Game.Time
		if dt<=0 then
			return
		end
		local homingDegree=HOMING_DEGREES_PER_TICK*dt
		for objectIndex = 0,Map.Objects.high do
			local object =  Map.Objects[objectIndex]
			navigateMissile(object, homingDegree)
		end
	end
end

------------------------
--AUTO GENERATING TOOLTIPS
------------------------
function events.GameInitialized2()
	Skillz.setDesc(6,1,Skillz.getDesc(6,1) .. "\nThe paralyze effect lasts for 5 seconds on regular monsters and 2 seconds on bosses. The stun effect lasts for half the duration of the paralyze effect. The chances of successfully applying these effects depend on the skill level and the monster's level.\n")
	Skillz.setDesc(0,1,Skillz.getDesc(0,1) .. "\nThis skill increases the damage gained from weapon by " .. skillDamage[0] .. "% per skill point, never less than 1 damage per point, when equipping a staff.\nAt Grandmaster can combine staff and unarmed skill, increasing its damage with staff skill at half effect.\n\nYour full Staff Attack boosts AC and all Resistances by X% per skill point, counting an extra +10 points of skill. Resistances apply to the entire party.\n")
	Skillz.setDesc(1,1,Skillz.getDesc(1,1) .. "\nThis skill increases the damage gained from weapon, armsmaster, and special abilities by " .. skillDamage[1] .. "% per skill point, never less than 1 damage per point, when equipping a sword.\n\nYour full Sword Attack boosts AC by X% per skill point, counting an extra +10 points of skill.\n")
	Skillz.setDesc(2,1,Skillz.getDesc(2,1) .. "\nThis skill increases the damage gained from weapon, armsmaster, and special abilities by " .. skillDamage[2] .. "% per skill point, never less than 1 damage per point, when equipping a dagger.\nCrit chance will get lower as monsters grow stronger, up to level 600.")
	Skillz.setDesc(3,1,Skillz.getDesc(3,1) .. "\nThis skill increases the damage gained from weapon, armsmaster, and special abilities by " .. skillDamage[3] .. "% per skill point, never less than 1 damage per point, when equipping an axe.\n")
	Skillz.setDesc(4,1,Skillz.getDesc(4,1) .. "\nThis skill increases the damage gained from weapon, armsmaster, and special abilities by " .. skillDamage[4] .. "% per skill point, never less than 1 damage per point, when equipping a spear.\n\nSpear skill raises AC by X% per skill point, counting an extra +10 effective skill.\n")
	Skillz.setDesc(5,1,Skillz.getDesc(5,1) .. "\nThis skill increases the damage gained from weapon +1 per skill point in the bow skill, by " .. skillDamage[5] .. "% per skill point, never less than 1 damage per point, when equipping a bow.\n\nAusterity: attack +2/3/3/4 and recovery 1/2/2/3% per skill point at Novice/Expert/Master/Grandmaster; from Master the two arrows deal 25% less each.\n")
	Skillz.setDesc(6,1,Skillz.getDesc(6,1) .. "\nThis skill increases the damage gained from weapon, armsmaster, and special abilities by " .. skillDamage[6] .. "% per skill point, never less than 1 damage per point, when equipping a mace.\n")
	Skillz.setDesc(7,1,Skillz.getDesc(7,1) .. "\nThis skill increases the damage gained from weapon by " .. skillDamage[7] .. "% per skill point, never less than 1 damage per point, when equipping a blaster.\n")
	Skillz.setDesc(33,1,Skillz.getDesc(33,1) .. "\nUnarmed combat deals " .. skillDamage[33] .. " extra damage per skill point.\n")
	for i=0,33 do
		if i<=7 or i==33 then
			attack=false
			recovery=false
			ac=false
			res=false
			baseString=string.format("%s\n------------------------------------------------------------\n",	Skillz.getDesc(i,1))
			for v=1,4 do
				if skillAttack[i][v]~=0 then
					attack=true     
				end
				if skillRecovery[i][v]~=0 then
					recovery=true
				end
				if skillAC[i][v]~=0 then
					ac=true
				end
				if skillResistance[i][v]~=0 then
					res=true
				end
			end
			
			--Novice
			normal=""
			expert=""
			master=""
			gm=""
			local tab=0
			if attack then
				tab=tab+73
				baseString=string.format("%s\t0" .. tab .. "Attack|",baseString)
				normal=string.format("%s\t" .. tab+32 .. "%s|",normal,skillAttack[i][1])
				expert=string.format("%s\t" .. tab+32 .. "%s|",expert,skillAttack[i][2])
				master=string.format("%s\t" .. tab+32 .. "%s|",master,skillAttack[i][3])
				gm=string.format("%s\t" .. tab+32 .. "%s|",gm,skillAttack[i][4])
			end
			if recovery then
				tab=tab+55
				baseString=string.format("%s\t" .. tab .. "Speed|",baseString)
				normal=string.format("%s\t" .. tab+33 .. "%s|",normal,skillRecovery[i][1])
				expert=string.format("%s\t" .. tab+33 .. "%s|",expert,skillRecovery[i][2])
				master=string.format("%s\t" .. tab+33 .. "%s|",master,skillRecovery[i][3])
				gm=string.format("%s\t" .. tab+33 .. "%s|",gm,skillRecovery[i][4])
			end
			if ac then
				tab=tab+55
				baseString=string.format("%s\t" .. tab .. "AC|",baseString)
				normal=string.format("%s\t" .. tab+9 .. "%s|",normal,skillAC[i][1])
				expert=string.format("%s\t" .. tab+9 .. "%s|",expert,skillAC[i][2])
				master=string.format("%s\t" .. tab+9 .. "%s|",master,skillAC[i][3])
				gm=string.format("%s\t" .. tab+9 .. "%s|",gm,skillAC[i][4])
			end
			if res then
				baseString=string.format("%sRes",baseString)
				normal=string.format("%s\t" .. tab+30 .. "%s",normal,skillResistance[i][1])
				expert=string.format("%s\t" .. tab+30 .. "%s",expert,skillResistance[i][2])
				master=string.format("%s\t" .. tab+30 .. "%s",master,skillResistance[i][3])
				gm=string.format("%s\t" .. tab+30 .. "%s",gm,skillResistance[i][4])
			end
			baseString=baseString .. "\t000"
			Game.SkillDesNormal[i]=normal
			Game.SkillDesExpert[i]=expert
			Game.SkillDesMaster[i]=master
			Game.SkillDesGM[i]=gm
			Skillz.setDesc(i,1,baseString)
		end
	end
end
		
	
function events.GameInitialized2()
	for i=8,32 do
		if i<12 or i==32 then
			recoveryPen=false
			ac=false
			res=false
			baseString=string.format("%s\n------------------------------------------------------------\n         ",	Skillz.getDesc(i,1))
			for v=1,4 do
				if skillItemAC[i][v]~=0 then
					ac=true
				end
				if skillItemRes[i][v]~=0 then
					res=true
				end
			end
			
			--Novice
			normal=""
			expert=""
			master=""
			gm=""
			
			local ac=skillItemAC[i]
			local res=skillItemRes[i]
			if i==32 then
				ac=skillAC[i]
				res=skillResistance[i]
			end
			if ac then
				baseString=string.format("%s\t075AC|",baseString)
				normal=string.format("%s  %s|",normal,ac[1])
				expert=string.format("%s  %s|",expert,ac[2])
				master=string.format("%s  %s|",master,ac[3])
				gm=string.format("%s  %s|",gm,ac[4])
			end
			if res then
				baseString=string.format("%s Res\t000",baseString)
				normal=string.format("%s    %s",normal,res[1])
				expert=string.format("%s    %s",expert,res[2])
				master=string.format("%s    %s",master,res[3])
				gm=string.format("%s    %s",gm,res[4])
			end
			baseString=baseString
			Game.SkillDesNormal[i]=normal
			Game.SkillDesExpert[i]=expert
			Game.SkillDesMaster[i]=master
			Game.SkillDesGM[i]=gm
			Skillz.setDesc(i,1,baseString)
		end
	end
	
	--adjust tooltips with special effects
	Game.SkillDesGM[const.Skills.Axe]=string.format("%s increases critical strike damage by %g%% per skill point",
		Game.SkillDesGM[const.Skills.Axe], AXE_CRIT_DAMAGE_PER_SKILL*100)
	Game.SkillDesMaster[const.Skills.Bow]=string.format("%s 2 arrows (Austerity: 25%% less damage each)",Game.SkillDesMaster[const.Skills.Bow])
	Game.SkillDesGM[const.Skills.Bow]=string.format("%s shoots fire arrows, dealing highest between fire and physical damage",Game.SkillDesGM[const.Skills.Bow])
	Game.SkillDesExpert[const.Skills.Dagger]=string.format("%s can dual wield",Game.SkillDesExpert[const.Skills.Dagger])
	Game.SkillDesMaster[const.Skills.Dagger]=string.format("%s +5%% crit chance +1%% per skill per dagger; the per-skill part is divided by 1+monster level/200 (max 4)",Game.SkillDesMaster[const.Skills.Dagger])
	local function stunChance(skill)
		return MawCore.Damage.weaponStun[skill].chanceMult*100
	end
	local function stunSeconds(skill, m)
		local cfg=MawCore.Damage.weaponStun[skill]
		local seconds=cfg.duration/const.Minute*MawCore.Formulas.gameMinuteSeconds
		return m==cfg.mastery and seconds/2 or seconds
	end
	Game.SkillDesMaster[const.Skills.Mace]=string.format("%s %g%% to stun for %gs",
		Game.SkillDesMaster[const.Skills.Mace], stunChance(const.Skills.Mace), stunSeconds(const.Skills.Mace, 3))
	Game.SkillDesGM[const.Skills.Mace]=string.format("%s stun lasts %gs",
		Game.SkillDesGM[const.Skills.Mace], stunSeconds(const.Skills.Mace, 4))
	Game.SkillDesMaster[const.Skills.Spear]=string.format("%s can hold with 1 hand",Game.SkillDesMaster[const.Skills.Spear])
	Game.SkillDesMaster[const.Skills.Staff]=string.format("%s %g%% to stun for %gs",
		Game.SkillDesMaster[const.Skills.Staff], stunChance(const.Skills.Staff), stunSeconds(const.Skills.Staff, 3))
	Game.SkillDesGM[const.Skills.Staff]=string.format("%s usable with Unarm., stun lasts %gs",
		Game.SkillDesGM[const.Skills.Staff], stunSeconds(const.Skills.Staff, 4))
	Game.SkillDesMaster[const.Skills.Sword]=string.format("%s can dual wield",Game.SkillDesMaster[const.Skills.Sword])
	Game.SkillDesExpert[const.Skills.Leather]=string.format("%s recovery penalty eliminated",Game.SkillDesExpert[const.Skills.Leather])
	Game.SkillDesExpert[const.Skills.Chain]=string.format("%s recovery penalty halved",Game.SkillDesExpert[const.Skills.Chain])
	Game.SkillDesMaster[const.Skills.Chain]=string.format("%s recovery penalty eliminated",Game.SkillDesMaster[const.Skills.Chain])
	Game.SkillDesExpert[const.Skills.Plate]=string.format("%s rec. pen. halved",Game.SkillDesExpert[const.Skills.Plate])
	Game.SkillDesGM[const.Skills.Plate]=string.format("%s rec. pen. elim.",Game.SkillDesGM[const.Skills.Plate])
	Game.SkillDesExpert[const.Skills.Shield]=string.format("%s recovery penalty eliminated",Game.SkillDesExpert[const.Skills.Shield])
	Game.SkillDesGM[const.Skills.Shield]=string.format("%s 15%% Damage reduction",Game.SkillDesGM[const.Skills.Shield])
	local function armsmasterDesc(m)
		local parts={}
		local function add(value, unit)
			if (value or 0)>0 then
				parts[#parts+1]=value .. unit
			end
		end
		add(armsmasterSkill.Damage[m], " dmg")
		add(armsmasterSkill.Attack[m], " atk")
		add(armsmasterSkill.Speed[m], "% speed")
		if #parts==0 then
			return "No bonus at this rank"
		end
		return "Each skill point adds " .. table.concat(parts, ", ")
	end
	Game.SkillDesNormal[const.Skills.Armsmaster]=armsmasterDesc(1)
	Game.SkillDesExpert[const.Skills.Armsmaster]=armsmasterDesc(2)
	Game.SkillDesMaster[const.Skills.Armsmaster]=armsmasterDesc(3)
	Game.SkillDesGM[const.Skills.Armsmaster]=armsmasterDesc(4)
	Game.SkillDesMaster[const.Skills.Dodging]=string.format("%s usable with Leather Armor",Game.SkillDesGM[const.Skills.Dodging])
	Game.SkillDesGM[const.Skills.Dodging]=string.format("%s dodge chance",Game.SkillDesGM[const.Skills.Dodging])
	Skillz.setDesc(35,1,"Armsmaster skill represents the warrior's tricks of the trade, enhancing your proficiency with all weapons-except staves.\nThis skill allows you to strike faster, execute smoother attacks, and deal more powerful blows.\n\nDamage added by armsmaster skill scales with your weapon skill, amplifying its impact as you grow more adept.\n")
	Skillz.setDesc(35,6,armsmasterDesc(5)
		.. "\nKnights only. Each 10 points of armsmaster raise every melee weapon"
		.. " skill by 1, up to double its base value.")
	baseSpearTooltip=Game.SkillDesGM[const.Skills.Spear]
	maceGMtxt=Game.SkillDesGM[6] --used for mace tooltip
end

---------------------------------------
-- MMMERGE ONLINE SOLO PLAYER SKILLS --
---------------------------------------

--get distance function
function getDistance(x,y,z)
	distance=((Party.X-x)^2+(Party.Y-y)^2+(Party.Z-z)^2)^0.5
	return distance
end
-------------------------------------------------
--charge skill (usable only in single player)
-------------------------------------------------
function events.KeyDown(t)
	if Party.High~=0 then return end --only in single player
	if Game.CurrentScreen==21 then return end
	if Game.CurrentScreen==7 and Game.CurrentCharScreen==103 then return end
	if t.Key == chargeKey then
		local class=Party[0].Class
		if class>=16 and class<=19 then
			if vars.chargeCooldown==0 then
				if Mouse:GetTarget().Kind==3 then
					index=Mouse:GetTarget().Index
					local mon=Map.Monsters[index]
					local chargeX=mon.X
					local chargeY=mon.Y
					local chargeZ=mon.Z
					local dist=getDistance(chargeX,chargeY,chargeZ)
					if dist<3000 and dist>500 then
						charge=true
						ticks=20
						--get distance to cover
						distanceX=Party.X-chargeX
						distanceY=Party.Y-chargeY
						distanceZ=Party.Z-chargeZ
						vars.chargeCooldown=25
						evt.FaceExpression{Player = "All", Frame = 46}
						Game.ShowStatusText(string.format("%s casts Charge stunning the enemy",Party[0].Name))
						mon.SpellBuffs[6].Skill=4
						local chargeCC = {Debuff = const.MonsterBuff.Paralyze}
						if class==16 then
							duration=const.Minute*1.5
						elseif class==17 then
							duration=const.Minute*2
						else
							duration=const.Minute*2.5
						end
						duration = calcDebuffDuration(mon, chargeCC, duration)
						if duration > 0 then
							mon.SpellBuffs[6].ExpireTime=Game.Time+duration
							MawCore.Sync.monsterBuffChanged(mon:GetIndex(), 6)
						end
						local vel=mon.Velocity
						mon.Velocity=0
						mon.Active = false
						Sleep(duration)
						mon.Velocity=vel
					else
						Game.ShowStatusText("Out of range")
					end
				end
			else
				Game.ShowStatusText(string.format("Charge has %s seconds of cooldown",vars.chargeCooldown))
			end
		end
	end
end

--
function events.LoadMap(wasInGame)
	checkCharge=180
	vars.chargeCooldown=vars.chargeCooldown or 25
	lastCharge=vars.chargeCooldown
	charge=false
end
function chargeTimer() 
	if vars.chargeCooldown>0 then
		vars.chargeCooldown=vars.chargeCooldown-1
	end
end
--movement
function mawTick_ChargeMovement()
	if Multiplayer and Multiplayer.in_game and checkCharge and checkCharge>=0 then
		--check for charge working
		checkCharge=checkCharge-1
	end
	if checkCharge==0 and lastCharge==vars.chargeCooldown then
		Timer(chargeTimer, const.Minute/2) 
	end
	if charge~=true then return end --return if charge event is off
	--get closer to Monster
	Party.X=Party.X-distanceX/22
	Party.Y=Party.Y-distanceY/22
	Party.Z=Party.Z-distanceZ/22
	ticks=ticks-1
	if ticks==0 then
		charge=false
	end
end

--------------------------------------
--HEALTH potion drink hotkey only in SOLO
--------------------------------------
function events.KeyDown(t)
	if Party.High~=0 then return end --only in single player
	if Game.CurrentScreen==21 then return end
	if Game.CurrentScreen==7 and Game.CurrentCharScreen==103 then return end
	if t.Key == healthPotionKey then
		if vars.healthPotionCooldown==0 then
			local heal=false
			local bonus=0
			for i=1, Party[0].Items.High do
				if Party[0].Items[i].Number==222 and Party[0].Items[i].Bonus>=bonus then
					heal=true
					index=i
					bonus=Party[0].Items[i].Bonus
				end
			end
			if heal then
				Party[0].Items[index].Number=0
				local healAmount=round(bonus^1.4)+10
				evt.Add("HP",healAmount)
				if Party[0].HP>=0 then
					MawReviveRecovery(Party[0], const.Condition.Unconscious)
					Party[0].Unconscious=0
				end
				vars.healthPotionCooldown=15
				Game.ShowStatusText(string.format("Health Potion heals for %s hit points",healAmount))
			end
		else
			Game.ShowStatusText(string.format("Health Potion has %s seconds of cooldown remaining",vars.healthPotionCooldown))
		end
	end
end

function events.LoadMap(wasInGame)
	vars.healthPotionCooldown=vars.healthPotionCooldown or 15
	charge=false
	local function chargeTimer() 
		if vars.healthPotionCooldown>0 then
			vars.healthPotionCooldown=vars.healthPotionCooldown-1
		end
	end
	Timer(chargeTimer, const.Minute/2) 
end

--------------------------------------
--MANA potion drink hotkey only in SOLO
--------------------------------------
function events.KeyDown(t)
	if Party.High~=0 then return end --only in single player
	if Game.CurrentScreen==21 then return end
	if t.Key == manaPotionKey then
		if vars.manaPotionCooldown==0 then
			local heal=false
			local bonus=0
			for i=1, Party[0].Items.High do
				if Party[0].Items[i].Number==223 and Party[0].Items[i].Bonus>=bonus then
					heal=true
					index=i
					bonus=Party[0].Items[i].Bonus
				end
			end
			if heal then
				Party[0].Items[index].Number=0
				local spAmount=round(bonus^1.4*2/3)+10
				evt.Add("SP",20+bonus*2)
				vars.manaPotionCooldown=15
				Game.ShowStatusText(string.format("Mana Potion restores %s mana",spAmount))
			end
		else
			Game.ShowStatusText(string.format("Mana Potion has %s seconds of cooldown remaining",vars.manaPotionCooldown))
		end
	end
end

function events.LoadMap(wasInGame)
	vars.manaPotionCooldown=vars.manaPotionCooldown or 15
	charge=false
	local function chargeTimer() 
		if vars.manaPotionCooldown>0 then
			vars.manaPotionCooldown=vars.manaPotionCooldown-1
		end
	end
	Timer(chargeTimer, const.Minute/2) 
end

--function that checks for enchant that increases skill 
function checkbonus(enchantNumber, playerIndex)
	local skillBonus=0
	for it in Party[playerIndex]:EnumActiveItems() do
		if it.Bonus==enchantNumber and it.BonusStrength>skillBonus then
			skillBonus=it.BonusStrength
		end
	end
	return skillBonus
end

sharedSkills={0,1,2,3,4,5,6,7,12,13,14,15,16,17,18,19,20,21,22}
function events.LoadMap()
	if not vars.weaponSkillRefunded then
		vars.weaponSkillRefunded=true
		for i=0, Party.High do
			local p=Party[i]
			if table.find(shamanClass, p.Class) or table.find(seraphClass, p.Class) or table.find(dkClass, p.Class) then
				goto continue
			end
			refund1=0
			refund2=0
			for id=1,#sharedSkills do
				local skill,mastery=p.Skills[sharedSkills[id]]
				oldSkill=oldSkill or {}
				oldSkill[sharedSkills[id]]=skill
			end
			--reset mastery
			for i=1,#sharedSkills do
				p.Skills[sharedSkills[i]]=SplitSkill(p.Skills[sharedSkills[i]])
			end	
			for id=1,#sharedSkills do
				local skill=SplitSkill(p.Skills[sharedSkills[id]])
				if sharedSkills[id]>=12 and sharedSkills[id]<=22 then
					local lastSkill=2
					while lastSkill>1 do
						maxSkill=0
						count=1	
						for v=12,22 do
							if p.Skills[v]>maxSkill then
								maxSkill = p.Skills[v]
								maxIndex=v
								count=1
							elseif p.Skills[v]==maxSkill then
								count=count+1
							end
						end
						lastSkill=maxSkill
						if lastSkill>1 then
							refund1=refund1+math.ceil(maxSkill/count)
							p.Skills[maxIndex]=p.Skills[maxIndex]-1
						end
					end
				else
					refund1=refund1+math.max(skill*(skill+1)/2-1,0)
				end
			end
			for id=1,#sharedSkills do
				p.Skills[sharedSkills[id]]=oldSkill[sharedSkills[id]]
			end
			--reset mastery
			for i=1,#sharedSkills do
				p.Skills[sharedSkills[i]]=SplitSkill(p.Skills[sharedSkills[i]])
			end	
			--now do again with rework and calculate difference
			for id=1,#sharedSkills do
				local skill=SplitSkill(p.Skills[sharedSkills[id]])
				local lastSkill=2
				while lastSkill>1 do
					maxSkill=0
					count=1	
					for v=1,#sharedSkills do
						if p.Skills[sharedSkills[v]]>maxSkill then
							maxSkill = p.Skills[sharedSkills[v]]
							maxIndex=sharedSkills[v]
							count=1
						elseif p.Skills[sharedSkills[v]]==maxSkill then
							count=count+1
						end
					end
					lastSkill=maxSkill
					if lastSkill>1 then
						refund2=refund2+math.ceil(maxSkill/count)
						p.Skills[maxIndex]=p.Skills[maxIndex]-1
					end
				end
			end
			for id=1,#sharedSkills do
				p.Skills[sharedSkills[id]]=oldSkill[sharedSkills[id]]
			end
			p.SkillPoints=p.SkillPoints+(refund1-refund2)
			::continue::
		end
	end
end

--Austerity, Goblin: a goblin with Cover ducks behind the others. When he is the target and his
--Cover mastery reaches the attack's requirement, his own cover chance (chanceOf(his rank)) is
--added to the others' rolls: to everyone who covers (Cover, covering on). With his own covering
--off and nobody else covering, it goes to everyone else instead. The total is capped at 75%,
--never below a character's own chance. He still covers the others as usual. Both cover handlers use it (melee here, missiles zzMaw-Monsters).
local GOBLIN_DUCK_CAP=0.75

local function coversOthers(i)
	return vars.covering and vars.covering[i] and SplitSkill(Skillz.get(Party[i], 50))>0
end

function MawGoblinDuckChance(target, masteryRequired, chanceOf)
	if not vars.AusterityMode or Party.Count<=1 then
		return nil
	end
	local pl=Party[target]
	if not pl or Game.CharacterPortraits[pl.Face].Race~=const.Race.Goblin then
		return nil
	end
	local s, m=SplitSkill(Skillz.get(pl, 50))
	if s<=0 or m<masteryRequired then
		return nil
	end
	--only the covering characters get it, unless nobody covers and his own covering is off
	local onlyCovering=vars.covering and vars.covering[target] and true or false
	for i=0,Party.High do
		if i~=target and coversOthers(i) then
			onlyCovering=true
		end
	end
	return chanceOf(s), onlyCovering
end

--the chance character i (not the goblin) rolls against a ducking goblin's attacker
function MawGoblinDuckApply(i, own, duck, onlyCovering)
	if onlyCovering and not coversOthers(i) then
		return own
	end
	return math.max(own or 0, math.min((own or 0)+duck, GOBLIN_DUCK_CAP))
end

--plate&shield cover
--change target
function events.PlayerAttacked(t)
	if t.Attacker and t.Attacker.Monster then
		local masteryRequired=0
		if (t.Attacker.MonsterAction==0 or t.Attacker.MonsterAction==1) and t.Attacker.Monster["Attack" .. t.Attacker.MonsterAction+1].Type==4 then
			masteryRequired=1
		elseif t.Attacker.MonsterAction==2 then
			masteryRequired=3
		else
			masteryRequired=2
		end
		if not vars.covering then
			vars.covering={}
			for i=0,4 do
				vars.covering[i]=true
			end
		end
		
		local skill = getBossSkill(t.Attacker.Monster)
		if skill=="Fixator" then
			local lowestHPId=-1
			local lowestHP=math.huge
			for i=0,Party.High do
				local totHP=GetMaxHP(Party[i])
				if Party[i]:IsConscious() and totHP<lowestHP then
					lowestHP=totHP
					lowestHPId=i
				end
			end
			t.PlayerSlot=lowestHPId
			return
		end
		--solo: the only candidate IS the target, so the "not yourself" rule has
		--to go or the skill can never fire. What lands is a halved hit instead
		--of a redirected one (MawCore/Formulas.soloCoverDamageTaken).
		local solo=Party.Count==1
		local duck, anyCover=MawGoblinDuckChance(t.PlayerSlot, masteryRequired, function(s)
			return math.min(0.1+s*0.01, 0.1+skillCap[50]*0.01)
		end)
		cover={}
		for i=0,Party.High do
			local s, m= SplitSkill(Skillz.get(Party[i], 50))
			if s>0 and vars.covering[i] and m>=masteryRequired and (solo or i~=t.PlayerSlot) then
				cover[i]={["Chance"]=math.min(0.1+s*0.01, 0.1+skillCap[50]*0.01),["Mastery"]= m}
				if MawCore.DamageState.takeCoverBonus(i) then
					cover[i].Chance=cover[i].Chance+0.15
				end
			else
				cover[i]=false
			end
			if duck and i~=t.PlayerSlot then
				local chance=MawGoblinDuckApply(i, cover[i] and cover[i].Chance, duck, anyCover)
				if chance and chance>0 then
					cover[i]=cover[i] or {["Mastery"]=m}
					cover[i].Chance=chance
				end
			end
		end
		--roll once per player with player and pick the one with max hp
		coverPlayerIndex=-1
		lastMaxHp=0
		covered=false
		for i=0,#cover do
			if cover[i] then
				local hp=Party[i].HP
				if cover[i].Chance>math.random() and hp>lastMaxHp then
					lastMaxHp=hp
					coverPlayerIndex=i
					covered=true
				end
			end
		end
		if covered then
			mem.call(0x4A6FCE, 1, mem.call(0x42D747, 1, mem.u4[0x75CE00]), const.Spells.Shield, t.PlayerSlot)
			Party[coverPlayerIndex]:ShowFaceAnimation(14)
			--Game.ShowStatusText(Party[coverPlayerIndex].Name .. " cover " .. Party[t.PlayerSlot].Name)
			if solo then
				MawCore.DamageState.setSoloCover()
			else
				t.PlayerSlot=coverPlayerIndex
			end
			local pl=Party[t.PlayerSlot]
			local id=pl:GetIndex()
			if vars.legendaries and vars.legendaries[id] and table.find(vars.legendaries[id], 23) then
				evt[t.PlayerSlot].Add("HP", GetMaxHP(Party[t.PlayerSlot])*0.03)
			end
			--retaliation code
			local s,m=SplitSkill(Skillz.get(pl,53))
			if s/100>=math.random() then
				vars.retaliation=vars.retaliation or {}
				vars.retaliation[id]=vars.retaliation[id] or {}
				vars.retaliation[id]["Stacks"]=vars.retaliation[id]["Stacks"] or 0
				vars.retaliation[id]["Time"]=Game.Time
				vars.retaliation[id]["Stacks"]=vars.retaliation[id]["Stacks"]+1
				local cap=1
				if m>=4 then
					cap=3
				end
				vars.retaliation[id]["Stacks"]=math.min(vars.retaliation[id]["Stacks"],cap)
			end	
		end
	end
end

--AUTOREPAIR (Austerity: zzzzzzMaw_RepairIdentify.lua repairs and identifies by skill rolls instead)
function events.Regeneration(t)
	if vars.AusterityMode then
		return
	end
	repair=0
	for i=0,Party.High do
		v=Party[i]
		--condition fields hold a time, 0 when the condition is off
		local ko = v.Eradicated~=0 or v.Dead~=0 or v.Stoned~=0 or v.Paralyzed~=0 or v.Unconscious~=0 or v.Asleep~=0
		r,m = SplitSkill(v:GetSkill(const.Skills.Repair))
		if r*m>repair and not ko then
			repair=r*m
		end
	end
	v=t.Player.Items
	for k=1, v.High do
		if v[k].Broken == true then
			if v[k]:T().IdRepSt<=repair then
				v[k].Broken = false
				Game.ShowStatusText("Repaired")
			end
		end
	end
end

--MAW REGEN, once every 0.1 seconds
regenHP={0,0,0,0,[0]=0}
regenSP={0,0,0,0,[0]=0}
lastHP={}
lastSP={}
waitHP={}
waitSP={}
local classesWithNoMeditationRegen={10,11,34,35,36,37,56,57,58}

function getBuffHealthRegen(pl)
	local regen=0
	local FHP = GetMaxHP(pl)
	
	--regeneration skill
	local RegS, RegM = SplitSkill(pl:GetSkill(const.Skills.Regeneration))
	regen=regen + MawCore.Formulas.hpRegenPerSec(FHP, RegS, RegM)
	if RegM==4 then
		local hpRateo=math.max(pl.HP/FHP, -1)
		regen=regen*(1+(1-hpRateo)^2)
	end
	
	for it in pl:EnumActiveItems() do
		if it.Bonus2 == 37 or it.Bonus2==44 or it.Bonus2==50 or it.Bonus2==54 or it.Bonus2==66 or table.find(artifactHpRegen, it.Number) then		
			regen=regen+FHP*0.02/10	
		end
	end
	
	local Buff=pl.SpellBuffs[const.PlayerBuff.Regeneration]
	if vars.MAWSETTINGS.buffRework=="ON" then 
		if pl.SpellBuffs[12].ExpireTime>=Game.Time then
			-- buff
			local s,m,level=getBuffSkill(71)
			local skill=(level)^0.65*(1+s*buffPower[71].Base[m]/100)
			local regen1 = FHP^0.5*skill^1.25*(buffPower[71].Base[m]/1000)
			--potion
			RegS, RegM = SplitSkill(Buff.Skill)
			local regen2 = MawCore.Formulas.hpRegenBuffPerSec(FHP, RegS, RegM)

			regen=regen+math.max(regen1, regen2)
		end
	elseif Buff.ExpireTime > Game.Time then
		RegS, RegM = SplitSkill(Buff.Skill)
		regen = regen+MawCore.Formulas.hpRegenBuffPerSec(FHP, RegS, RegM)
	end
	return regen
end

function MawRegen(timePassed)
	--HP
	timePassed=math.max(timePassed,0)
	local timeMultiplier=timePassed*10 
	if getMapAffixPower(22) then
		timeMultiplier=timeMultiplier*(1-getMapAffixPower(22)/100)
	end
	for i=0,Party.High do
		pl=Party[i]
		local Cond = pl:GetMainCondition()
		if Cond == 18 or Cond == 17 or Cond < 14 then
			lastHP[i]=lastHP[i] or pl.HP
			waitHP[i]=waitHP[i] or 0
			mult=1
			if lastHP[i]>pl.HP then
				waitHP[i]=200
			elseif waitHP[i]>0 then
				waitHP[i]=waitHP[i]-timeMultiplier
			elseif not vars.AusterityMode then	--Austerity: no x2 after a while without losing HP
				mult=2
			end
			if not vars.AusterityMode and (not Party.EnemyDetectorYellow and not Party.EnemyDetectorRed) then	--Austerity: no x4 out of combat
				mult=mult*4
			end
		
			local regen=getBuffHealthRegen(pl)/10 * timeMultiplier * mult --/10 because it's called 10 times per second
			regenHP[i] = regenHP[i] + regen
			local FHP=GetMaxHP(pl)
			--recount
			local id=pl:GetIndex()
			local healingDone=math.min(FHP-pl.HP, math.floor(regenHP[i]))
			if healingDone>0 and (Party.EnemyDetectorRed or Party.EnemyDetectorYellow) then
				vars.regenerationHeal=vars.regenerationHeal or {}
				vars.regenerationHeal[id]=vars.regenerationHeal[id] or 0
				vars.regenerationHeal[id]=vars.regenerationHeal[id] + healingDone
				mapvars.regenerationHeal=mapvars.regenerationHeal or {}
				mapvars.regenerationHeal[id]=mapvars.regenerationHeal[id] or 0
				mapvars.regenerationHeal[id]=mapvars.regenerationHeal[id] + healingDone
			end
			--actual heal
			pl.HP = math.min(FHP, pl.HP + math.floor(regenHP[i]))
			if pl.HP>0 then
				pl.Unconscious=0
			end
			regenHP[i]=regenHP[i]%1
			lastHP[i]=pl.HP
		end
	end
	--SP
	for i=0,Party.High do
		pl=Party[i]
		local Cond = pl:GetMainCondition()
		if (Cond == 18 or Cond == 17 or Cond < 14) and pl.Insane==0 and (vars.MAWSETTINGS.buffRework~="ON" or (vars.currentManaPool and type(vars.currentManaPool[i])=="number")) then
			lastSP[i]=lastSP[i] or pl.SP
			waitSP[i]=waitSP[i] or 0
			mult=1
			if lastSP[i]>pl.SP then
				waitSP[i]=200
			elseif waitSP[i]>0 then
				waitSP[i]=waitSP[i]-timeMultiplier
			elseif not vars.AusterityMode then	--Austerity: no x2 after a while without spending SP
				mult=2
			end
			if not vars.AusterityMode and (not Party.EnemyDetectorYellow and not Party.EnemyDetectorRed) then	--Austerity: no x4 out of combat
				mult=mult*4
			end
			local SPREGEN
			SPREGEN, FSP = getMeditationRegen(i)
			SPREGEN = SPREGEN/10

			for it in pl:EnumActiveItems() do
				--[[special enchants now increase meditation
				if it.Bonus2 == 38 or it.Bonus2==47 or it.Bonus2==55 or it.Bonus2==66 or table.find(artifactSpRegen, it.Number) then	
					SPREGEN=SPREGEN+FSP*0.02/100
				end
				]]
				if table.find(artifactSpRegen, it.Number) then	
					SPREGEN=SPREGEN+FSP*0.02/100
				end
			end
			
			regenSP[i] = regenSP[i] + SPREGEN * timeMultiplier*mult
			--meditation buff
			if vars.MAWSETTINGS.buffRework=="ON" and vars.mawbuff[56] and not table.find(classesWithNoMeditationRegen, pl.Class) then
				local s, m, level=getBuffSkill(56)
				local level=estimateSkill(level)
				regenSP[i] = regenSP[i] + (FSP^0.35*level^1.4*((buffPower[56].Base[m])/10000) +0.1)* timeMultiplier*mult*(1+buffPower[56].Scaling[m]/100*s)
			end
			--dragon regen
			if pl.Class==10 then
				regenSP[i]=regenSP[i] + 0.2* timeMultiplier*mult
			elseif pl.Class==11 then
				regenSP[i]=regenSP[i] + 0.5* timeMultiplier*mult
			end
			if table.find(assassinClass, pl.Class) then
				local s,m=SplitSkill(pl:GetSkill(const.Skills.Water))
				regenSP[i]=regenSP[i]+ MawCore.Formulas.assassinEnergyPerSec(m)/10 * timeMultiplier
			end
			local playersSP = math.min(FSP, pl.SP + math.floor(regenSP[i]))
			if vars.MAWSETTINGS.buffRework=="ON" and vars.currentManaPool and vars.currentManaPool[i] then
				pl.SP = math.min(vars.currentManaPool[i], playersSP)
			else
				pl.SP=playersSP
			end
			regenSP[i]=regenSP[i]%1
			lastSP[i]=pl.SP
		end
	end
end

function getDragonRegenLeech(pl, targetLevel)
	if not pl then return 0 end
	if Game.CharacterPortraits[pl.Face].Race~=const.Race.Dragon then return 0 end
	local regen=SplitSkill(pl:GetSkill(const.Skills.Regeneration))
	if regen<=0 then return 0 end
	local lvl=math.max(targetLevel or pl.LevelBase,1)
	return regen/estimateSkill(lvl)*0.05
end

--DINAMIC SKILL TOOLTIP
function events.GameInitialized2()
	baseRegStr=	Skillz.getDesc(30,1)
	baseMedStr=	Skillz.getDesc(28,1)
	baseAscStr= "Increases spell damage and healing at the expense of higher mana cost and cast time."
end
-- above stay here, capture timing is part of the text (SKILL_TOOLTIPS.md)

function events.LoadMap()
	if vars.hirelingFix then
		vars.hirelingFix=false
		for i=0,Party.PlayersArray.High do
			pl=Party.PlayersArray[i]
			for v=0,38 do 
				if pl.Skills[v]>4864 then --2^12+2^8*3 no idea why
					pl.Skills[v]=pl.Skills[v]-3840 --1024*3+2^8*3 no idea why
					
				end	
			end
			--[[ no longer needed, changed skill sharing system
			extraSkillPoints=0
			for j=1,5 do
				s=SplitSkill(pl.Skills[partySharedSkills[j] ])
				if s>1 then
					extraSkillPoints=extraSkillPoints+(s*(s+1)/2-1)
					pl.Skills[partySharedSkills[j] ]=1
				end
			end	
			pl.SkillPoints=pl.SkillPoints+extraSkillPoints
			]]
		end
	end
end

--ASCENDANCE
--learning bonus removed and replaced with ascendance
function events.GetLearningTotalSkill(t)
	t.Result=0
end

--retroactive fix
function events.LoadMap()
	vars.learningFix=vars.learningFix or {}
	for i=0,Party.PlayersArray.High do
		local pl=Party.PlayersArray[i]
		local id=pl:GetIndex()
		--skip characters already converted, keep checking the rest
		if not vars.learningFix[id] then
			local s, m = SplitSkill(pl.Skills[const.Skills.Learning])
			while s>1 do
				pl.SkillPoints=pl.SkillPoints+s
				s=s-1
			end
			pl.Skills[const.Skills.Learning]=0
			vars.learningFix[id]=true
		end
	end
end

function events.GameInitialized2()
	Skillz.setDesc(const.Skills.Learning,1,"Increases spell damage and healing at the expense of higher mana cost and cast time.\n")
	Skillz.setName(const.Skills.Learning, "Ascension")
	Game.SkillDesNormal[const.Skills.Learning]= "Mana cost reduced by 12.5%."
	Game.SkillDesExpert[const.Skills.Learning]= "Mana cost reduced by 25%"
	Game.SkillDesMaster[const.Skills.Learning]= "Mana cost reduced by 37.5%"
	Game.SkillDesGM[const.Skills.Learning]= "Mana cost reduced by 50%"
	
	Game.SkillDesNormal[const.Skills.Perception]= "Reduces traps and lava damage by 10%. Austerity: monster area and spray spells hit you for damage / (1 + 1% per skill point)."
	Game.SkillDesExpert[const.Skills.Perception]= "Reduces traps and lava damage by 30%. Austerity: monster area and spray spells 25% less, then / (1 + 1% per skill point)."
	Game.SkillDesMaster[const.Skills.Perception]= "Reduces traps and lava damage by 50%. Austerity: monster area and spray spells 40% less, then / (1 + 1% per skill point)."
	Game.SkillDesGM[const.Skills.Perception]= "Reduces traps and lava damage by 70%. Austerity: monster area and spray spells 50% less, then / (1 + 1% per skill point)."
end

--open time at 5 instead of 6
function events.GameInitialized2()
	baseOpenTimes={}
	baseCloseTimes={}
	for i =0,Game.Houses.High do
		if Game.Houses[i].OpenHour==6 then
			Game.Houses[i].OpenHour=5
		end
		baseOpenTimes[i]=Game.Houses[i].OpenHour
		baseCloseTimes[i]=Game.Houses[i].CloseHour
	end
end
--challenge mode always open
function events.LoadMap()
	if vars.ChallengeMode then
		for i =0,Game.Houses.High do
			Game.Houses[i].OpenHour=0
			Game.Houses[i].CloseHour=0
		end
		Game.NPC[1177].EventB=0
	else
		for i =0,Game.Houses.High do
			Game.Houses[i].OpenHour=baseOpenTimes[i]
			Game.Houses[i].CloseHour=baseCloseTimes[i]
		end
		Game.NPC[1177].EventB=1418
	end
end

--training centers bolster
function events.BeforeNewGameAutosave()
	vars.trainings = {0, 0, 0}
end

function events.BeforeLoadMap(wasInGame)
	if not wasInGame then
		vars.trainings = vars.trainings or {vars.MMLVL[1], vars.MMLVL[2], vars.MMLVL[3]}
	end
end

function events.CalcTrainingTime(t)
	if Game.CurrentPlayer==0 then
		currentWorld=TownPortalControls.MapOfContinent(Map.MapStatsIndex) 
		vars.trainings[currentWorld]=vars.trainings[currentWorld]+1
	end	
	--reduced training time
	t.Time=const.Day*2
	if vars.ChallengeMode then
		t.Time=0
	end
end
local trainingCenters={
	[1]={1,2,3,4,5,6},
	[2]={7,8,9,10,11,12,13,14,15,16},
	[3]={20,21,22,23,24,25,26,27,28,29}
}
function events.GameInitialized2()
	baseTrainers={}
	for i=1,29 do
		baseTrainers[i]=Game.HouseRules.Training[i].Quality
		if baseTrainers[i]==-1 then
			baseTrainers[i]=2750
		end
		baseTrainers[i]=math.max(baseTrainers[i], 10)
	end
end

function events.Action(t)
	if vars.insanityMode then
		RunNextTick(function()
			if Game:GetCurrentHouse() then
				local house=Game.Houses[Game:GetCurrentHouse()]
				if house.Type==30 then
					local id=Game.CurrentPlayer
					if id>=0 and id<=Party.High then
						local lvl=Party[id].LevelBase
						house.Val=estimateSkill(lvl)+4
					end
				end
			end
		end)
	end
end

function events.LoadMap()
	local currentWorld=TownPortalControls.MapOfContinent(Map.MapStatsIndex)
	if currentWorld==4 then return end
	local bolster=0
	for i=1,3 do 
		if i~=currentWorld then
			bolster=bolster+vars.trainings[i]
		end
	end
	for i=1,#trainingCenters[currentWorld] do
		Game.HouseRules.Training[trainingCenters[currentWorld][i]].Quality=round(baseTrainers[trainingCenters[currentWorld][i]]^1.5/20)*10
		if vars.madnessMode then
			Game.HouseRules.Training[trainingCenters[currentWorld][i]].Quality=round(baseTrainers[trainingCenters[currentWorld][i]]^1.5/10)*10
		end
	end
end

--minotaurs equipping axes offhand
--[[requires master for 2h axes, expert for 1h axes (so I expect people starting with 2h axes, then 2h axes+single axe, then double 2h axes.
function events.Action(t)
	if t.Action==133 then
		local pl=Party[Game.CurrentPlayer]
		local race=Game.CharacterPortraits[Party[Game.CurrentPlayer].Face].Race
		if race==const.Race.Minotaur then
			local it=Mouse.Item
			local txt=it:T()
			if txt.Skill==const.Skills.Axe then
				local s,m = SplitSkill(pl.Skills[const.Skills.Axe])
				if m<2 then return end --requires expert axe
				if txt.EquipStat==0 then
					local s,m = SplitSkill(pl.Skills[const.Skills.Dagger])
					if m<2 then
						pl.Skills[const.Skills.Dagger]=JoinSkill(s,2)
					end
					txt.Skill=2
					RunNextTick(function()
						txt.Skill=3
					end)
				elseif txt.EquipStat==1 and m>=3 then
					local s,m = SplitSkill(pl.Skills[const.Skills.Dagger])
					if m<2 then
						pl.Skills[const.Skills.Dagger]=JoinSkill(s,2)
					end
					txt.Skill=2
					txt.EquipStat=0
					RunNextTick(function()
						txt.Skill=3
						txt.EquipStat=1
					end)
				end
			end
		end
	end
end
]]
--[[
function events.Tick()
	if Game.CurrentScreen==7 or Game.CurrentScreen==15 then
		if Game.CurrentPlayer<0 or Game.CurrentPlayer>Party.High then return end
		local pl=Party[Game.CurrentPlayer]
		local race=Game.CharacterPortraits[Party[Game.CurrentPlayer].Face].Race
		if race==const.Race.Minotaur and (pl.Class<34 or pl.Class>37) then
			local s,m = SplitSkill(pl.Skills[3])
			if m>=2 then
				for i=1,#oneHandedAxes do
					txt=Game.ItemsTxt[oneHandedAxes[i] ]
					txt.Skill=2
					txt.EquipStat=0
				end
				for i=1,#twoHandedAxes do
					txt=Game.ItemsTxt[twoHandedAxes[i] ]
					txt.Skill=3
					txt.EquipStat=0
				end
			end
			if m>=3 then
				for i=1,#twoHandedAxes do
					txt=Game.ItemsTxt[twoHandedAxes[i] ]
					txt.Skill=2
					txt.EquipStat=0
				end
			end
			local daggerSkill=pl.Skills[2]=1024
			minotaurDetected=true
		elseif race~=const.Race.Minotaur and minotaurDetected then
			for i=1,#oneHandedAxes do
				txt=Game.ItemsTxt[oneHandedAxes[i] ]
				txt.Skill=3
				txt.EquipStat=0
			end
			for i=1,#twoHandedAxes do
				txt=Game.ItemsTxt[twoHandedAxes[i] ]
				txt.Skill=3
				txt.EquipStat=1
			end
			minotaurDetected=false
		end
	elseif minotaurDetected then
		for i=1,#oneHandedAxes do
			txt=Game.ItemsTxt[oneHandedAxes[i] ]
			txt.Skill=3
			txt.EquipStat=0
		end
		for i=1,#twoHandedAxes do
			txt=Game.ItemsTxt[twoHandedAxes[i] ]
			txt.Skill=3
			txt.EquipStat=1
		end
		minotaurDetected=false
	end
end

function events.CanWearItem(t)
	local race=Game.CharacterPortraits[Party[t.PlayerId].Face].Race
	if race==const.Race.Minotaur then
		local id=Mouse.Item.Number
		if table.find(oneHandedAxes, id) or table.find(twoHandedAxes, id) then
			return
		end
		if Mouse.Item:T().Skill==2 then
			t.Available=false
		end
	end
end
]]

--temporary skill for one equip action, restoring the EXACT raw value.
--Never nest two of these on one skill in one action -- MawCore/NOTES.md
function tempSkillForEquip(pl, skillId, level, mastery)
	local saved=pl.Skills[skillId]
	pl.Skills[skillId]=JoinSkill(level, mastery)
	RunNextTick(function()
		pl.Skills[skillId]=saved
	end)
end

--halberds need Spear to equip: Axe-only players get Novice Spear for the action
function events.Action(t)
	if t.Action==133 then
		local id=Game.CurrentPlayer
		if id<0 or id>Party.High then
			Game.CurrentPlayer=0
			id=0
		end
		local pl=Party[id]
		local it=Mouse.Item
		if it and it.Number>0 and table.find(halberdItems, it.Number)
				and pl.Skills[const.Skills.Spear]==0 and pl.Skills[const.Skills.Axe]>0 then
			tempSkillForEquip(pl, const.Skills.Spear, 1, 1)
		end
	end
end

--list of 2h axes and 1h axe
function events.GameInitialized2()
	oneHandedAxes={}
	twoHandedAxes={}
	for i=1, Game.ItemsTxt.High do
		txt=Game.ItemsTxt[i]
		if txt.Skill==3 then
			if txt.EquipStat==1 then
				table.insert(twoHandedAxes,i)
			else
				table.insert(oneHandedAxes,i)
			end
		end
	end
	
end

--HORIZONTAL SKILL PROGRESSION
--online
local normalCosts={0,1000,4000,20000}
local doomCosts={0,2000,10000,50000}
local insanityCost={0,10000,50000,250000}
local madnessCost={0,15000,300000,1250000}

--callers gate on horizontalSkills before getting here, hence no skill argument
local function getReqAndCost(mastery, player)
	local pl = Party[player or Game.CurrentPlayer]

	local baseCost
	if vars.madnessMode then
		baseCost = madnessCost[mastery]
	elseif vars.insanityMode then
		baseCost = insanityCost[mastery]
	elseif vars.Mode==2 then
		baseCost = doomCosts[mastery]
	else
		baseCost = normalCosts[mastery]
	end
	local requirements = GetLearningRequirements()[mastery]

	local cost = baseCost
	local playerIndex = pl:GetIndex()
	local oldMasteries = vars.oldPlayerMasteries and vars.oldPlayerMasteries[playerIndex]
	
	for _, skillId in pairs(horizontalSkills) do
		local s, m = SplitSkill(pl.Skills[skillId])
		if (m >= mastery and s ~= 0) or (oldMasteries and oldMasteries[skillId] >= mastery) then
			cost = cost + baseCost
		end
	end
	
	return requirements, cost
end

--the teacher topic the player clicked: the merge keeps several teach texts per
--skill and mastery (Data/Tables/Teacher topics.txt, exposed as Game.TeacherTopics:
--MM6 and MM7 teachers, Blaster, Dodging, Unarmed). 298+3*skill+mastery is only
--MM8's own text, and for Blaster, Dodging and Unarmed it is a roster character's
--join speech
local lastClickedTopic
function events.ClickNPCTopic(topic)
	lastClickedTopic=topic
end

function events.AfterPopulateNPCDialog(t)
	if t.DlgKind ~= "TeachSkill" then return end
	local skill = Game.HouseActionInfo
	if not table.find(horizontalSkills, skill) then return end
	local skillM = Game.HouseTeachMastery

	local textId=298+3*skill+skillM
	local topic=Game.TeacherTopics and lastClickedTopic and Game.TeacherTopics[lastClickedTopic]
	if topic and topic.SId==skill and topic.Mas==skillM-1 then
		textId=topic.Text
	end
	local message=Game.NPCText[textId]
	--the teach texts name the skill requirement and the price in any order, and
	--often other numbers that must stay: a stat threshold ("Endurance of 50"), "fire
	--2 arrows", a second skill. Every number of 100 or more is the price. The
	--requirement is the digit group equal to the vanilla requirement - NOT the
	--current one, but the number baked into the text - or failing that the first
	--number up to 12 (texts say 8, 9 and 12 too). A text that lacks one of the two
	--(some MM6/MM7 ones, Blaster) gets both on a line of its own.
	local digits={}
	for d in message:gmatch("%d+") do
		digits[#digits+1]=d
	end
	local reqDigits=tostring(learningRequirementsNormal[skillM])
	if not table.find(digits, reqDigits) then
		reqDigits=nil
		for _, d in ipairs(digits) do
			if tonumber(d)<=12 then
				reqDigits=d
				break
			end
		end
	end
	local function printMessage(player)
		local req,cost=getReqAndCost(skillM, player)
		local reqDone, costDone=false, false
		local text=message:gsub("%d+", function(d)
			if tonumber(d)>=100 then
				costDone=true
				return tostring(cost)
			end
			if d==reqDigits and not reqDone then
				reqDone=true
				return tostring(req)
			end
		end)
		if not (reqDone and costDone) then
			text=text .. "\n\nYou need at least " .. req .. " skill and " .. cost .. " gold."
		end
		Message(text)
	end
	local function charChanged(t)
		if t.Action~=110 then return end
		printMessage(t.Param-1)
	end
	events.Action=charChanged
	local function clearMessage(t)
		if t.Action~=113 then return end
		events.Remove("Action", clearMessage)
		events.Remove("Action", charChanged)
	end
	events.Action=clearMessage
	printMessage()
end
function events.CanTeachSkillMastery(t)
	if not table.find(horizontalSkills, t.Skill) then return end

	if not t.Allow then return end

	local req,cost = getReqAndCost(t.Mastery)

	if not req then return end
	local skill=SplitSkill(Party[Game.CurrentPlayer].Skills[t.Skill])
	if skill<req then
		t.Allow=false
		t.Text=Game.NPCText[128]
		return
	end

	if not cost then return end
	t.Cost=cost
	if Party.Gold<cost then
		t.Allow=false
		t.Text=Game.NPCText[125]
	else
		t.Text=t.Text:gsub("%d+", "%%d"):format(cost)
	end
end
--reset and store masteries for free progression
--ask confirmation and instructions for true nightmare mode
function horizontalModeMasteries()
	if Game.freeProgression then
		vars.freeProgression=true
	end
	if not Game.freeProgression and vars.freeProgression then --detect difficulty change, from free to horizontal, remove and store
		vars.freeProgression=false
		vars.storedMasteries=vars.storedMasteries or {}
		for i=0,Party.PlayersArray.High do
			local pl=Party.PlayersArray[i]
			vars.storedMasteries[i]=vars.storedMasteries[i] or {}
			for v=0,23 do
				local s,m = SplitSkill(pl.Skills[v])
				local requirements=GetLearningRequirements(v)
				while m>0 and s<requirements[m] do
					vars.storedMasteries[i][v]=vars.storedMasteries[i][v] or 0
					vars.storedMasteries[i][v]=math.max(vars.storedMasteries[i][v],m)
					m=m-1
					pl.Skills[v]=JoinSkill(s,m)
				end
			end
		end
	end
	if Game.freeProgression and vars.storedMasteries then
		for i=0,Party.PlayersArray.High do
			local pl=Party.PlayersArray[i]
			vars.storedMasteries[i]=vars.storedMasteries[i] or {}
			for v=0,23 do
				if vars.storedMasteries[i][v] then
					local s,m = SplitSkill(pl.Skills[v])
					pl.Skills[v]=JoinSkill(s,math.max(vars.storedMasteries[i][v],m))
				end
			end
		end
		vars.storedMasteries=nil
	end
end

function events.Action(t)
	horizontalModeMasteries()
end

--restore masteries 

function events.CanRepairItem(t)
	local requiredSkill=t.Item:T().IdRepSt
	local maxRepairSkill=0
	for i=0, Party.High do
		local s,m=SplitSkill(Party[i]:GetSkill(const.Skills.Repair))
		if s*m>maxRepairSkill then
			maxRepairSkill=s*m
		end		
	end
	if maxRepairSkill>requiredSkill then
		t.CanRepair = true
	end
end

local check=true
function events.GetMerchantTotalSkill(t)
	local maxMerchantSkill=0
	for i=0, Party.High do
		local s,m=SplitSkill(Party[i]:GetSkill(const.Skills.Merchant))
		local tot = s*m
		local glamour=Party[i].SpellBuffs[24]
		if glamour.ExpireTime>=Game.Time then
			tot = tot + glamour.Skill*glamour.Power
			if glamour.Skill==4 then
				tot=100
			end
		end
		if tot>maxMerchantSkill then
			if m>=4 or tot>=45 then
				maxMerchantSkill=100
			else
				maxMerchantSkill=tot
			end
		end
			
	end
	t.Result=7+maxMerchantSkill
end

function events.CanIdentifyItem(t)
	local requiredSkill=t.Item:T().IdRepSt
	local maxIdentifySkill=0
	for i=0, Party.High do
		local s,m=SplitSkill(Party[i]:GetSkill(const.Skills.IdentifyItem))
		if s*m>maxIdentifySkill then
			maxIdentifySkill=s*m
		end		
	end
	if maxIdentifySkill>requiredSkill then
		t.CanIdentify = true
	end
end

function events.GetDisarmTrapTotalSkill(t)
	local maxDisarmSkill=0
	for i=0, Party.High do
		local s,m=SplitSkill(Party[i]:GetSkill(const.Skills.DisarmTraps))
		if s*m>maxDisarmSkill then
			maxDisarmSkill=s*m
		end		
	end
	t.Result = maxDisarmSkill
end

function events.CanIdentifyMonster(t)
	local lvl=0
	for i=0,Party.High do
		lvl=Party[i].LevelBase+lvl
	end
	lvl=lvl/Party.Count
	requiredSkill=(t.Monster.Level-lvl)
	local maxS=0
	local maxM=0
	t.AllowNovice = false
	t.AllowExpert = false
	t.AllowMaster = false
	t.AllowSpells = false
	t.AllowGM = false
	for i=0, Party.High do
		local s,m=SplitSkill(Party[i]:GetSkill(const.Skills.IdentifyMonster))
		local s1=SplitSkill(Party[i].Skills[const.Skills.IdentifyMonster])
		if s1>0 then
			if s*m>maxS then
				maxS=s*m
			end
			if m>maxM then
				maxM=m
			end
		end
	end
	if maxS>=requiredSkill or maxM==4 then
		if maxM>=1 then
			t.AllowNovice = true
		end
		if maxM>=2 then
			t.AllowExpert = true
		end
		if maxM>=3 then
			t.AllowMaster = true
			t.AllowSpells = true
		end
		if maxM>=4 then
			t.AllowGM = true
		end
	end
end

local partySharedSkills={24,25,26,29,31,34,37}
MawSoloAutoMasterySkills=partySharedSkills --read by MawCore.TrainerHint (a solo player masters these automatically)
local skillRequirements={1,4,7,10}
function mawTick_SoloMastery()
	--give masteries to solo player
	vars.checkSoloMastery=vars.checkSoloMastery or true
	if vars.checkSoloMastery and Party.High==0 then
		vars.soloMiscMasteries=vars.soloMiscMasteries or {}
		local id=Party[0]:GetIndex()
		vars.soloMiscMasteries[id]=vars.soloMiscMasteries[id] or {}
		for i=1, #partySharedSkills do
			local s, m=SplitSkill(Party[0].Skills[partySharedSkills[i]])
			local m2=0
			for v=1,#skillRequirements do
				if s>=skillRequirements[v] then
					m2=m2+1
				end
			end
			if m2>m then
				vars.soloMiscMasteries[id][partySharedSkills[i]]=vars.soloMiscMasteries[id][partySharedSkills[i]] or 0
				vars.soloMiscMasteries[id][partySharedSkills[i]]=math.max(vars.soloMiscMasteries[id][partySharedSkills[i]], m)
				vars.removeSoloMastery=true
			end
			Party[0].Skills[partySharedSkills[i]]=JoinSkill(s,m2)
		end
		vars.checkSoloMastery=false--set to true when learning allocating skill points
	end 
	
	--remove masteries when no longer solo
	vars.removeSoloMastery=vars.removeSoloMastery or true
	if vars.removeSoloMastery and Party.High>0 then
		for i=0,Party.PlayersArray.High do
			vars.soloMiscMasteries=vars.soloMiscMasteries or {}
			if vars.soloMiscMasteries[i] then
				for key, value in pairs(vars.soloMiscMasteries[i]) do
					local s,m=SplitSkill(Party.PlayersArray[i].Skills[key])
					Party.PlayersArray[i].Skills[key]=JoinSkill(s,value)
				end
				vars.soloMiscMasteries[i]=nil
			end
		end
		vars.removeSoloMastery=false
	end	
end

--new cover skill
function events.GameInitialized2()
	local coverSkill=50
	Skillz.new_armor(coverSkill)
	Skillz.setName(coverSkill, "Cover")
	Skillz.setDesc(coverSkill, 1, "Cover Skill is a defensive prowess enabling a character to shield allies by intercepting incoming damage. This ability strategically positions the user as the primary target of enemy onslaughts, thereby protecting teammates who are more susceptible to damage.\n\nGrants 10 plus 1% chance per skill point to Cover an ally, up to 40%, however, something might happen once at max level...\n\n\nPress P to enable/disable\n")
	Skillz.setDesc(coverSkill, 2, "Allow use to Cover Physical damage\n")
	Skillz.setDesc(coverSkill, 3, "Allow use to Cover Projectiles damage")
	Skillz.setDesc(coverSkill, 4, "Allow use to Cover Spells damage")
	Skillz.setDesc(coverSkill, 5, "Attacking will increase you next Cover chance by 15%")
	Skillz.learn_at(coverSkill, 30)
end

-- COVER SKILL
function mawTick_MiscSkillsUI()
	if Game.CurrentCharScreen==101 and Game.CurrentScreen==7 then
		local index=Game.CurrentPlayer
		if index<0 or index>Party.High then return end
		local pl=Party[index]
		if index>=0 and index<=Party.High then
			local skills={50,53,51}
			local txt="Misc"
			for i=1,#skills do
				if Skillz.get(pl,skills[i])>0 then
					if i~=3 or (not skills[1]) then
						txt="\n" .. txt
					end
				else
					skills[i]=false
				end
			end
			Game.GlobalTxt[143]=txt
			
			local noarmor=true
			for i=8, 11 do
				local s=pl.Skills[i]
				if s>0 then
					noarmor=false
				end
			end
			if noarmor then
				Game.GlobalTxt[143]="Misc"
			end
			if Skillz.get(pl,50)>0 and Skillz.get(pl,51)>0 then
				Game.GlobalTxt[143]="\n" .. Game.GlobalTxt[143]
			end
		end	
		if not vars.covering then
			vars.covering={}
			for i=0,4 do
				vars.covering[i]=true
			end
		end
		if not vars.manaShield then
			vars.manaShield={}
			for i=0,4 do
				vars.manaShield[i]=true
			end
		end
		-- cover / mana shield / retaliation tooltip text moved to
		-- Scripts/Modules/MawCore/SkillTooltip.lua (SKILL_TOOLTIPS.md)
		
	end
end
function events.KeyDown(t)
	if t.Key==const.Keys.P then
		if Game.CurrentCharScreen==101 and Game.CurrentScreen==7 then
			vars.covering=vars.covering or {}
			if vars.covering[Game.CurrentPlayer] then
				vars.covering[Game.CurrentPlayer]=false
				Game.ShowStatusText("Cover Disabled")
			else
				vars.covering[Game.CurrentPlayer]=true
				Game.ShowStatusText("Cover Enabled")
			end
		end
	end
	if t.Key==const.Keys.M then
		if Game.CurrentCharScreen==101 and Game.CurrentScreen==7 then
			vars.manaShield=vars.manaShield or {}
			local slot=Game.CurrentPlayer
			local s, m=SplitSkill(Skillz.get(Party[slot], 51))
			if s<=0 or not vars.AusterityMode then
				--no skill yet, or outside Austerity: plain on/off as before
				if vars.manaShield[slot] then
					vars.manaShield[slot]=false
					Game.ShowStatusText("Mana Shield Disabled")
				else
					vars.manaShield[slot]=true
					Game.ShowStatusText("Mana Shield Enabled")
				end
			else
				--cycle 0%, 25%, 50%... up to the most the mastery allows; the top step is stored
				--as true so it follows the mastery when it goes up
				local nxt=manaShieldNextShare(slot, m)
				local max=manaShieldMaxShare(m)
				if nxt<=0 then
					vars.manaShield[slot]=false
					Game.ShowStatusText("Mana Shield Disabled")
				else
					vars.manaShield[slot]=(nxt>=max-0.001) or nxt
					local lethal=(vars.AusterityMode and m>=4) and " + lethal hits" or ""
					Game.ShowStatusText("Mana Shield absorbs " .. round(nxt*100) .. "%" .. lethal .. " (max " .. round(max*100) .. "%)")
				end
			end
		end
	end
	if t.Key==const.Keys.R then
		if Game.CurrentCharScreen==101 and Game.CurrentScreen==7 then
			local pl=Party[Game.CurrentPlayer]
			local id=pl:GetIndex()
			if table.find(elementalistClass, Party[Game.CurrentPlayer].Class) then
				if vars.disableRotation and vars.disableRotation[id] then
					vars.disableRotation[id]=false
					Game.ShowStatusText("Elementalist Rotation Enabled")
				else
					vars.disableRotation=vars.disableRotation or {}
					vars.disableRotation[id]=true
					Game.ShowStatusText("Elementalist Rotation Disabled")
				end
				checkSkills(Game.CurrentPlayer)
			end
		end
	end
end
--[[
function events.LoadMap()
	for i=0,Party.High do
		local pl=Party[i]
		local s,m=SplitSkill(Skillz.get(pl,51))
		if s>32 then 
			for i=33,s do
				pl.SkillPoints=pl.SkillPoints+i
			end
			Skillz.set(pl,51,JoinSkill(32,m))
		end
	end
end
]]
--coverBonus now lives in MawCore/DamageState.lua

		
function events.CanIdentifyItem(t)
	for k,v in pairs(vars.NPCFollowers) do
		if Game.NPC[v].Profession == 4 then
			t.CanIdentify = true
		end
	end
end

--fix for "yo" text
function events.Action()
	Game.NPCText[128]="You don't meet the requirements, and cannot be taught until you do."	
end

--[[running
function events.KeyDown(t)
	if t.Key ==18 then
		running=true
	end
	if running and t.Key==67 then
		sliding=true
	end
end
function events.KeyUp(t)
	if t.Key ==18 then
		running=false
	end
	if t.Key==67 then
		sliding=false
	end
end

function events.Tick()
	if not sliding then
		lockMovementX=nil
		lockMovementY=nil
		lockMovementZ=nil
	end
	if running and not sliding then
		vars.lastX=vars.lastX or Party.X
		vars.lastY=vars.lastY or Party.Y
		push1=(Party.X-vars.lastX)
		push2=(Party.Y-vars.lastY)
		Party.X=Party.X+ push1*0.5
		Party.Y=Party.Y+ push2*0.5
	end
	if running and sliding then
		Party.X=vars.lastX+ push1*1.5
		Party.Y=vars.lastY+ push2*1.5
	end
	vars.lastX=Party.X
	vars.lastY=Party.Y
end
]]

--racial skills

function events.GameInitialized2()
	local MAWRacialSkills={
		[const.Race.Human]={
			[const.Skills.Leather]=3,
			[const.Skills.Chain]=3,
			[const.Skills.Plate]=3,
			[const.Skills.Shield]=3,
		},
		[const.Race.Vampire]={},
		[const.Race.Minotaur]={
			[const.Skills.Axe]=3,
		},
		[const.Race.Troll]={
			[const.Skills.Regeneration]=3,
			[const.Skills.Mace]=3,
			[const.Skills.Staff]=3,
		},
		[const.Race.Dragon]={},
		[const.Race.Undead]={},
		[const.Race.Elf]={
			[const.Skills.Bow]=3,
			[const.Skills.Spear]=3,
			[const.Skills.Meditation]=3,
		},
		[const.Race.DarkElf]={
			[const.Skills.Bow]=3,
			[const.Skills.Spear]=3,
			[const.Skills.Meditation]=3,
		}, 
		[const.Race.Goblin]={
			[const.Skills.Sword]=3,
			[const.Skills.Mace]=3,
			[const.Skills.Dagger]=3,
			[const.Skills.Leather]=3,
		},
		[const.Race.Dwarf]={
			[const.Skills.Shield]=3,
			[const.Skills.Bodybuilding]=3,
		},
		[const.Race.Zombie]={},
	}

	function events.GetSkill(t)
		local pl=t.Player
		local race=Game.CharacterPortraits[pl.Face].Race
		if MAWRacialSkills[race][t.Skill] then
			local baseSkill=SplitSkill(pl.Skills[t.Skill])
			t.Result=t.Result+ MAWRacialSkills[race][t.Skill] + math.floor(baseSkill/10)
		end
	end
end

--fix cover when starting new Game
function events.BeforeNewGameAutosave()
	vars.needToFixCover=true
end

function events.BeforeLoadMap(wasInGame)
	if wasInGame or vars.needToFixCover == nil then
		return
	end
	vars.needToFixCover=nil

	for i=0,Party.PlayersArray.High do
		pl=Party.PlayersArray[i]
		Skillz.set(pl,50,0)
		Skillz.set(pl,51,0)
		Skillz.set(pl,52,0)
	end
end

--mana shield
function events.GameInitialized2()
	local manaSkill=51
	Skillz.new_armor(manaSkill)
	Skillz.setName(manaSkill, "Mana Shield")
	Skillz.setDesc(manaSkill, 1, "Mana shield consume mana to reduce damage when an hit would take you below a certain threshold.\n\nIf available, Expert, Master and Grandmaster is learned at skill 6-12-20 (8-20-32 in insanity mode).\n\nMastery increase its mana efficience.\n")
	Skillz.setDesc(manaSkill, 2, "Absorb up to 25% damage")
	Skillz.setDesc(manaSkill, 3, "Absorb up to 50% damage")
	Skillz.setDesc(manaSkill, 4, "Absorb up to 75% damage")
	Skillz.setDesc(manaSkill, 5, "All damage is absorbed by mana (Austerity: 75%, and all of a hit that would take you to 0 HP or below)")
	Skillz.learn_at(manaSkill, 3) --alchemy shop
end

--Enlightenment
function events.GameInitialized2()
	local Enlightenment=52
	Skillz.new_magic(Enlightenment)
	Skillz.setName(Enlightenment, "Enlightenment")
	Skillz.setDesc(Enlightenment, 1, "Unlock the true potential of your mana reserves with Enlightenment, a transformative skill that increases your mana pool and reduces mana reserved by buffs, empowering you to cast more freely and frequently.\n\nThe cost of buffs is divided by the amount of mana you gain per level. As you reach higher mastery levels, the divisor increases, but your total mana pool remains the same.\n\nIf available, Expert, Master and Grandmaster is learned at skill 6-12-20.\n")

	for mastery=1,4 do
		Skillz.setDesc(Enlightenment, mastery+1, string.format(
			"Mana is increased by %s%% per skill level, cost divisor increased by %s",
			MawCore.Formulas.enlightenmentManaPerSkill[mastery], mastery/2))
	end
	Skillz.learn_at(Enlightenment, 3) --alchemy shop
end

--RETALIATION
function events.GameInitialized2()
	local Retaliation=53
	Skillz.new_armor(Retaliation)
	Skillz.setName(Retaliation, "Retaliation")
	Skillz.setDesc(Retaliation, 1, "After mastering the art of covering, you have become capable delivering deadly counter attacks to those who dare try harm your allies. Retaliation has a 1% per skill point chance to activate after successfully covering an ally.\n\nExpert, Master and Grandmaster are learned automatically at skill 12, 30 and 50.\n")
	Skillz.setDesc(Retaliation, 2, "Your next attack deals additional damage, multiplied by skill level")
	Skillz.setDesc(Retaliation, 3, "Your next attack recovery time is reduced by 30%")
	Skillz.setDesc(Retaliation, 4, "Your next attack has a 25% chance to stun the enemy for 2 seconds")
	Skillz.setDesc(Retaliation, 5, "Retaliation can stack up to 3 times, allowing to consume all the stacks in 1 single powerful hit")
end

--Regeneration and Meditation
function events.GameInitialized2()
	local F=MawCore.Formulas
	Skillz.setDesc(30, 2, "Increases hit points regained over time")
	Skillz.setDesc(28, 2, "Increases spell points regained over time")
	for mastery=2,4 do
		local hp=string.format("+%s%% effect of skill", round((F.hpRegenRate[mastery]/F.hpRegenRate[1]-1)*100))
		if mastery==4 then
			hp="Increase your regeneration by 1% per every 1% of hp lost"
			if F.hpRegenRate[4]~=F.hpRegenRate[3] then
				hp=string.format("+%s%% effect of skill. ", round((F.hpRegenRate[4]/F.hpRegenRate[1]-1)*100)) .. hp
			end
		end
		Skillz.setDesc(30, mastery+1, hp)
		Skillz.setDesc(28, mastery+1, string.format("+%s%% effect of skill", round((F.spRegenRate[mastery]/F.spRegenRate[1]-1)*100)))
	end
end

--disable arrows
function events.GameInitialized2()
	if disableBow then
		for i=0, Game.CharacterPortraits.High do
			local por = Game.CharacterPortraits[i]
			if por.Race == const.Race.Dragon then
				por.DefAttackR = 0
			end
		end
	end
end
function events.ArrowProjectile(t)
	if disableBow then
		t.ObjId=0
	end
end

function events.PlaySound(t)
	if disableBow and t.Sound==71 then
		t.Sound=83
	end
end

function events.KeyDown(t)
	if vars then 
		vars.lastUnstuck=vars.lastUnstuck or 0
		if Game.CurrentScreen==0 and t.Key==const.Keys.L and Game.Time>vars.lastUnstuck then
			Party.Z=Party.Z+100
			vars.lastUnstuck=Game.Time+const.Minute*5
		end
	end
end

-- === MAW HOTFIX: sécuriser la globale `pl` pour éviter "attempt to index global 'pl' (a nil value)" ===
do
  -- fabrique un "dummy player" inoffensif si on n'a personne sous la main
  local __MAW_DUMMY_PL = setmetatable({}, {
    __index = function(self, k)
      if k == "GetIndex"   then return function() return 0 end end
      if k == "IsConscious" then return function() return true end end
      -- valeurs neutres pour tous les autres champs utilisés ailleurs
      return 0
    end
  })

  local function __maw_pick_any_party_member()
    if Party and type(Party.High) == "number" then
      for i = 0, Party.High do
        if Party[i] then return Party[i] end
      end
    end
    return nil
  end

  -- initialise `pl` au chargement si elle est absente
  if rawget(_G, "pl") == nil or type(pl) ~= "table" then
    pl = __maw_pick_any_party_member() or __MAW_DUMMY_PL
  end

  -- gardes simples pour réalimenter `pl` quand un contexte joueur est connu
  function events.GameLoaded()
    if not pl or type(pl) ~= "table" then
      pl = __maw_pick_any_party_member() or __MAW_DUMMY_PL
    end
  end

  function events.LoadMap()
    if not pl or type(pl) ~= "table" then
      pl = __maw_pick_any_party_member() or __MAW_DUMMY_PL
    end
  end

  -- certains hooks passent le joueur ou son index
  function events.Action(t)
    if not t then return end
    if t.Player then
      pl = t.Player
    elseif t.Param2 and Party then
      if t.Param2>=0 and t.Param2<=Party.High then
		pl = Party[t.Param2] 
		else
			pl = pl or __MAW_DUMMY_PL
		end
    elseif not pl then
      pl = __maw_pick_any_party_member() or __MAW_DUMMY_PL
    end
  end

  function events.PlayerCastSpell(t)
    if t and t.Player then
      pl = t.Player
    elseif t and t.PlayerIndex and Party then
      pl = Party[t.PlayerIndex] or pl or __MAW_DUMMY_PL
    elseif not pl then
      pl = __maw_pick_any_party_member() or __MAW_DUMMY_PL
    end
  end

  -- filet de sécu périodique: si `pl` saute, on le remplace
  mawTick_PlFallback=function()
    if not pl or type(pl) ~= "table" then
      pl = __maw_pick_any_party_member() or __MAW_DUMMY_PL
    end
  end
end
-- (SKILL_TOOLTIPS.md); the static Supreme row (35/6) is set in the armsmaster
-- GameInitialized2 above

function GetArmsmasterSupremeRequirement()
	local requirement=20
	if vars.madnessMode then
		requirement=50
	elseif vars.insanityMode then
		requirement=32
	end
	return requirement
end

local meleeSkills={0,1,2,3,4,6}
function events.GetSkill(t)
	if table.find(meleeSkills, t.Skill) then
		local index=t.Player:GetIndex()
		if vars.legendaries and vars.legendaries[index] and table.find(vars.legendaries[index], 33) then
			local base,mastery=SplitSkill(t.Player.Skills[t.Skill])
			t.Result=math.min(t.Result+10, JoinSkill(base*2,mastery))
		end
	end
	if table.find(meleeSkills, t.Skill) then
		local pl=t.Player
		local class=pl.Class
		if class<16 or class>19 then --knights only
			return
		end
		
		local requirement=GetArmsmasterSupremeRequirement()
		
		local s,m=SplitSkill(pl:GetSkill(35))
		local requirementS=SplitSkill(pl.Skills[35])
		local s2,m2=SplitSkill(pl.Skills[t.Skill])
		if requirementS>=requirement and m>=4 then
			t.Result=math.min(t.Result + math.floor(s/10), JoinSkill(s2*2,m2))
		end
	end
	if t.Skill==const.Skills.Learning then
		local index=t.Player:GetIndex()
		if vars.legendaries and vars.legendaries[index] and table.find(vars.legendaries[index], 25) then
			local base,mastery=SplitSkill(t.Player.Skills[t.Skill])
			t.Result=math.min(t.Result+10, JoinSkill(base*2,mastery))
		end
	end
end

function events.LoadMap()
	if not vars.BBFIX then
		vars.BBFIX=true
		for i=0,Party.PlayersArray.High do
			local pl=Party.PlayersArray[i]
			local id=const.Skills.Bodybuilding
			local limit=Skillz.MasteryLimit(pl, id)
			local s,m=SplitSkill(pl.Skills[id])
			pl.Skills[id]=JoinSkill(s,math.min(m,limit))
		end
	end
end

--Tick handlers above run as MawCore scheduler tasks (ms; 0=frame, -1=poke only)
function events.GameInitialized2()
	local every=MawCore.Scheduler.every
	every("skills/homing-projectiles", 0, mawTick_HomingProjectiles)
	every("skills/charge-movement", 0, mawTick_ChargeMovement)
	every("skills/solo-mastery", 1000, mawTick_SoloMastery)
	every("skills/misc-skills-ui", -1, mawTick_MiscSkillsUI)	--poked by stats/label-watch
	every("skills/pl-fallback", 1000, mawTick_PlFallback)
end
