-- Damage.lua -- both damage pipelines: CalcDamageToMonster (30 stages) and
-- CalcDamageToPlayer (8). Stages are the former legacy handlers, close to
-- verbatim, in legacy registration order; zzzzzMaw_Damage.lua registers the
-- two event handlers per playthrough.
--
-- Inventories, deliberate order changes, open items: DAMAGE_PIPELINE.md.
-- Variable scoping and cross-stage state: NOTES.md.

local Damage = {}
MawCore.Damage = Damage

local Formulas = MawCore.Formulas
local DamageState = MawCore.DamageState

local REMOTE_OWNER_BIT = 0x800

-- multiplayer: whether another player's projectiles and area spells can hurt
-- this party at all. Off: their hits on us are cancelled before any effect.
Damage.FRIENDLY_FIRE = false

-- Reflect bookkeeping. These three are read and written only inside this
-- file: a stage sets one, a later stage in the same hit consumes it.
local reflecting = false
local painReflectionHit = false
local reflectedDamage = false

-- ===========================================================================
-- Shared helpers -- one source for ideas duplicated across stages.
-- ===========================================================================

-- the mod's standard weapon damage roll: average of two dice
local function rollDice(lo, hi)
	return round((math.random(lo, hi) + math.random(lo, hi))/2)
end

-- the standard resistance mitigation: halved per 100 effective res.
-- Resistance is taken mod 1000 on purpose: some effects park marker values
-- in the thousands (e.g. the stun spell writes 65000, relying on %1000 -> 0).
local function resDivide(damage, res)
	return damage / 2^((res % 1000)/100)
end

-- legendary perks are stored per player index in vars.legendaries
local function hasLegendary(id, n)
	return vars.legendaries and vars.legendaries[id] ~= nil
		and table.find(vars.legendaries[id], n)
end

-- map affix n, when present, cuts a value by its power%
local function affixCut(value, n)
	local p = getMapAffixPower(n)
	if p then
		return value*(1-p/100)
	end
	return value
end

-- per-player stat tracking, mirrored in vars (save-wide) and mapvars (per map)
local function track(name, id, amount)
	vars[name] = vars[name] or {}
	vars[name][id] = (vars[name][id] or 0) + amount
	mapvars[name] = mapvars[name] or {}
	mapvars[name][id] = (mapvars[name][id] or 0) + amount
end

-- total HP of the party members that are alive
local function partyHPSum()
	local sum = 0
	for i = 0, Party.High do
		if Party[i].Dead == 0 and Party[i].Eradicated == 0 then
			sum = sum + Party[i].HP
		end
	end
	return sum
end

-- party slot (0..Party.High) for a player index, or nil if not in the party
local function slotByIndex(id)
	for i = 0, Party.High do
		if Party[i]:GetIndex() == id then
			return i
		end
	end
end

-- context -- the first stage: resolve the attack context once per hit.
-- WhoHitMonster() (or, when the engine has none, the custom attacker) is
-- stable for the whole event, so every stage reads t.Hit instead of calling
-- it again (the bodies' `data` locals alias t.Hit).
local itemAddOnNext
local function stage_context(t)
	t.Hit = WhoHitMonster()
	if not t.Hit then
		local custom = DamageState.getCustomAttacker()
		if custom then
			t.Hit = custom
			if custom.Player then
				t.ByPlayer, t.PlayerIndex, t.Player = true, custom.PlayerIndex, custom.Player
			end
		end
	end
	t.ItemAddOn = itemAddOnNext
	itemAddOnNext = nil
end

local function stage_puppetZero(t)
	if MawCore.Sync.inGame() and Multiplayer.posessed_by_player(t.MonsterIndex) then
		t.Result = 0
		t.Stop = true
	end
end

-- ===========================================================================
-- Stage bodies, near-verbatim from the legacy files (source noted per stage).
-- ===========================================================================

-- --- Tier 1: was General file-scope (loaded alphabetically) ----------------

-- from Scripts/General/zzClasses.lua:255 -- Seraph melee on-hit heal to the
-- lowest party member (online-aware), healing-done tracking
local function stage_seraphOnHitHeal(t)
	if t.Result==0 then return end
	local data = t.Hit
		if data and data.Player and (data.Player.Class==55 or data.Player.Class==54 or data.Player.Class==53) and t.DamageKind==4 and data.Object==nil then
		local pl=data.Player
		local partyHP=partyHPSum()

		--get body
		local bodyS,bodyM=SplitSkill(pl.Skills[const.Skills.Body])

		--Calculate heal value and apply
		local healValue=(bodyS^1.3*bodyM*2)*damageMultiplier[t.PlayerIndex]["Melee"]
		local personality=pl:GetPersonality()
		healValue=round(healValue*(1+personality/1000))

		local healTarget, lowestHealthPercentage=pickLowestPartyMember()
		
		local percent, partyId, playerId=OnlineLowestHealthPercentage()
		
		if lowestHealthPercentage>0.25 and percent<lowestHealthPercentage then
			SendHeal(partyId, playerId, healValue, pl.Name)
			
			local hp=vars.online.partyHealthMana.Parties[partyId][playerId].HP
			local fhp=vars.online.partyHealthMana.Parties[partyId][playerId].FHP
			
			local healing=math.min(healValue, fhp-hp)
			
			track("healingDone", t.PlayerIndex, healing)
			return
		end
		
		--apply heal
		evt[healTarget].Add("HP",healValue)		
		--bug fix
		if Party[healTarget].HP>0 then
			MawReviveRecovery(Party[healTarget], const.Condition.Unconscious)
			Party[healTarget].Unconscious=0
		end
		local partyHP2=partyHPSum()
		if partyHP2>partyHP and (Party.EnemyDetectorRed or Party.EnemyDetectorYellow) then
			track("healingDone", t.PlayerIndex, partyHP2-partyHP)
		end
	end
end

-- from Scripts/General/zzClasses.lua:1534 -- Elementalist learn-by-casting
-- progression (spellRequirements stays in zzClasses -- its tooltip code
-- reads it too)
local masteryRequired={1,1,1,1,2,2,2,3,3,3,4}
local function stage_elementalistLearning(t)
	if t.Monster.Hostile==false and t.Monster.ShowAsHostile==false then
		return
	end
	local data=t.Hit
	if data and data.Player and data.Object and table.find(elementalistClass, data.Player.Class) and data.Object.Spell<45 and data.Object.Spell>0 then
		local pl=data.Player
		local spell=data.Object.Spell
		local school=math.ceil(spell/11)+11
		vars.elementalistSpells=vars.elementalistSpells or {}
		vars.elementalistSpells[pl:GetIndex()]=vars.elementalistSpells[pl:GetIndex()] or {}
		vars.elementalistSpells[pl:GetIndex()][school]=vars.elementalistSpells[pl:GetIndex()][school] or 0
		
		local tier=spell%11==0 and 11 or spell%11
		local learningBonus=tier^1.5 * t.Monster.Level^0.5
		if not vars.insanityMode then
			learningBonus = learningBonus * Party.Count^0.5
		end
		if table.find(aoespells,spell) and spell~=15 and spell~=24 then
			learningBonus=learningBonus/3
		end
		vars.elementalistSpells[pl:GetIndex()][school]=vars.elementalistSpells[pl:GetIndex()][school] + learningBonus
		local school2=(school-12)*11
		for i=1,11 do
			local spell2= school2+i
			if pl.Spells[spell2]==false then
				local tier=spell2%11==0 and 11 or spell2%11
				local s,m=SplitSkill(pl:GetSkill(school))
				if vars.elementalistSpells[pl:GetIndex()][school]>=spellRequirements[tier] and m>=masteryRequired[tier] then
					if vars.insanityMode and spell2==19 and m<4 then
						pl.Spells[spell2]=false
					else
						pl.Spells[spell2]=true
						Message("Learned " .. Game.SpellsTxt[spell2].Name)
					end
				end
			end
		end		
	end
end

-- from Scripts/General/zzClasses.lua:1649 -- Elementalist: melee/arrow hits
-- reset concentration stacks
local function stage_elementalistStackReset(t)
	local data=t.Hit
	if data and data.Player and (not data.Object or data.Object.Spell==133) then
		local pl=data.Player
		if table.find(elementalistClass, pl.Class) then
			local id=pl:GetIndex()
			vars.eleStacks=vars.eleStacks or {}
			vars.eleStacks[id]=0
		end
	end
end

-- from Scripts/General/zzMaw-Monsters.lua:2236 -- discard the engine's whole
-- calculation ("disable base monster Resistances"): the raw input damage is
-- the pipeline's real starting value
local function stage_engineReset(t)
	t.Result=t.Damage
	local data=t.Hit
	if data and data.Spell==44 then
		t.ProxyUnits=true
	end
end

-- from Scripts/General/zzMaw-Monsters.lua:4475 -- Mode 2 indoor: reveal
-- monsters within 256 of the target
local revealTargets
local function revealAroundTargets()
	local targets=revealTargets
	revealTargets=nil
	for i=0, Map.Monsters.High do
		local mon=Map.Monsters[i]
		local x, y, z=mon.X, mon.Y, mon.Z
		for _, p in ipairs(targets) do
			if (p[1]-x)^2+(p[2]-y)^2+(p[3]-z)^2<65536 then
				mon.ShowOnMap=true
				break
			end
		end
	end
end

local function stage_revealNearby(t)
	if Map.IsIndoor() and vars.Mode==2 then
		if not revealTargets then
			revealTargets={}
			RunNextTick(revealAroundTargets)
		end
		local m=t.Monster
		revealTargets[#revealTargets+1]={m.X, m.Y, m.Z}
	end
end

-- from Scripts/General/zzMaw-Monsters.lua:4548 -- monster-vs-monster damage:
-- attacker's damage/3, divided by phys res
local function stage_monsterVsMonster(t)
	local data=t.Hit
	if data and data.Monster then
		local mon=data.Monster
		local damage=getMonsterDamage(mon)/3 --1/3 of damage
		local damage=round(resDivide(damage, t.Monster.Resistances[4]))
		t.Result=damage
	end
end

-- from Scripts/General/zzMAW-Skills.lua:2248 -- Cover GM flag (read by the
-- cover redirect logic in zzMAW-Skills/zzMaw-Monsters; init stays there)
local function stage_coverFlag(t)
	local data = t.Hit	
	if data and data.Player and t.DamageKind==4 then
		if data.Object==nil then
			local s, m=SplitSkill(Skillz.get(data.Player,50))
			if m>=4 then
				local slot=slotByIndex(t.PlayerIndex)
				if slot then
					DamageState.setCoverBonus(slot)
				end
			end
		end
	end
end

--Death Knight active Dark Grasp (spell 96): how long the debuff it leaves
--lasts, refreshed on every hit. Classes.lua prints it.
local DK_GRASP_DURATION = const.Minute
Damage.dkGraspDuration = DK_GRASP_DURATION
local darkGraspCC = {Debuff = const.MonsterBuff.DamageHalved}

local weaponStun = {
	[const.Skills.Mace]  = {mastery = 3, chanceMult = 0.15, duration = const.Minute*2},
	[const.Skills.Staff] = {mastery = 3, chanceMult = 0.10, duration = const.Minute*2},
}
Damage.weaponStun = weaponStun	--zzMAW-Skills prints these in the skill tooltips
local stunCC = {Debuff = const.MonsterBuff.Paralyze}
local function stage_weaponStun(t)
	if not t.Player then return end
	local data=t.Hit
	if t.DamageKind~=4 or not data or data.Object~=nil then return end
	local it=t.Player:GetActiveItem(1)
	if not it then return end
	local skill=it:T().Skill
	local cfg=weaponStun[skill]
	if not cfg then return end
	local s,m=SplitSkill(t.Player:GetSkill(skill))
	if m<cfg.mastery then return end
	local mon=t.Monster
	local lvl=getMonsterLevel(mon)
	local chance=s/estimateSkill(lvl)*cfg.chanceMult
		*damageMultiplier[t.Player:GetIndex()].Melee/math.min(1+lvl/150,3)
	if chance<=math.random() then return end
	local duration=cfg.duration
	if m==cfg.mastery then
		duration=duration/2
	end
	duration=calcDebuffDuration(mon, stunCC, duration)
	if duration<=0 then return end
	local idx=t.MonsterIndex
	RunNextTick(function()
		if mon.HP~=0 then
			--extend, never cut a longer stun already running
			mon.SpellBuffs[6].ExpireTime=math.max(mon.SpellBuffs[6].ExpireTime, Game.Time+duration)
			MawCore.Sync.monsterBuffChanged(idx, 6)
		end
	end)
end

-- from Scripts/General/zzMAW-Skills.lua:2439 -- clear stun when monster dies
local function stage_stunDeathCleanup(t)
	local mon=t.Monster
	RunNextTick(function()
		if mon.HP==0 then
			mon.SpellBuffs[6].ExpireTime=0
		end
	end)
end

-- from Scripts/General/zzMaw-Spells.lua:973 -- high difficulty: attacking
-- cancels Fly except on allowed maps (flyAllowedMaps stays in zzMaw-Spells,
-- its LoadMap handler also reads it)
local function stage_flyRemoval(t)
	if Game.BolsterAmount>100 or vars.AusterityMode then
		if table.find(flyAllowedMaps,Map.Name) then 
			return
		end
		local data=t.Hit
		local flyTime=Party.SpellBuffs[7].ExpireTime
		if data and data.Player and flyTime>Game.Time then
			Party.SpellBuffs[5].ExpireTime=flyTime
			Party.SpellBuffs[7].ExpireTime=0
		end
	end
end

-- from Scripts/General/zzMaw-Spells.lua:1596 -- Stun spell (34): primes the
-- monster's Earth res/Level for the final division in res-and-retaliation,
-- restores them next tick
local function stage_stunSpellPrime(t)
	local data=t.Hit
	if data and data.Player and data.Object and data.Object.Spell==34 then
		local cc=CCMAP[const.Spells.Stun]
		local mon=t.Monster
		local oldResistance=mon.Resistances[const.Damage.Earth]
		local res=mon.Resistances[const.Damage.Earth]
		local lvl=mon.Level
		local s,m=SplitSkill(t.Player:GetSkill(const.Skills.Earth))
		--Austerity (old CC): resistance counted the way the old bolster did
		local chanceRes=res
		if vars.AusterityMode and oldCCResistance then
			chanceRes=oldCCResistance(mon, const.Damage.Earth)
		end
		local newLevel=calcEffectChance(lvl, chanceRes, s, cc.ChanceMult, mon)
		local hit=(30/(30+newLevel/4))
		--mapping
		hit=affixCut(hit, 13)
		if hit>math.random() and getBossSkill(mon)~="Unstoppable" then
			mon.Resistances[const.Damage.Earth]=0
			mon.Level=0
		else
			mon.Resistances[const.Damage.Earth]=65000
		end
		RunNextTick(function()
			mon.Level=lvl
			mon.Resistances[const.Damage.Earth]=res
		end)
	end
end

-- from Scripts/General/zzMaw-Spells.lua:1812-1845 -- Mass Distortion rebalance
-- by bolster tier
--MASS DISTORSION Handled
--needs separate code to account for all scenario
local massHPMULT={
	[0]=1,
	[50]=1,
	[100]=1,
	[150]=1.4,
	[200]=1.8,
	[300]=3,
	[600]="doom",
}
local function stage_massDistortion(t)
	local data=t.Hit
			local mon=t.Monster
			local lvl=getMonsterLevel(mon)
	if data and data.Player and data.Spell==44 then
		mult=1

		if massHPMULT[Game.BolsterAmount]=="doom" then

			mult=3.33*(1+lvl/75)
			if mon.NameId>=220 and mon.NameId<300 and not vars.AusterityMode then
				mult=mult*2*(1+lvl/80)	--the real level: mon.Level stops at 255
			end
		else
			mult=massHPMULT[Game.BolsterAmount] or 1
		end
		if vars.AusterityMode then
			--bosses get the boss divisor in every difficulty; no (level/250)^2 bonus;
			--never more than 90% of the monster's current HP (proxy units here, like t.Result)
			if mon.NameId>=220 and mon.NameId<300 then
				mult=mult*2*(1+lvl/80)
			end
			mult=mult*4
			t.Result=math.min(t.Result/mult^0.5, 0.9*mon.HP)
		else
			t.Result=t.Result/mult^0.5*math.max(1, (lvl/250)^2)
		end
	end
	
end

-- from Scripts/General/zzMaw-Spells.lua:3191 -- Sparks M+: chain a weaker copy
-- to the closest monster in range
local function stage_sparksChain(t)
	local data = t.Hit
	if data and data.Object and data.Player then
		if data.Object.Spell==18 and data.Object.SpellMastery>1 then
			local monsterIndex=getClosestMonsterInRange(t.Monster,768)
			if monsterIndex~=nil then
				BeginGrabObjects()
				Game.SummonObjects(2060,t.Monster.X,t.Monster.Y,t.Monster.Z+100,0,1)
				local obj=GrabObjects()
				if not obj then return end
				local index=data.Player:GetIndex()
				local id=slotByIndex(index) or 0
				local skill=Party[id].Skills[const.Skills.Air]
				local s, m = SplitSkill(skill)
				obj.Spell=18
				obj.SpellLevel=m
				obj.SpellMastery=data.Object.SpellMastery-1
				obj.SpellSkill=s
				obj.SpellType=18
				obj.TypeIndex=455
				obj.Owner=index*8+4
				obj.Visible=true
				obj.Velocity[0]=3000
				obj.Velocity[1]=3000
				obj.Velocity[2]=3000
				obj.Target=3+8*monsterIndex
			end
		end
	end
end

-- the stat rows bake the might multiplier at PLAYER level (stat screen);
-- real hits swap the level term to the monster's level
local function mightLevelSwap(pl, mon)
	if not mon then return 1 end
	local might=pl:GetMight()
	return (1+GetMightDamageMultiplier(might, safeGetMonsterLevel(mon)))
		/(1+GetMightDamageMultiplier(might, pl.LevelBase))
end

local function isCarnageHit(data)
	return data and data.Object and data.Object.Spell == 133 and data.Object.Item and data.Object.Item.Bonus2 == 3
end

-- Austerity: from Bow Master on, each of the two arrows does 25% less (weapon and enchants)
local function austerityArrowMult(pl, data)
	if not (vars.AusterityMode and pl and data and data.Object) then
		return 1
	end
	local spell = data.Object.Spell
	if spell ~= 133 and spell ~= 134 then
		return 1
	end
	local _, m = SplitSkill(pl:GetSkill(const.Skills.Bow))
	return m >= const.Master and MawCore.Formulas.austerityDoubleArrowMult or 1
end

local function hitSpeedMult(data, pl, id)
	if not data then
		return 1
	end
	local obj = data.Object
	local weapon
	if obj == nil or data.Spell == 135 then
		weapon = "Melee"
	elseif obj.Spell == 133 then
		weapon = "Ranged"
	elseif obj.Spell > 0 then
		if not (table.find(dkClass, pl.Class) or table.find(assassinClass, pl.Class)) then
			return Formulas.ascensionRecoveryMult(SplitSkill(pl:GetSkill(const.Skills.Learning)))
		end
		weapon = "Melee"
	end
	local speed = damageMultiplier and damageMultiplier[id]
	return weapon and speed and speed[weapon] or 1
end

local explosionSkips = {
	[const.AIState.Dying] = true,
	[const.AIState.Dead] = true,
	[const.AIState.Removed] = true,
	[const.AIState.Summoned] = true,
	[const.AIState.Invisible] = true,
}
local carnageCount = {}

local function carnageTargets(obj)
	local ptr = obj["?ptr"]
	if carnageCount.ptr == ptr and carnageCount.time == Game.Time then
		return carnageCount.n
	end
	local radius = MawCore.Engine.Addr.ExplosionRadius
	local online = MawCore.Sync.inGame()
	local n = 0
	for i = 0, Map.Monsters.High do
		local mon = Map.Monsters[i]
		if not explosionSkips[mon.AIState]
			and mon.SpellBuffs[const.MonsterBuff.Stoned].ExpireTime <= 0
			and mon.SpellBuffs[const.MonsterBuff.Paralyze].ExpireTime <= 0
			and not (online and Multiplayer.posessed_by_player(i)) then
			local dx, dy = mon.X - obj.X, mon.Y - obj.Y
			local dz = mon.Z + math.floor(mon.BodyHeight/2) - obj.Z
			local r = radius + mon.BodyRadius
			if dx*dx + dy*dy + dz*dz < r*r then
				n = n + 1
			end
		end
	end
	carnageCount.ptr, carnageCount.time, carnageCount.n = ptr, Game.Time, n
	return n
end

local function carnageHitMult(t)
	local n = math.max(carnageTargets(t.Hit.Object), 1)
	t.CarnageTargets = n
	return math.max(MawCore.Formulas.carnageDamageMult, 1/(n*GetDensityAoeMult()))
end

-- from Scripts/General/zzMaw-Stats.lua:141 -- THE base replacement for
-- melee/bow/blaster hits: recompute from Get(Melee|Ranged)DamageMin/Max,
-- x damageMultiplier (weapon-speed scaling), assassin isolation subtraction,
-- x crit (sets the global `crit` read by track-and-clamp), x0.5 Weak,
-- x carnageDamageMult for carnage arrows (bow bonus2==3)
local function stage_weaponRecompute(t)
  local data = t.Hit
  if not (data and data.Player and (t.DamageKind == 4
    or isCarnageHit(data) and not t.ItemAddOn
    or data.Spell == 135)) then
    return
  end

  local pl = t.Player
  if not pl then return end

  local idx = data.Player:GetIndex()
  if not damageMultiplier or not damageMultiplier[idx] then
    return
  end

  local dmgMult
  local baseDamage, maxDamage, damage
  if (data.Object == nil) or (data.Spell == 135) then
    baseDamage   = pl:GetMeleeDamageMin()
    maxDamage    = pl:GetMeleeDamageMax()
    damage       = rollDice(baseDamage, maxDamage)

    if table.find(assassinClass, pl.Class) and assassinationDamage then
      local isolatedDamageReduction = assassinationDamage(pl, t.Monster, data.Object)
      damage = damage - (isolatedDamageReduction or 0)
    end

    dmgMult = damageMultiplier[idx]["Melee"]
  else
    baseDamage   = pl:GetRangedDamageMin()
    maxDamage    = pl:GetRangedDamageMax()
    damage       = rollDice(baseDamage, maxDamage)

    dmgMult = (damageMultiplier[idx]["Ranged"] or 1)*austerityArrowMult(data.Player, data)
    if table.find(assassinClass, pl.Class) and assassinationDamage then
      assassinationDamage(pl, t.Monster, data.Object)
    end
  end

  t.Result = damage * (dmgMult or 1) * mightLevelSwap(pl, t.Monster)


  local critChance, critMult, success = getCritInfo(pl, false, safeGetMonsterLevel(t.Monster))
  t.HitCritMult = success and critMult or nil
  if success then
    t.Result = t.Result * critMult
	DamageState.setCrit(true)
  end

  if data.Player.Weak and data.Player.Weak > 0 then
    t.Result = t.Result * 0.5
  end
  t.WeaponRoll = t.Result	-- the weapon hit before resistances (Shaman Fire reads it)
  if isCarnageHit(data) then
    t.Result = t.Result * carnageHitMult(t)
  end
end

-- from Scripts/General/zzMaw-Stats.lua:770 -- pain-reflection flag dance
-- (pairs with pstage_damageRecompute below, which consumes the flag)
local function stage_painReflectionFlag(t)
	if reflecting then
		reflecting=false
		return
	end
	if t.Monster.SpellBuffs[19].ExpireTime>=Game.Time then
		painReflectionHit=true
	end
end

-- from Scripts/General/zzMaw-Stats.lua:1105 -- damage-kind remaps, GM-bow
-- min-res pick, GM-spear and legendary 29 damage-taken stacks, then the
-- FINAL division by 2^(res%1000/100). The res it used is left in
-- t.RetaliationRes for the retaliation stage.
local function stage_resAndRetaliation(t)
	local data=t.Hit
	if data and data.Player and data.Spell then
		if data.Spell==const.Spells.Blades then
			t.DamageKind=const.Damage.Phys
		end
	end
	--fix for vampire Lifedrain and Souldrinker
	if data and data.Object and (data.Object.Spell==200 or data.Object.Spell==201) then
		t.DamageKind=const.Damage.Dark
	end
	
	index=table.find(damageKindMap,t.DamageKind)
	local res=t.Monster.Resistances[index]
	if data and data.Object and data.Object.Spell==133 then
		if data and data.Player then
			local it=t.Player:GetActiveItem(2)
			if it then 
			skill=it:T().Skill
				if skill==const.Skills.Bow then
					local s,m=SplitSkill(t.Player.Skills[const.Skills.Bow])
					if m>=4 then
						res=math.min(t.Monster.Resistances[0]%1000, t.Monster.Resistances[4])
					end
				end
			end
		end
	end
	if t.Result==0 then return end
	if not res then res=0 end
	--spear reduction
	if t.Player and data and data.Object==nil and t.DamageKind==4 then
		local it=t.Player:GetActiveItem(1)
		if it then 
			local skill=GetWeaponSkillFor(t.Player, it)
			if skill==const.Skills.Spear then
				local s,m=SplitSkill(t.Player:GetSkill(const.Skills.Spear))
				if m>=4 then
					local id=t.MonsterIndex
					mapvars.spearDamageIncrease=mapvars.spearDamageIncrease or {}
					mapvars.spearDamageIncrease[id]=mapvars.spearDamageIncrease[id] or 0
					local mult=damageMultiplier[t.PlayerIndex]["Melee"]
					local damageIncrease=(3+s*0.03)*mult
					if IsTwoHandedWeapon(it) then
						damageIncrease=damageIncrease*1.5
					end
					mapvars.spearDamageIncrease[id]=mapvars.spearDamageIncrease[id]+damageIncrease
					MawCore.Sync.monsterStackAdded("spearDamageIncrease", id, damageIncrease)
				end
			end
		end
	end
	if t.Player and hasLegendary(t.PlayerIndex, 29) then
		if data and data.Object==nil and t.DamageKind~=4 then goto continue end --disable for melee elemental damage
		if data and table.find(aoespells, data.Spell) and math.random()>0.4 then goto continue end
		local id=t.MonsterIndex
		local F=MawCore.Formulas
		local stack=F.legendary29DamageTaken*hitSpeedMult(data, t.Player, t.PlayerIndex)
		if isCarnageHit(data) then
			stack=stack*F.legendary29CarnageMult
		elseif data and data.Object and data.Object.Spell==133 then
			stack=stack*F.legendary29BowMult
		end
		mapvars.legendaryDamageTaken=mapvars.legendaryDamageTaken or {}
		mapvars.legendaryDamageTaken[id]=(mapvars.legendaryDamageTaken[id] or 0)+stack
		MawCore.Sync.monsterStackAdded("legendaryDamageTaken", id, stack)
	end
	::continue::
	do
		local id=t.MonsterIndex
		local taken=0
		if t.DamageKind==const.Damage.Phys and mapvars.spearDamageIncrease and mapvars.spearDamageIncrease[id] then
			taken=taken+mapvars.spearDamageIncrease[id]
		end
		t.Result=t.Result*(1+taken/100)
	end

	if t.Player and data and data.Object==nil and t.DamageKind==4 and MawArtifactIgnoresPhysRes(t.Player) then
		res=0
	end
	t.RetaliationRes = res
	t.Result = resDivide(t.Result, res)
end


-- --- Tier 2: was GameInitialized2-registered -------------------------------

-- from Scripts/General/zzClasses.lua:855 -- Dragon full damage replacement:
-- melee (fang knockback, SP gain for classes 10/11, own res division) and
-- breath/spell-123 ranged (crit, min-res pick, randomized spread)
local function stage_dragonAttack(t)
	local data=t.Hit
	if data and data.Player and Game.CharacterPortraits[data.Player.Face].Race==const.Race.Dragon then
		local pl=data.Player
		if data.Object==nil then
			local breath = SplitSkill(data.Player:GetSkill(const.Skills.DragonAbility))
			local fang, fangM = SplitSkill(data.Player:GetSkill(const.Skills.Unarmed))
			if breath>=fang and t.Monster.Level>0 then
				local x, y = directionToUnitVector(Party.Direction)
				mult=fang/t.Monster.Level^0.75
				DamageState.addPush({["directionX"]=x, ["directionY"]=y, ["duration"]=60*mult^0.5, ["totalDuration"]=60*mult^0.5, ["totalForce"]=800*mult, ["currentForce"]=800*mult, ["id"]=t.MonsterIndex})
			end
			
			local low=pl:GetMeleeDamageMin()
			local high=pl:GetMeleeDamageMax()
			local damage=rollDice(low, high)*mightLevelSwap(pl, t.Monster)

			--check by damage type
			index=table.find(damageKindMap,t.DamageKind)
			res=t.Monster.Resistances[index]
			if not res then return end
			local gotCrit
			critChance, critMult, gotCrit=getCritInfo(pl,false,getMonsterLevel(t.Monster))
			--assigned, not or'd: a non-crit here clears a previous hit's tag
			DamageState.setCrit(gotCrit)
			if gotCrit then
				damage=damage*critMult
			end
			if pl.Class==10 then
				pl.SP=math.min(pl.SP+10, 60)
			elseif pl.Class==11 then
				pl.SP=math.min(pl.SP+20, 120)
			end
			--apply Damage
			t.Result = resDivide(damage, res)
		elseif t.DamageKind==50 or data.Spell==123 then
			local low=pl:GetRangedDamageMin()
			local high=pl:GetRangedDamageMax()
			local damage=rollDice(low, high)*mightLevelSwap(pl, t.Monster)
			
			local gotCrit
			critChance, critMult, gotCrit=getCritInfo(pl,false,getMonsterLevel(t.Monster))
			--assigned, not or'd: a non-crit here clears a previous hit's tag
			DamageState.setCrit(gotCrit)
			if gotCrit then
				damage=damage*critMult
			end
			if data.Spell==123 then
				local s,m=SplitSkill(t.Player.Skills[const.Skills.DragonAbility])
				local mult=0.85
				if m<=2 then
					mult=0.7
				elseif m>=4 then
					mult=1
				end
				damage=damage*mult
			end
			--randomize
			damage=damage*0.75+(damage*math.random()*0.25)+(damage*math.random()*0.25)
			--resistance
			if t.Monster then
				local res=10000
				local mon=t.Monster
				for i=0,10 do
					if mon.Resistances[i] and mon.Resistances[i]%1000<res then
						res=mon.Resistances[i]%1000
					end
				end
				damage = resDivide(damage, res)
			end
			--apply Damage
			t.Result = damage
		end
	end
end

-- from Scripts/General/zzClasses.lua:972 -- Shaman melee leech + mana restore
local function stage_shamanOnHit(t)
	local data = t.Hit
	if data and data.Player and table.find(shamanClass, data.Player.Class) and t.DamageKind==4 and data.Object==nil and t.Result>0 then	
		local m6=SplitSkill(data.Player.Skills[const.Skills.Mind])
		local m7,bM=SplitSkill(data.Player.Skills[const.Skills.Body])
		
		local FHP=data.Player:GetFullHP()
		local leech=Formulas.bodyLeech(FHP, m7, bM)
		local maxSP=data.Player:GetFullSP()
		data.Player.SP=math.min(data.Player.SP+Formulas.mindLeech(m6), getMaxMana(data.Player))
		
		local id=data.Player:GetIndex()
		
		local healing=math.min(data.Player:GetFullHP()-data.Player.HP, leech)
		if healing>0 then
			track("leechDone", id, healing)
		end
		data.Player.HP=math.min(data.Player.HP+leech, data.Player:GetFullHP())
	end
end

-- from Scripts/General/zzClasses.lua:1133 -- Death Knight: spell-melee damage
-- replacement (DKDamageMult spells), Body leech, dark grasp, on-hit SP regen,
-- slow/paralyze spell effects
local function stage_dkAttack(t)
	local data = t.Hit
	if data and data.Player and table.find(dkClass, data.Player.Class) then
		local pl=data.Player
--this hit's damage; the DKDamageMult branch below rolls its own
		local damage=t.Result
		local spell=0
		if data and data.Object and data.Object.Spell then
			spell=data.Object.Spell
		end
		if DKDamageMult[spell] then
			--add physical damage to spells
			baseDamage=pl:GetMeleeDamageMin()
			maxDamage=pl:GetMeleeDamageMax()
			damage=rollDice(baseDamage, maxDamage)*mightLevelSwap(pl, t.Monster)

			critChance, critMult, success=getCritInfo(pl,false,getMonsterLevel(t.Monster))
			if success then
				damage=damage*critMult
				DamageState.setCrit(true)
			end
			for i=0,1 do
				local it=pl:GetActiveItem(i)
				if it then
					local damage1=calcFireAuraDamage(pl, it, 0, false, false, "damage", success and critMult)
					local damage2=calcEnchantDamage(pl, it, 0, false, false, "damage", success and critMult)
					damage=damage+damage1+damage2
				end
			end
			
			local res=t.Monster.Resistances[t.DamageKind] or t.Monster.Resistances[4]
			damage=resDivide(damage, res)
			local mult=damageMultiplier[t.PlayerIndex]["Melee"]
			t.Result=damage*mult
			
			if pl.Weak>0 then
				t.Result=t.Result*0.5
			end
			
			--add spell modifier
			if DKDamageMult[spell] then
				local s,m=SplitSkill(pl.Skills[DKDamageMult[spell].Skill])
				t.Result=t.Result*DKDamageMult[spell][m]
			end
		end
		--life leech
		if t.DamageKind==4 and table.find(dkClass, data.Player.Class) then
			local pl=data.Player
			local bloodS, bloodM=SplitSkill(pl.Skills[const.Skills.Body])
			--current active leech spell
			vars.dkActiveAttackSpell=vars.dkActiveAttackSpell or {}
			local id=pl:GetIndex()
			leech=0
			if vars.dkActiveAttackSpell and (vars.dkActiveAttackSpell[id]==68 or vars.dkActiveAttackSpell[id]==74) then
				local FHP=pl:GetFullHP()
				leech=Formulas.bloodLeech(FHP, bloodS, bloodM)
				pl.SP=pl.SP-6
				if vars.dkActiveAttackSpell[id]==74 then
					leech=leech * 2
					pl.SP=pl.SP-6
				end
			end
			
			local id=pl:GetIndex()

			local healing=math.min(pl:GetFullHP()-pl.HP, round(leech))
			if healing>0 then
				track("leechDone", id, healing)
			end

			pl.HP=math.min(pl:GetFullHP(), pl.HP+leech)
			
			local graspCost=MawCore.Classes.DKManaCost[96]
			if vars.dkActiveAttackSpell and vars.dkActiveAttackSpell[id]==96 and pl.SP>=graspCost then
				local graspDuration = calcDebuffDuration(t.Monster, darkGraspCC, DK_GRASP_DURATION)
				if graspDuration > 0 then
					pl.SP=pl.SP-graspCost
					t.Monster.SpellBuffs[const.MonsterBuff.DamageHalved].ExpireTime=math.max(t.Monster.SpellBuffs[const.MonsterBuff.DamageHalved].ExpireTime, Game.Time+graspDuration)
					MawCore.Sync.monsterBuffChanged(t.MonsterIndex, const.MonsterBuff.DamageHalved)
					local s, m=SplitSkill(pl.Skills[const.Skills.Dark])
					if m>=4 then
						t.Monster.SpellBuffs[const.MonsterBuff.MeleeOnly].ExpireTime=math.max(t.Monster.SpellBuffs[const.MonsterBuff.MeleeOnly].ExpireTime, Game.Time+graspDuration)
						MawCore.Sync.monsterBuffChanged(t.MonsterIndex, const.MonsterBuff.MeleeOnly)
					end
				end
			end
			--restore SP
			if t.DamageKind==4 then
				local regen=spRegen[pl.Class]
				if damage>MawCore.MonsterHP.current(t.Monster) then
					regen=regen*1.5
				end
				pl.SP=math.min(getMaxMana(pl), pl.SP+regen)
			end
		end
		
		--spell effect
		if data and data.Object then
			if data.Object.Spell==26 then
				local s,m=SplitSkill(pl.Skills[const.Skills.Water])
				if m>=2 then
					local power=math.floor(m/2)*2
					local slowCC = {Debuff = const.MonsterBuff.Slow}
					local slowDuration = calcDebuffDuration(t.Monster, slowCC, const.Minute)
					if slowDuration > 0 then
						t.Monster.SpellBuffs[const.MonsterBuff.Slow].ExpireTime=math.max(t.Monster.SpellBuffs[const.MonsterBuff.Slow].ExpireTime, Game.Time+slowDuration)
						t.Monster.SpellBuffs[const.MonsterBuff.Slow].Power=power
						MawCore.Sync.monsterBuffChanged(t.MonsterIndex, const.MonsterBuff.Slow)
					end
				end
			elseif data.Object.Spell==76 then
				local paraCC = {Debuff = const.MonsterBuff.Paralyze}
				local paraDuration = calcDebuffDuration(t.Monster, paraCC, const.Minute*2)
				if paraDuration > 0 then
					t.Monster.SpellBuffs[const.MonsterBuff.Paralyze].ExpireTime=math.max(t.Monster.SpellBuffs[const.MonsterBuff.Paralyze].ExpireTime, Game.Time+paraDuration)
					MawCore.Sync.monsterBuffChanged(t.MonsterIndex, const.MonsterBuff.Paralyze)
				end
			end
		end
	end
end

-- from Scripts/General/zzClasses.lua:1962 -- Assassin: spell-melee damage
-- replacement (assassinSpells)
local function stage_assassinAttack(t)
	local data = t.Hit
	if data and data.Player and table.find(assassinClass, data.Player.Class) then
		local pl=data.Player
		local spell=0
		if data and data.Object and data.Object.Spell then
			spell=data.Object.Spell
		end
		if assassinSpells[spell] then
			local baseDamage=pl:GetMeleeDamageMin()
			local maxDamage=pl:GetMeleeDamageMax()
			local damage=rollDice(baseDamage, maxDamage)*mightLevelSwap(pl, t.Monster)
			
			local isolatedDamageReduction=assassinationDamage(pl,t.Monster,data.Object) --must be subtracted
			damage=damage-isolatedDamageReduction
			
			critChance, critMult, success=getCritInfo(pl,false,getMonsterLevel(t.Monster))
			if success then
				damage=damage*critMult
				DamageState.setCrit(true)
			end
			
			for i=0,1 do
				local it=pl:GetActiveItem(i)
				if it then
					local damage1=calcFireAuraDamage(pl, it, 0, false, false, "damage", success and critMult)
					local damage2=calcEnchantDamage(pl, it, 0, false, false, "damage", success and critMult)
					damage=damage+damage1+damage2
				end
			end
			
			local res=t.Monster.Resistances[t.DamageKind] or t.Monster.Resistances[4]
			damage=resDivide(damage, res)
			local mult=damageMultiplier[t.PlayerIndex]["Melee"]
			t.Result=damage*mult
			t.ProxyUnits=nil
			
			if pl.Weak>0 then
				t.Result=t.Result*0.5
			end
			
			if assassinSpells[spell].DamageMult then
				t.Result=t.Result*assassinSpells[data.Object.Spell].DamageMult
			end
		end
	end
end

-- Retaliation stacks (earned by Cover) spent on the next hit. After the class
-- overrides on purpose: dragon attacks and the DK/assassin spells replace
-- t.Result, and while this sat in res-and-retaliation they wiped the added
-- damage although the stacks were spent.
local function stage_retaliation(t)
	if not t.Player or t.Result==0 then return end
	local id=t.Player:GetIndex()
	local ret=vars.retaliation and vars.retaliation[id]
	if not (ret and ret.Time and ret.Time+const.Minute*5>Game.Time and ret.Stacks>0) then return end
	local pl=t.Player
	local s,m=SplitSkill(Skillz.get(pl,53))
	local stacks=ret.Stacks
	if m<4 then
		stacks=1
	end
	local powerMult, DPS2, DPS3, vitMult=calcPowerVitality(pl, false)
	local res=t.RetaliationRes or t.Monster.Resistances[table.find(damageKindMap,t.DamageKind)] or 0
	t.Result=t.Result+resDivide(Formulas.retaliationDamage(powerMult, vitMult, s)*stacks, res)

	if 0.25*stacks>math.random() and getBossSkill(t.Monster)~="Unstoppable" then
		local stunDuration=const.Minute
		if t.Monster.NameId>=220 and t.Monster.NameId<=300 then
			stunDuration=stunDuration/2
		end
		t.Monster.SpellBuffs[6].ExpireTime=Game.Time+stunDuration
		MawCore.Sync.monsterBuffChanged(t.MonsterIndex, 6)
	end
	RunNextTick(function()
		pl.RecoveryDelay=pl.RecoveryDelay*(math.max(1-0.3*stacks,0))
	end)
	ret.Stacks=0
end

-- from Scripts/General/zzMaw-Monsters.lua:3340 -- boss affixes (NameId 220-299):
-- Thorn/Reflecting reflect, Adamantite flat reduction, Swapper, Regenerating
local function stage_bossAffixes(t)
	if t.Monster.NameId>=220 and t.Monster.NameId<300 then
		if t.Player then
			index=slotByIndex(t.Player:GetIndex())
			skill = getBossSkill(t.Monster)
			if skill=="Thorn" or skill=="Omnipotent" then
				if t.DamageKind==4 then
					reflectedDamage=true
					Party[index]:DoDamage(t.Result,4)
					reflectedDamage=false
				end
			end
			if skill=="Reflecting" or skill=="Omnipotent" then
				if t.DamageKind~=4 then
					local damageKind = t.DamageKind
					if damageKind==50 then --transform dragon damage into energy
						damageKind = 12
					end
					reflectedDamage=true
					Party[index]:DoDamage(t.Result,damageKind) 
					reflectedDamage=false
				end
			end
			if skill=="Adamantite" or skill=="Omnipotent" then
				t.Result=round(math.max(t.Result-t.Monster.Level^1.15*4,t.Result/4))
			end
			if skill=="Swapper" or skill=="Omnipotent" then
				for i=0,Map.Monsters.High do
					mon=Map.Monsters[i]
					if mon.HP>0 and mon.AIState==const.AIState.Active and mon.ShowOnMap and mon.ShowAsHostile and (mon.NameId<220 or mon.NameId>300) then
						t.Result=0
						Game.ShowStatusText("*Swap*")
						mon.X, mon.Y, mon.Z, t.Monster.X, t.Monster.Y, t.Monster.Z = t.Monster.X, t.Monster.Y, t.Monster.Z, mon.X, mon.Y, mon.Z
					end
				end
			end
			if skill=="Regenerating" or skill=="Omnipotent" then
				local id=t.Monster:GetIndex()
				mapvars.regenerating=mapvars.regenerating or {}
				mapvars.regenerating[id] = mapvars.regenerating[id] or 0
				mapvars.regenerating[id] = mapvars.regenerating[id] + 1
				RunNextTick(function()
					if t.Monster.HP<=0 then
						mapvars.regenerating[id]=-1
					end
				end)
			end
		end
	end
end

-- from Scripts/General/zzMaw-Survival.lua:316 -- survival mode: zero all
-- damage outside survival maps
local function stage_survivalGate(t)
	if not survivalMaps[Map.Name] and vars.SuvivalMode then
		t.Result=0
	end
end

-- --- Tier 3: was Global file-scope (re-registered per save load) -----------

-- from Scripts/Global/zzMaw_Legendaries.lua:22 -- enchant/fire-aura flat adds,
-- legendaries 17/21/14/24/11, shaman fire + assassin water adds, shaman spell mult
--legendary-11 recovery-refund flag, consumed once per cast (NOTES.md)
local reduceRecovery

local function stage_legendaries(t)
	if t.Result==0 then return end
	local id=t.PlayerIndex
	local data=t.Hit
	if not data or not data.Player then return end
	local pl=data.Player
	local mon=t.Monster
	--weapon enchants	
	local fireAuraDamage=0
	local enchantDamage=0
	local physRes=hasLegendary(id,36) and mon.Resistances[4]%1000
	local auraRes=physRes or mon.Resistances[0]%1000
	if data and not data.Object and t.DamageKind==4 then
		for i=0,1 do
			local it=pl:GetActiveItem(i)
			if it then
				local damage=calcFireAuraDamage(pl, it, auraRes, true, false, "damage", t.HitCritMult)
				if damage then
					fireAuraDamage=fireAuraDamage+damage
				end
				
				if it and enchantbonusdamage[it.Bonus2] then
					local id=table.find(damageKindMap,enchantbonusdamage[it.Bonus2].Type)
					local res=physRes or mon.Resistances[id]%1000
					local dmg=calcEnchantDamage(pl, it, res, true, false, "damage", t.HitCritMult)
					if damage then
						enchantDamage=enchantDamage+dmg
					end
				end 
			end
		end
	elseif data and data.Object and (data.Object.Spell==133 or data.Spell==135) then --bow/blasters
		local it=pl:GetActiveItem(2)
		local damage=calcFireAuraDamage(pl, it, auraRes, true, false, "damage", t.HitCritMult)
		if damage and damage>fireAuraDamage then
			fireAuraDamage=damage
		end
		if it and enchantbonusdamage[it.Bonus2] then
			local id=table.find(damageKindMap,enchantbonusdamage[it.Bonus2].Type)
			local res=physRes or mon.Resistances[id]%1000
			local dmg=calcEnchantDamage(pl, it, res, true, false, "damage", t.HitCritMult)
			if damage then
				enchantDamage=enchantDamage+dmg
			end
		end 
		local arrowMult=austerityArrowMult(pl, data)
		fireAuraDamage=fireAuraDamage*arrowMult
		enchantDamage=enchantDamage*arrowMult
	end
	if isCarnageHit(data) then
		local mult=carnageHitMult(t)
		fireAuraDamage=fireAuraDamage*mult
		enchantDamage=enchantDamage*mult
	end
	--melee school abilities scale the weapon's enchants like its damage
	if t.MeleeAbilityMult then
		fireAuraDamage=fireAuraDamage*t.MeleeAbilityMult
		enchantDamage=enchantDamage*t.MeleeAbilityMult
	end
	t.Result=t.Result+fireAuraDamage+enchantDamage
	if not physRes then
		t.ElementalDamage=(t.ElementalDamage or 0)+fireAuraDamage+enchantDamage
	end

	--[17]="Your hits will deal 1% of current monster HP health (0.4% for AoE, multi-hit spells and arrows)",
	if hasLegendary(id,17) then
		if t.Result>0 and ((data and data.Object==nil and t.DamageKind==4) or (data and data.Object)) then
			local dmg=MawCore.MonsterHP.current(mon)*0.02
			if t.ProxyUnits then
				dmg=mon.HP*0.02
			end
			dmg=dmg/(1+mon.Resistances[4]/100)
			if (data and data.Object and data.Object.Spell and table.find(aoespells, data.Object.Spell)) or (data and data.Object and data.Object.Spell==133) then
				dmg=dmg*0.5
			end
			if isCarnageHit(data) then
				dmg=dmg*carnageHitMult(t)
			end
			if  data and not data.Object then
				dmg=dmg*damageMultiplier[id]["Melee"]
			elseif data and data.Object and data.Object.Spell==133 then
				dmg=dmg*damageMultiplier[id]["Ranged"]
			elseif data and data.Object and data.Object.Spell>0 then
				if  table.find(dkClass, pl.Class) or table.find(assassinClass, pl.Class) then
					dmg=dmg*damageMultiplier[id]["Melee"]
				else
					local s,m = SplitSkill(pl:GetSkill(const.Skills.Learning))
					dmg=dmg*Formulas.ascensionRecoveryMult(s)
				end
			end
			t.Result=t.Result+dmg
		end
	end
	--shaman fire damage from the monster's current HP (Formulas.shamanFireDamage):
	--Fire^1.25 x HP^0.75 / 150 in Austerity, 0.1% of the HP per Fire point otherwise
	if table.find(shamanClass, pl.Class) and t.DamageKind==4 and data.Object==nil and t.Result>0 then	
		local s1=SplitSkill(pl.Skills[const.Skills.Fire])
		local fireDamage=Formulas.shamanFireDamage(s1, MawCore.MonsterHP.current(mon))
		fireDamage=resDivide(fireDamage, mon.Resistances[0])
		t.Result=t.Result+fireDamage
	end
	--same for assassin
	if data and pl and table.find(assassinClass, pl.Class) and t.DamageKind==4 and data.Object==nil and t.Result>0 then	
		local s1=SplitSkill(pl.Skills[const.Skills.Water])
		local waterDamage=s1*0.001
		waterDamage=math.max(MawCore.MonsterHP.current(mon)*waterDamage,s1)
		waterDamage=resDivide(waterDamage, mon.Resistances[2])
		t.Result=t.Result+waterDamage
	end
	if hasLegendary(id,21) then
		local mult=1
		for i=0, Map.Monsters.High do
			if Map.Monsters[i].Active then
				local dist=getDistanceToMonster(Map.Monsters[i])
				if dist<=512 then
					mult=mult+0.05
				end
			end
		end
		t.Result=t.Result*math.min(mult,2)
	end
	--end of [17]
	--[14]="Critical chance over 100% increases total damage",
	if hasLegendary(id,14) then
		local critChance=getCritInfo(pl,false,getMonsterLevel(mon))
		t.Result=math.round(t.Result*math.max(critChance,1))
	end
	--end of [14]
	--[24] killing a monster restores a share of health and mana
	if hasLegendary(id,24) then
		--restoreHPLeg=true
		RunNextTick(function()
			--if restoreHPLeg then
				--restoreHPLeg=false
				if mon.HP<=0 then
					local fullHP=GetMaxHP(pl)
					local fullSP=getMaxMana(pl)
					local F=MawCore.Formulas
					pl.HP=math.min(fullHP, pl.HP+fullHP*F.legendary24Health)
					pl.SP=math.min(fullSP, pl.SP+fullSP*F.legendary24Mana)
				end
			--end
		end)
	end
	--end of 24
	if hasLegendary(id,11) then
		data=t.Hit
		--no aoe spells
		if (data and data.Object and table.find(aoespells,data.Object.Spell)) or (data and data.Spell==133) then
			return
		else
			reduceRecovery=true
			RunNextTick(function()
				if reduceRecovery then
					reduceRecovery=false
					if mon.HP<=0 then
						reduceRecovery=false
						pl.RecoveryDelay=pl.RecoveryDelay/2
						--changePlayer(id)
					end
				end
			end)
		end
	end
	if table.find(shamanClass, pl.Class)  then
		if t.Result>0 and data and data.Object and data.Object.Spell>0 and data.Object.Spell<99 and data.Object.Spell~=44 then
			local s=0
			for school=12,18 do
				local skill=SplitSkill(pl.Skills[school])
				s=s+skill
			end
			local mult=Formulas.shamanSpellBonus(s)
			t.Result=t.Result*mult
		end
	end
	
end

-- legendary 29: "damage of any kind" -- the whole hit, class overrides and
-- every post-res addition included. Stacks are added in res-and-retaliation.
local function stage_damageTaken(t)
	local stacks = mapvars.legendaryDamageTaken and mapvars.legendaryDamageTaken[t.MonsterIndex]
	if stacks and stacks > 0 then
		t.Result = t.Result*(1 + stacks/100)
	end
end

local shotgunSpells = {
	[const.Spells.Sparks] = true,
	[const.Spells.PoisonSpray] = true,
	[const.Spells.IceBlast] = true,
	[const.Spells.Shrapmetal] = true,
}

local function stage_aoeDensity(t)
	local data = t.Hit
	if not (data and data.Player) then return end
	if isCarnageHit(data) or (table.find(aoespells, data.Spell) and not shotgunSpells[data.Spell]) then
		t.Result = t.Result*GetDensityAoeMult()
	elseif vars.AusterityMode and data.Object and data.Object.Spell == 18 then
		-- Austerity: Chain Lightning's extra hits (stage_sparksChain casts each one a mastery
		-- lower) take the monster density AoE multiplier; the first hit doesn't
		local _, m = SplitSkill(data.Player.Skills[const.Skills.Air])
		if data.Object.SpellMastery < m then
			t.Result = t.Result*GetDensityAoeMult()
		end
	end
end

-- from Scripts/Global/zzMaw_Mapping.lua:16 -- map affix damage mults/miss/reflect
local function stage_mapAffixes(t)
	if t.Player and t.DamageKind==4 then
		t.Result=affixCut(t.Result, 23)
	end
	if t.Player and t.DamageKind~=4 then
		t.Result=affixCut(t.Result, 24)
	end
	if t.Player and getMapAffixPower(30) then
		if math.random()<getMapAffixPower(30)/100 then
			t.Result=0
		end
	end
	if t.Player and getMapAffixPower(5) and t.DamageKind==4 then
		reflectedDamage=true
		t.Player:DoDamage(affixCut(t.Result, 5),4)
		reflectedDamage=false
	end
	if t.Player and getMapAffixPower(6) and t.DamageKind~=4 then
		reflectedDamage=true
		t.Player:DoDamage(affixCut(t.Result, 6),t.DamageKind)
		reflectedDamage=false
	end
end

-- from Scripts/Global/zzMAWStatusMsg.lua:2 -- multiplayer remote-owner zero.
-- A hit that belongs to another player (their projectile, or a spell the
-- module re-cast here on their behalf) is theirs to compute: nothing runs.
local function stage_remoteOwnerZero(t)
	local source = t.Hit
	local obj = source and source.Object
	if obj and bit.And(obj.Bits, REMOTE_OWNER_BIT) > 0 then
		t.Result = 0
		t.Stop = true
		return
	end
	if not MawCore.Sync.inGame() then
		return
	end
	if t.PlayerIndex == Multiplayer.SERVICE_CASTER then
		t.Result = 0
		t.Stop = true
		return
	end
	-- a monster's own attack is computed by the client running its AI
	if source and source.Monster then
		local owner = Multiplayer.SyncMonsters.monster_owner(source.MonsterIndex)
		if owner ~= -1 and owner ~= Multiplayer.my_id then
			t.Result = 0
			t.Stop = true
		end
	end
end

-- from Scripts/Global/zzMAWStatusMsg.lua:151 (first lines, split out so it
-- runs before leech)
local function stage_friendlyFireZero(t)
	if t.Hit and t.Hit.Spell==const.Spells.Armageddon then
		return
	end
	-- disable damage on friendly units
	if vars.MAWSETTINGS.friendlyDamage=="OFF" and t.Player and t.Monster and t.Monster.Hostile==false and t.Monster.ShowAsHostile==false then
		t.Result=0
	end
end

-- from Scripts/Global/zzMAWStatusMsg.lua:24 -- universal leech ("moved here, to
-- make sure it takes all the damage modifiers" -- original comment; that is why
-- it sits this late in the order)
local function stage_leech(t)
	local data=t.Hit
	if data and data.Player and t.Result>0 then
		local partyHP=partyHPSum()
		local pl=data.Player
		local index=pl:GetIndex()
		local mon=t.Monster
		--pick B monster and heal amount
		local id=mon.Id
		if id%3==0 then
			id=id-1
		elseif id%3==1 then
			id=id+1
		end
		local refHP=HPtable[id]
		
		local fullHP=GetMaxHP(pl) or 0 --if player is disintegrated
		local manaLeechLeg=false
		if hasLegendary(index,31) and (getMaxMana(pl) or 0)>0 then
			fullHP=getMaxMana(pl)
			manaLeechLeg=true
		end
		--overkill does not leech: only damage the monster could actually
		--absorb counts, capped at its real max HP
		local counted=math.min(t.Result, MawCore.MonsterHP.max(mon))
		local elemental=math.min(t.ElementalDamage or 0, counted)
		local baselineHeal=counted/refHP*fullHP --basically dealing 100% of monster B HP as damage heals you by 100%
		local elementalHeal=elemental/refHP*fullHP

		baselineHeal=affixCut(baselineHeal, 32)
		elementalHeal=affixCut(elementalHeal, 32)
		local physicalHeal=baselineHeal-elementalHeal
		local totalHeal=0
		local minLeech=0
		if not lifeLeech or not lifeLeech[index] then return end
		
		if t.DamageKind==4 then
			--melee
			if not data.Object then
				local meleeLeech=lifeLeech[index].Melee+getDragonRegenLeech(pl, getMonsterLevel(mon))
				totalHeal=physicalHeal*meleeLeech+elementalHeal*lifeLeech[index].Spell

				local recovery=pl:GetAttackDelay()
				minLeech=fullHP*meleeLeech/5*recovery/100
			end
			--ranged
			if data.Object and data.Object.Spell==133 then
				totalHeal=physicalHeal*lifeLeech[index].Ranged+elementalHeal*lifeLeech[index].Spell

				local recovery=pl:GetAttackDelay(true)
				minLeech=fullHP*lifeLeech[index].Ranged/5*recovery/100
			end
		end
		--spells
		
		local spell=data.Spell
		--special case for lifeDrain
		if spell==200 then
			spell=111
			totalHeal=baselineHeal*0.1
		end
		if spell==201 then
			spell=99
			totalHeal=baselineHeal*0.1
		end
		if spell and spell>0 and spell<132 then
			totalHeal=totalHeal+baselineHeal*lifeLeech[index].Spell
			
			local recovery=getSpellDelay(pl,spell)
			minLeech=fullHP*lifeLeech[index].Spell/5*recovery/100
			if table.find(aoespells, spell) then
				minLeech=minLeech/2.5
			end
			if spell==9 or spell==22 or spell==43 then
				minLeech=minLeech/4
			end
		end 
		
		--dk death coil
		if spell and spell==90 and table.find(dkClass, pl.Class) then
			local s,m=SplitSkill(pl.Skills[20])
			local mult=1
			if m==3 then
				mult=1.5
			end
			totalHeal=totalHeal+baselineHeal*0.2*mult
		end
		--a NEGATIVE total is Hades draining its wielder: the recovery floor is
		--a guarantee for healers, not a shield for the drained
		if totalHeal>=0 then
			totalHeal=math.ceil(math.max(totalHeal, minLeech))
		else
			totalHeal=math.floor(totalHeal)
		end
		
		local overHeal=0
		if manaLeechLeg then
			totalHeal=totalHeal/2
			pl.SP=math.min(getMaxMana(pl),pl.SP+totalHeal)
			totalHeal=totalHeal/fullHP --remove mana portion
			fullHP=GetMaxHP(pl) 
			totalHeal=fullHP*totalHeal --add life portion
		end
		overHeal=round(pl.HP+totalHeal-fullHP)
		pl.HP=math.min(fullHP,pl.HP+totalHeal)
		if overHeal>0 and hasLegendary(index,27) then
			local id, lowestHealthPercentage=pickLowestPartyMember()
			local percent, partyId, playerId=OnlineLowestHealthPercentage()
			if percent<lowestHealthPercentage then
				SendHeal(partyId, playerId, overHeal, pl.Name)
			else
				Party[id].HP=math.min(Party[id].HP+overHeal, GetMaxHP(Party[id]))
				if Party[id].HP>0 then
					MawReviveRecovery(Party[id], const.Condition.Unconscious)
				end
			end
		end
		local partyHP2=partyHPSum()
		if partyHP2>partyHP and (Party.EnemyDetectorRed or Party.EnemyDetectorYellow) then
			track("leechDone", pl:GetIndex(), partyHP2-partyHP)
		end
	end
end

-- from Scripts/Global/zzMAWStatusMsg.lua:151 (rest) -- damage tracking vars,
-- ShowDamage status message, HP-overcap divide, ceil + 32500 cap
--AoE-total message state, shared across the hits of one cast (NOTES.md)
local MSGdamage, calls
local msgTargets, msgTargetCount = {}, 0

local function stage_trackAndClamp(t)
	if t.Result==0 then return end

	local data=t.Hit
	local damage=0

	--recount
	if data and data.Player then
		damage=t.Result
		if t.ProxyUnits then
			damage=damage*MawCore.MonsterHP.scale(t.Monster)
		end
		
		if data.Object or data.Spell then
			track("damageTrackRanged", data.Player:GetIndex(), damage)
		else
			track("damageTrack", data.Player:GetIndex(), damage)
		end
		if ShowDamage then
			ShowDamage(data.Player, damage, DamageState.isCrit(), data.Object, t.Monster)
		end
		
	end
	
	
	if data and data.Player then
		MSGdamage=MSGdamage or 0
		MSGdamage=MSGdamage+math.ceil(damage)
		local msgTxt=MSGdamage
		msgTxt=shortenNumber(msgTxt, 4, true)
		local attackIsSpell=false
		local castedAoe=false
		local shoot="hits"
		local critMessage= ""
		local name, monName, msg
		if data.Object then 
			if data.Object.SpellType>1 and data.Object.SpellType<133 then
				local slot=slotByIndex(t.PlayerIndex)
				if slot then
					checkSkills(slot)
				end
				name=Game.SpellsTxt[data.Object.SpellType].Name
				attackIsSpell=true
			else
				name=t.Player.Name
				shoot="shoots"
			end
		elseif data.Spell then
			name=Game.SpellsTxt[data.Spell].Name
			attackIsSpell=true
		else
			name=t.Player.Name
		end
		if t.AbilityName then	--a Weapon Mastery ability names itself, the way a spell does
			name=t.AbilityName
			shoot="hits"
			attackIsSpell=true
		end
		if damage>MawCore.MonsterHP.current(t.Monster) then
			shoot="inflicts"
		end
		if DamageState.isCrit() then
			critMessage=StrColor(255,255,30,"(CRIT!)")
--consume the flag next tick, so same-tick hits still share the tag
			RunNextTick(function()
				DamageState.setCrit(false)
			end)
		end
		if t.Monster.NameId>0 then
			monName=Game.PlaceMonTxt[t.Monster.NameId]
		else
			monName=Game.MonstersTxt[t.Monster.Id].Name
		end	
		if shoot=="shoots" then
			msg=string.format("%s shoots %s for %s points!", name, msgTxt, monName)
		else
			msg=string.format("%s hits %s for %s points!", name, msgTxt, monName)
		end
		if damage>MawCore.MonsterHP.current(t.Monster) then
			msg=string.format("%s inflicts %s points killing %s!", name, msgTxt, monName)
		end
		calls=calls or 0
		calls=calls+1
		if not msgTargets[t.MonsterIndex] then
			msgTargets[t.MonsterIndex]=true
			msgTargetCount=msgTargetCount+1
		end
		if msgTargetCount>=2 and (attackIsSpell or isCarnageHit(data)) then
			castedAoe=true
		end
		local id=t.MonsterIndex
		RunNextTick(function()
			if id<=Map.Monsters.High and MSGdamage>0 then
				if shoot=="shoots" then
				msg=string.format("%s shoots %s for %s points!%s", name, monName, msgTxt, critMessage)
				else
					msg=string.format("%s hits %s for %s points!%s", name, monName, msgTxt, critMessage)
				end
				if t.Monster.HP==0 then
					msg=string.format("%s inflicts %s points killing %s!%s", name, msgTxt, monName, critMessage)
				end
				if castedAoe then
					msg=string.format("%s hits for a total of %s points!%s", name, msgTxt, critMessage)
				end
				Game.ShowStatusText(msg)
				
				
				if calls>0 then
					calls=calls-1
					if t.Result==0 then
						calls=0
					end
				end
				if calls==0 then
					MSGdamage=0
					msgTargets, msgTargetCount={}, 0
				end
			end
		end)
	end
	--restore tooltips
	local id=Game.CurrentPlayer
	if id>=0 and id<=Party.High then
		checkSkills(id)
	end
end

-- ledger damage application for monsters over the engine HP cap (the module
-- owns the logic; see MawCore/MonsterHP.lua)
local function stage_monsterHP(t)
	MawCore.MonsterHP.stage(t)
end

local function stage_finalClamp(t)
	t.Result=math.ceil(t.Result)
	if t.Result>32500 then
		t.Result=32500
	end
end

-- ===========================================================================
-- The pipeline. Stage order IS the damage formula.
-- ===========================================================================

local pipe = MawCore.Pipeline.new("DamageToMonster", {
	"context",				-- resolve t.Hit once
	"puppet-zero",			-- [gates] remote players' avatars take no damage
	"remote-owner-zero",	-- [gates] another player's hit: the owner computes it
	-- tier 1: was General file-scope
	"seraph-on-hit-heal",		-- [reactions]
	"elementalist-learning",	-- [reactions]
	"elementalist-stack-reset",	-- [reactions]
	"engine-reset",				-- [base] discard engine calc, start from raw damage
	"reveal-nearby",			-- [reactions]
	"monster-vs-monster",		-- [base]
	"cover-flag",				-- [reactions]
	"weapon-stun",				-- [reactions]
	"stun-death-cleanup",		-- [reactions]
	"fly-removal",				-- [reactions]
	"stun-spell-prime",			-- [resistance] primes res for res-and-retaliation
	"mass-distortion",			-- [mult]
	"sparks-chain",				-- [reactions]
	"weapon-recompute",			-- [base] THE melee/ranged replacement
	"pain-reflection-flag",		-- [reactions]
	"res-and-retaliation",		-- [resistance] final / 2^(res/100)
	-- tier 2: was GameInitialized2-registered
	"dragon-attack",			-- [base] class override
	"shaman-on-hit",			-- [reactions]
	"dk-attack",				-- [base] class override
	"assassin-attack",			-- [base] class override
	"retaliation",				-- [additive] Cover stacks, after the overrides
	"boss-affixes",				-- [reactions]
	"survival-gate",			-- [gates]
	-- tier 3: was Global file-scope
	"legendaries",				-- [additive/mult] post-res on purpose
	"artifact-on-hit",			-- [additive] next to the aura it is priced like
	"damage-taken",				-- [mult] legendary 29 on the whole hit
	"aoe-density",
	"map-affixes",				-- [mult/gates]
	"friendly-fire-zero",	-- [gates] ahead of leech: zeroed hits must not heal
	"leech",					-- [reactions]
	"track-and-clamp",			-- [reactions] tracking + status message
	"monster-hp",				-- [clamp] real-HP ledger, proxy conversion
	"final-clamp",				-- [clamp] ceil + 32500 cap
	"publish",					-- [out] MawMonsterDamage event with the final t
})

pipe:on("context",           "MawCore",              stage_context)
pipe:on("puppet-zero",       "MawCore",              stage_puppetZero)
pipe:on("seraph-on-hit-heal", "zzClasses:255",       stage_seraphOnHitHeal)
pipe:on("elementalist-learning",    "zzClasses:1534", stage_elementalistLearning)
pipe:on("elementalist-stack-reset", "zzClasses:1649", stage_elementalistStackReset)
pipe:on("engine-reset",      "zzMaw-Monsters:2236",  stage_engineReset)
pipe:on("reveal-nearby",     "zzMaw-Monsters:4475",  stage_revealNearby)
pipe:on("monster-vs-monster","zzMaw-Monsters:4548",  stage_monsterVsMonster)
pipe:on("cover-flag",        "zzMAW-Skills:2248",    stage_coverFlag)
pipe:on("weapon-stun",       "zzMAW-Skills:2395",    stage_weaponStun)
pipe:on("stun-death-cleanup","zzMAW-Skills:2439",    stage_stunDeathCleanup)
pipe:on("fly-removal",       "zzMaw-Spells:973",     stage_flyRemoval)
pipe:on("stun-spell-prime",  "zzMaw-Spells:1596",    stage_stunSpellPrime)
pipe:on("mass-distortion",   "zzMaw-Spells:1823",    stage_massDistortion)
pipe:on("sparks-chain",      "zzMaw-Spells:3191",    stage_sparksChain)
pipe:on("weapon-recompute",  "zzMaw-Stats:141",      stage_weaponRecompute)
pipe:on("pain-reflection-flag", "zzMaw-Stats:770",   stage_painReflectionFlag)
pipe:on("res-and-retaliation",  "zzMaw-Stats:1105",  stage_resAndRetaliation)
pipe:on("dragon-attack",     "zzClasses:855",        stage_dragonAttack)
pipe:on("shaman-on-hit",     "zzClasses:972",        stage_shamanOnHit)
pipe:on("dk-attack",         "zzClasses:1133",       stage_dkAttack)
pipe:on("assassin-attack",   "zzClasses:1962",       stage_assassinAttack)
pipe:on("retaliation",       "zzMaw-Stats:1105",     stage_retaliation)
pipe:on("boss-affixes",      "zzMaw-Monsters:3340",  stage_bossAffixes)
pipe:on("survival-gate",     "zzMaw-Survival:316",   stage_survivalGate)
pipe:on("legendaries",       "zzMaw_Legendaries:22", stage_legendaries)
pipe:on("artifact-on-hit",   "zzzMaw_Artifacts",     function(t) MawArtifactOnHit(t) end)
pipe:on("damage-taken",      "MawCore",              stage_damageTaken)
pipe:on("aoe-density",       "MawCore",              stage_aoeDensity)
pipe:on("map-affixes",       "zzMaw_Mapping:16",     stage_mapAffixes)
pipe:on("remote-owner-zero", "zzMAWStatusMsg:2",     stage_remoteOwnerZero)
pipe:on("friendly-fire-zero","zzMAWStatusMsg:151a",  stage_friendlyFireZero)
pipe:on("leech",             "zzMAWStatusMsg:24",    stage_leech)
pipe:on("track-and-clamp",   "zzMAWStatusMsg:151",   stage_trackAndClamp)
pipe:on("monster-hp",        "MawCore",              stage_monsterHP)
pipe:on("final-clamp",       "MawCore",              stage_finalClamp)
pipe:on("publish",           "MawCore",              function(t) events.call("MawMonsterDamage", t) end)

Damage.pipe = pipe

function Damage.run(t)
	pipe:run(t)
end

function Damage.describe()
	return pipe:describe() .. "\n" .. Damage.playerPipe:describe()
end

local function traceStep(t, stage)
	if stage == "context" then
		local data = t.Hit
		local obj = data and data.Player and data.Object
		local stray = data and data.Player and not data.Object and t.DamageKind ~= 4
		if not (stray or obj and (obj.Spell == 133 or obj.Type == 600 or obj.Type == 601 or obj.Item.Bonus2 == 3)) then
			return
		end
		local mon = t.Monster
		local head = ("mon %d id %d hp %.0f | kind %d spell %s"):format(t.MonsterIndex, mon.Id, MawCore.MonsterHP.current(mon), t.DamageKind, tostring(data.Spell))
		if obj then
			head = head .. (" | obj %X type %d spell %d bonus2 %d carnage %s | time %.0f"):format(obj["?ptr"], obj.Type, obj.Spell, obj.Item.Bonus2, tostring(isCarnageHit(data) == true), Game.Time)
		end
		t.Trace, t.TraceLast = {head .. (" | in %.0f"):format(t.Result)}, t.Result
		return
	end
	local row = t.Trace
	if not row then
		return
	end
	if t.Result ~= t.TraceLast then
		row[#row + 1] = ("%s %.0f"):format(stage, t.Result)
		t.TraceLast = t.Result
	end
	if stage == "publish" or t.Stop then
		if t.CarnageTargets then
			row[#row + 1] = ("targets %d"):format(t.CarnageTargets)
		end
		print("[damage] " .. table.concat(row, " > "))
	end
end

function Damage.trace(on)
	if not on then
		pipe.trace = nil
		print("damage trace off")
		Game.ShowStatusText("Damage trace off")
		return
	end
	pipe.trace = function(t, stage)
		local ok, err = pcall(traceStep, t, stage)
		if not ok then
			pipe.trace = nil
			print("damage trace stopped: " .. tostring(err))
		end
	end
	print("damage trace on: bow and carnage hits are written to MMExtensionLog.txt")
	Game.ShowStatusText("Damage trace on")
end

------------------------------------------------------------------------
-- CalcDamageToPlayer pipeline -- stage bodies verbatim from the legacy
-- handlers; zzzzzMaw_Damage.lua registers the event. Inventory and the
-- handlers deliberately left raw: DAMAGE_PIPELINE.md.

local aoespellsMultiplayer={6,9,22,41,97}

-- from zzMaw-Items:3595 -- per-hit itemStats refresh (hits break equipment)
local refreshPending
local function refreshHitPlayers()
	local pending=refreshPending
	refreshPending=nil
	for index in pairs(pending) do
		mawRefresh(index)
	end
end

local function pstage_itemRefresh(t)
	if not t.PlayerIndex then
		return
	end
	if not refreshPending then
		refreshPending={}
		RunNextTick(refreshHitPlayers)
	end
	refreshPending[t.PlayerIndex]=true
end

-- from zzMaw-Monsters:2552 -- madness death-seed mark
local function pstage_deathSeedMark(t)
  if vars.madnessMode and vars.MadnessDeathSeed then
    vars.lastHitTime=Game.Time
    SeedDeaths.mark_pending_for_current()
  end
end

local monsterDamageDebuff = {
	[const.MonsterBuff.DamageHalved] = 0.7,	--Dark Grasp
	[const.MonsterBuff.ShrinkingRay] = 0.7,
}
Damage.monsterDamageDebuff = monsterDamageDebuff	--zzMaw-Spells prints these

-- Austerity friendly fire: a party arrow (Carnage explosions included) hits a character with
-- the shooter's full ranged damage, as stage_weaponRecompute gives a monster: weapon speed,
-- crit (not tagged), Weak, and the Carnage split by the monsters in the blast
local function friendlyArrowDamage(data)
	local shooter = data.Player
	local speed = damageMultiplier and damageMultiplier[shooter:GetIndex()]
	local damage = rollDice(shooter:GetRangedDamageMin(), shooter:GetRangedDamageMax())
		*(speed and speed.Ranged or 1)
	local _, critMult, success = getCritInfo(shooter, false, shooter.LevelBase)
	if success then
		damage = damage*critMult
	end
	if shooter.Weak and shooter.Weak > 0 then
		damage = damage*0.5
	end
	if isCarnageHit(data) then
		local n = math.max(carnageTargets(data.Object), 1)
		damage = damage*math.max(MawCore.Formulas.carnageDamageMult, 1/(n*GetDensityAoeMult()))
	end
	return damage
end

-- from zzMaw-Stats:735 -- THE player-damage replacement (reflects, friendly
-- fire, traps, dodge, monster attacks, disease, exploding bosses)
local function pstage_damageRecompute(t)
	local data=DamageState.getCustomAttacker() or WhoHitPlayer()
	if reflectedDamage then
		data=nil
	end
	local pl=t.Player
	
	if reflectedDamage then
		reflectedDamage=false
		t.Result=t.Result^0.85
		return
	end
	--PAIN REFLECTION FIX
	if painReflectionHit then
		painReflectionHit=false
		t.Result=t.Result^0.85
		return
	end
	if pl.SpellBuffs[10].ExpireTime>Game.Time then
		reflecting=true
	end
	--your party's Carnage explosions (and, in Austerity, any arrow) hit you at full damage
	if data and data.Player and data.Object and (data.Spell==133 or data.Spell==134) and (vars.AusterityMode or isCarnageHit(data)) then
		t.Result=calcMawDamage(t.Player,t.DamageKind,friendlyArrowDamage(data),false,data.Player.LevelBase)
		return
	end
	if data and data.Player and data.Spell and data.Spell==133 then
		return
	end
	--properly calculate friendly fire damage
	if data and data.Player and data.Spell and data.Spell<133 and data.Spell>0 then	
		--your party's spells hit you as hard as they hit a monster (the spell's full MAW
		--damage, no distance falloff), then your own resistances and mitigation
		local st={Spell=data.Spell, Skill=data.SpellSkill or 0, Mastery=data.SpellMastery or 0, HP=pl.HP, Result=0}
		MawSpellDamage(st, data, true)
		t.Result=calcMawDamage(t.Player,t.DamageKind,st.Result,false,data.Player.LevelBase)
		return
	end
	
	if not (data) or not (data and data.Monster) then
		if (t.DamageKind~=4 and t.DamageKind~=2) or Map.IndoorOrOutdoor==1 then --drown and fall
			--[[
			local name=Game.MapStats[Map.MapStatsIndex].Name
			local bolster=getPartyLevel()
			local mapLevel=mapLevels[name].Low+mapLevels[name].Mid+mapLevels[name].High
			if vars.madnessMode then
				mapLevel=madnessMapLevels[name]
			elseif vars.freeProgression then
				mapLevel=bolster+(mapLevels[name].Low+mapLevels[name].Mid+mapLevels[name].High)/3
			end
			if mapvars.mapAffixes then
				mapLevel=(mapvars.mapAffixes.Power*10+(mapLevels[name].Low+mapLevels[name].Mid+mapLevels[name].High)/3)
			end
			if not mapLevel then
				mapLevel=getTotalLevel()
			end
			]]
			local mapLevel=math.min(getTotalLevel(), MawMapDropLevel())
			--trap and objects multiplier
			local damage=getMonsterDamage(false, mapLevel)
			
			if data and data.Object and data.Object.SpellType==15 then 
				damage=damage/3
			end
			if MawCore.Engine.isEventDamageAll() then
				damage=damage*Formulas.trapAllDamageMult
			end
			local s,m=SplitSkill(t.Player.Skills[const.Skills.Perception])
			damage=damage*math.min((11-m*2)/10,1)
			t.Result=calcMawDamage(t.Player,t.DamageKind,damage)
		end
		
		return
	end
	
	--carnage fix
	if data and data.Player and data.Spell==133 then
		t.Result=0
		return
	end
	
	local mon=data.Monster
	local lvl=getMonsterLevel(mon)

	--dodging DODGE
	local dodging=0
	local Skill, Mas = SplitSkill(pl:GetSkill(const.Skills.Dodging))
	if Mas == 4 then
		dodging=Skill
	end
	local dodgeChance=1-1/(1+dodging/128)
	if Game.CharacterPortraits[pl.Face].Race==const.Race.Dragon or getBossSkill(mon)=="Skilled" then
		dodgeChance=0
	end
	--[[
	if table.find(assassinClass,pl.Class) then
		local Skill, Mas = SplitSkill(pl:GetSkill(const.Skills.Air))
		dodgeChance=1-0.995^Skill+0.05
	end
	]]
	roll=math.random()

	local dodgeableHere=data.MonsterAction==2 or data.MonsterAction==3
		or data.Object~=nil
	local speedDodged=dodgeableHere and MawRollDodge(mon, pl)==false
	if dodgeChance>=roll or speedDodged then
		t.Result=0
		-- Use the same player that performed the dodge calculation
		local index = -1
		for i = 0, Party.High do
			if Party[i]:GetIndex() == t.PlayerIndex then
				index = i
				break
			end
		end
		if index >= 0 then
			evt.FaceExpression{Player = index, Frame = 33}
		end
		return
	end
	
	--works for attack 1 and 2
	if data.MonsterAction==1 then
		local atk1=mon["Attack1"]
		local damage1=atk1.DamageAdd
		for i=1,atk1.DamageDiceCount do
			damage1=damage1+(atk1.DamageDiceSides+1)/2
		end
		local atk2=mon["Attack2"]
		local damage2=atk2.DamageAdd
		for i=1,atk2.DamageDiceCount do
			damage2=damage2+(atk2.DamageDiceSides+1)/2
		end
		local mult=damage2/damage1
		
		t.DamageKind=atk2.Type
		t.Damage=getMonsterDamage(mon, nil, t.DamageKind)*mult
	elseif data.MonsterAction==0 then
		local atk=mon["Attack1"]
		t.DamageKind=atk.Type
		t.Damage=getMonsterDamage(mon, nil, t.DamageKind)
		
	end
	
	if t.Damage==0 and t.Result==0 then return end

	if data.Object and data.Object.AttackType==4 then
		t.Damage=t.Damage*0.4
	end

	if t.DamageKind==4 and restoringMistformTime
			and restoringMistformTime[t.PlayerIndex] then
		t.Damage=t.Damage*0.25
	end

	--mapping
	if getMapAffixPower(14) and math.random()<getMapAffixPower(14) then
		if data.MonsterAction==0 or data.MonsterAction==1 then
			t.Damage=t.Damage*getMonsterDamage(mon, nil, 12)/getMonsterDamage(mon, nil, t.DamageKind)
		end
		t.DamageKind=12
	end
	
	--apply Damage
	--modify spell damage as it's not handled in maw-monsters
	if data and data.Monster and data.Object and data.Object.Spell<100 and data.Object.Spell>0 then
		local damage=getMonsterDamage(mon, nil, t.DamageKind)
		--Austerity area and spray spells: their own multiplier, reduced by Perception
		local aoeMult=MawCore.Formulas.austerityMonsterSpellMult(data.Object.Spell, t.Player)
		if aoeMult then
			damage=damage*aoeMult
		elseif monsterSpellMultiplierList[data.Object.Spell] then
			damage=damage*monsterSpellMultiplierList[data.Object.Spell]
		end
		t.Damage=damage
	end
	t.Damage=round(t.Damage)
	--randomize
	local roll=(math.random(75,125)+math.random(75,125))/200
	t.Damage=t.Damage*roll
	
	if mon then
		local debuffMult=1
		for buff, mult in pairs(monsterDamageDebuff) do
			if mon.SpellBuffs[buff].ExpireTime>=Game.Time then
				debuffMult=math.min(debuffMult, mult)
			end
		end
		t.Damage=t.Damage*debuffMult
	end
	
	if data and data.Monster and data.Object and data.Object.Spell<100 and data.Object.Spell>0 then
		t.Result = calcMawDamage(t.Player,t.DamageKind,t.Damage,false,lvl) -- spell randomization is off
	elseif data and data.Monster then
		t.Result = calcMawDamage(t.Player,t.DamageKind,t.Damage,false,lvl)
	else
		t.Result = calcMawDamage(t.Player,t.DamageKind,t.Damage,true)
	end

	if DamageState.takeSoloCover() then
		t.Result = t.Result*MawCore.Formulas.soloCoverDamageTaken
	end

	local DiseaseDamage = 1
	if t.Player.Disease3>0 then
		DiseaseDamage = 2
	elseif t.Player.Disease2>0 then
		DiseaseDamage = 1.5
	elseif t.Player.Disease1>0 then
		DiseaseDamage = 1.25
	end
	if Party.High==0 then
		DiseaseDamage = (DiseaseDamage-1)/2 + 1
	end
	t.Result = t.Result * DiseaseDamage
	if data and data.Monster and data.Monster.NameId>220 then
		local mon=data.Monster
		local skill = getBossSkill(mon)
		if skill=="Exploding" or skill=="Omnipotent" then
			t.Result=t.Result/2
			local aoeDamage=t.Result/Party.Count
			for i=0,Party.High do
				local damage = calcManaShield(Party[i], aoeDamage)
				Party[i].HP=Party[i].HP-damage
				Party[i]:ShowFaceAnimation(24)
			end
		end
	end
end

-- from zzMaw-Monsters:3269 -- boss on-hit affixes vs the player
local function pstage_bossAffixesPlayer(t)
	local data=DamageState.getCustomAttacker() or WhoHitPlayer()
	if data and data.Monster and data.Monster.NameId>=220 and data.Monster.NameId<300 then
		mon=data.Monster
		skill = getBossSkill(mon)
		if skill=="Summoner" then
			if math.random()<0.4 or t.DamageKind==4 then
				pseudoSpawnpoint{monster = math.ceil(mon.Id/3)*3-2, x = (Party.X+mon.X)/2, y = (Party.Y+mon.Y)/2, z = Party.Z, count = 1, powerChances = {75, 25, 0}, radius = 64, group = 1,transform = function(mon) mon.Hostile = true mon.ShowAsHostile = true mon.Velocity=350 end}
			end
		elseif skill=="Venomous" then
			t.Player.Poison3=Game.Time
		elseif skill=="Plagueborn" then
			t.Player.Disease3=Game.Time
		elseif skill=="Fixator" then
			t.Player.Weak=Game.Time
		elseif skill=="Swapper" then	
			Game.ShowStatusText("*Swap*")
			Party.X, Party.Y, Party.Z, mon.X, mon.Y, mon.Z = mon.X, mon.Y, mon.Z, Party.X, Party.Y, Party.Z
			Party.Direction, mon.Direction=mon.Direction, Party.Direction
		elseif skill=="Puller" then
			local direction=calculateDirection(Party.X, Party.Y,mon.X,mon.Y)
			evt.Jump{Direction = direction, ZAngle = 128, Speed = 1000}
		end
		
		if skill=="Omnipotent" then
			if math.random()<0.4 or t.DamageKind==4 then
				pseudoSpawnpoint{monster = math.ceil(mon.Id/3)*3-2, x = (Party.X+mon.X)/2, y = (Party.Y+mon.Y)/2, z = Party.Z, count = 1, powerChances = {75, 25, 0}, radius = 64, group = 1,transform = function(mon) mon.Hostile = true mon.ShowAsHostile = true mon.Velocity=350 end}
			end
			t.Player.Poison3=Game.Time
			t.Player.Disease3=Game.Time
			t.Player.Weak=Game.Time
			Game.ShowStatusText("*Swap*")
			Party.X, Party.Y, Party.Z, mon.X, mon.Y, mon.Z = mon.X, mon.Y, mon.Z, Party.X, Party.Y, Party.Z
			Party.Direction, mon.Direction=mon.Direction, Party.Direction
			local direction=calculateDirection(Party.X, Party.Y,mon.X,mon.Y)
			evt.Jump{Direction = direction, ZAngle = 128, Speed = 1000}
		end
	end
end

-- from zzMaw-Survival:309 -- no damage outside survival maps
local function pstage_survivalGatePlayer(t)
	if not survivalMaps[Map.Name] and vars.SuvivalMode then
		t.Result=0
	end
end

-- from zzMaw_Legendaries:53 -- mana shield, legendary 15 + divine protection,
-- bolster>=300 death thresholds.
--
-- Legendary 22 and the shaman/seraph cut used to be here too. They are plain
-- reductions of the hit, so they moved into calcMawDamage (zzMaw-Stats):
-- running after it left the monster tooltip and the character sheet quoting a
-- damage the player never took. What is left below all has a side effect --
-- spent SP, a healed player, a cooldown, a death -- so it cannot run from a
-- display query and has to stay in the pipeline.
local function pstage_legendariesAndShields(t)
	local id=t.Player:GetIndex()
	local pl = t.Player

	--------------------
	--MANA SHIELD CODE--
	--------------------

	t.Result = calcManaShield(pl, t.Result)
	
	---------------------
	if vars.legendaries and vars.legendaries[id] and table.find(vars.legendaries[id], 15) then
		if pl.Unconscious==0 and pl.Dead==0 and pl.Eradicated==0 then
			if vars.legendaryProtectionCooldown[id]==nil then
				vars.legendaryProtectionCooldown[id]=0
			end		
			if t.Result>=pl.HP and Game.Time>vars.legendaryProtectionCooldown[id] then
				--calculate healing
				for i=0,Party.High do
					if Party[i]:GetIndex()==id then
						Party[i].HP=Party[i]:GetFullHP()/4
					end
				end
				vars.legendaryProtectionCooldown[id] = Game.Time + const.Minute * 150
				Game.ShowStatusText("Legendary power saves you from lethal damage")
				t.Result=0
			end
		end
	end
	--seraphim
	if table.find(seraphClass, pl.Class) and pl.Unconscious==0 and pl.Dead==0 and pl.Eradicated==0 then
		if vars.divineProtectionCooldown[id]==nil then
			vars.divineProtectionCooldown[id]=0
		end		
		if t.Result>=pl.HP and Game.Time>vars.divineProtectionCooldown[id] then
				--calculate healing
			heal=round(GetMaxHP(pl)*0.25)
			for i=0,Party.High do
				if Party[i]:GetIndex()==id then
					evt[i].Add("HP",heal)
				end
			end
			vars.divineProtectionCooldown[id] = Game.Time + const.Minute * 150
			Game.ShowStatusText("Divine Protection saves you from lethal damage")
			t.Result=math.min(t.Result, pl.HP-1)
		end	
	end
	
	if Game.BolsterAmount>=300 then
		RunNextTick(function()
			local fullHP=pl:GetFullHP()
			local id=pl:GetIndex()
			if vars.legendaries and vars.legendaries[id] and table.find(vars.legendaries[id], 30) then
				fullHP=math.max(fullHP,pl:GetFullSP())
				fullHP=fullHP*manaShieldManaEfficiency(pl)
			end
			local currentHP=pl.HP
			if currentHP<-fullHP then
				pl.Dead=Game.Time
				pl.SP=0
			end
			if currentHP<-fullHP*2 then
				pl.Eradicated=Game.Time
			end
			if vars.insanityMode and enableDisintegrate and currentHP<-fullHP*10 and Party.Count>1 then
				for i=0,Party.High do
					if Party[i]:GetIndex()==id then
						Game.PlaySound(4833+pl.Voice*100)
						DismissCharacter(i)
						Game.ShowStatusText("Disintegrated")
						return
					end
				end
			end
		end)
	end
end

-- from zzMaw_Mapping:1 -- map affixes 1/2/10 vs the player
local function pstage_mapAffixesPlayer(t)
	local data=DamageState.getCustomAttacker() or WhoHitPlayer()
	local mon=data and data.Monster
	if mon and Multiplayer and mon.AIType==Multiplayer.PUPPET_AITYPE then
		mon=nil
	end
	if mon and t.Result>0 and getMapAffixPower(1) then
		t.Result=t.Result*(1+getMapAffixPower(1)/100)
	end
	if getMapAffixPower(2) then
		if math.random()<getMapAffixPower(2)/100 then
			t.Result=t.Result*2
		end
	end
	if mon and t.Result>0 and getMapAffixPower(10) then
		local hp=t.Player:GetFullHP()
		t.Result=t.Result+hp*getMapAffixPower(10)/100
	end
end

-- from zzMAWStatusMsg:4 -- remote-owner zero (solo-active MP guard)
local function pstage_remoteOwnerZeroPlayer(t)
	local source = WhoHitPlayer()
	local obj = source and source.Object
	if obj and bit.And(obj.Bits, REMOTE_OWNER_BIT) > 0 then
		if not Damage.FRIENDLY_FIRE or not table.find(aoespellsMultiplayer, source.Spell) then
			t.Result = 0
			t.Stop = true
		end
	end
end

local ppipe = MawCore.Pipeline.new("DamageToPlayer", {
	"remote-owner-zero",	-- [gates] another player's hit on us
	-- tier 1: was General file-scope
	"item-refresh",			-- [reactions] deferred itemStats refresh
	"death-seed-mark",		-- [reactions] madness death-seed marker
	"damage-recompute",		-- [base] THE replacement (dodge, monster damage, disease, ...)

	-- tier 2: was GameInitialized2-registered
	"boss-affixes-player",	-- [reactions] boss on-hit effects
	"survival-gate",		-- [gates]
	-- tier 3: was Global file-scope
	"map-affixes-player",	-- [mult]
	"legendaries-and-shields",	-- [mult/reactions] incl. mana shield + divine protection
})

ppipe:on("item-refresh",        "zzMaw-Items:3595",      pstage_itemRefresh)
ppipe:on("death-seed-mark",     "zzMaw-Monsters:2552",   pstage_deathSeedMark)
ppipe:on("damage-recompute",    "zzMaw-Stats:735",       pstage_damageRecompute)
ppipe:on("boss-affixes-player", "zzMaw-Monsters:3269",   pstage_bossAffixesPlayer)
ppipe:on("survival-gate",       "zzMaw-Survival:309",    pstage_survivalGatePlayer)
ppipe:on("legendaries-and-shields", "zzMaw_Legendaries:53", pstage_legendariesAndShields)
ppipe:on("map-affixes-player",  "zzMaw_Mapping:1",       pstage_mapAffixesPlayer)
ppipe:on("remote-owner-zero",   "zzMAWStatusMsg:4",      pstage_remoteOwnerZeroPlayer)

Damage.playerPipe = ppipe

function Damage.runPlayer(t)
	ppipe:run(t)
end

function Damage.start()
	MawCore.Engine.trackEventDamageAll()
	function events.ItemAdditionalDamage()
		itemAddOnNext = true
	end
	function events.PlayerAttacked(t)
		if Damage.FRIENDLY_FIRE then
			return
		end
		local obj = t.Attacker and t.Attacker.Object
		if obj and bit.And(obj.Bits, REMOTE_OWNER_BIT) > 0 then
			t.Handled = true
		end
	end
end
