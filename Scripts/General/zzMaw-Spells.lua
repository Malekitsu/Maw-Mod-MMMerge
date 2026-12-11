local u1, u2, u4, i1, i2, i4 = mem.u1, mem.u2, mem.u4, mem.i1, mem.i2, mem.i4
local hook, autohook, autohook2, asmpatch = mem.hook, mem.autohook, mem.autohook2, mem.asmpatch
local max, min, floor, ceil, round, random = math.max, math.min, math.floor, math.ceil, round, math.random
local format = string.format
local MS = Merge.ModSettings

local mmver = offsets.MMVersion
function mmv(...)
	local r = select(mmver - 5, ...)
	assert(r ~= nil)
	return r
end

local function getPartyIndex(player)
	for i, pl in Party do
		if pl == player then
			return i
		end
	end
end

function events.KeyDown(t)
	if Game.CurrentScreen==8 and t.Key==removeBuffsKey then
		vars.mawbuff={}
		Game.ShowStatusText("All buffs have been removed")
	end
end

local function getSpellQueueData(spellQueuePtr, targetPtr)
	-- find active queue slot
	local i, foundNpc = 0 -- might be the case where there is only npc spell in queue, which makes my code error with "no active spell queue slot found"
	while i2[spellQueuePtr] == 0 or i2[spellQueuePtr + 4] == 49 do -- 49 is workaround for merge mechanism, where hireling spells are represented by 49 roster index in party index field, which causes a bug
		if i2[spellQueuePtr + 4] == 49 then
			foundNpc = true
		end
		spellQueuePtr = spellQueuePtr + 0x14
		i = i + 1
		if i >= 10 then
			if foundNpc then
				return -- no active spell queue slot found, but there is npc spell in queue, which we don't care about
			else
				error("No active spell queue slot found") -- not a single spell in queue, invalid state
			end
		end
	end
	local t = {Spell = i2[spellQueuePtr], Caster = Party.PlayersArray[i2[spellQueuePtr + 2]]}
	t.SpellSchool = ceil(t.Spell / 11)
	local flags = u2[spellQueuePtr + 8]
	if flags:And(0x10) ~= 0 then -- caster is target
		t.Caster = Party[i2[spellQueuePtr + 4]]
	end
    t.CasterIndex = getPartyIndex(t.Caster)

	if flags:And(1) ~= 0 then
		t.FromScroll = true
		t.Skill, t.Mastery = SplitSkill(u2[spellQueuePtr + 0xA])
	else
		if mmver > 6 then
			t.Skill, t.Mastery = SplitSkill(t.Caster:GetSkill(const.Skills.Fire + t.SpellSchool - 1))
		else -- no GetSkill
			t.Skill, t.Mastery = SplitSkill(t.Caster.Skills[const.Skills.Fire + t.SpellSchool - 1]) -- TODO: factor in "of X magic" rings
		end
	end

	local targetIdKey = mmv("TargetIndex", "TargetIndex", "TargetRosterId")
	if targetPtr then
		if type(targetPtr) == "number" then
			t[targetIdKey], t.Target = internal.GetPlayer(targetPtr)
		else
			t[targetIdKey], t.Target = targetPtr:GetIndex(), targetPtr
		end
	else
		-- the field can hold a stale value (a direct cast at a monster leaves its
		-- index there); anything that isn't a party slot means the caster
		local idx = i2[spellQueuePtr + 4]
		local pl = (idx >= 0 and idx <= Party.High) and Party[idx] or t.Caster
		t[targetIdKey], t.Target = pl:GetIndex(), pl
	end
	return t
end

--personality bonus curve for healing, pure in (personality, level)
function getHealPersonalityBonus(personality, level)
	return personality/math.min(1000+level*3, 4000)
end

function getHealSpellMultiPlier(pl)
	local mult=1
	--crit
	local critChance, critMult, success=getCritInfo(pl,"heal")
	--heal crit disabled
	success=false
	if success then
		mult=critMult
	end
	--personality bonus for healing only
	local statBonus=getHealPersonalityBonus(pl:GetPersonality(), pl.LevelBase)
	mult=mult*(1+statBonus)
	if getMapAffixPower(31) then
		mult=mult*(1-getMapAffixPower(31)/100)
	end
	return mult, success
end

-- START OF ACTUAL CHANGES --

-------------------------------------------------
------------------SPELL CHANGES------------------
-------------------------------------------------
--hour of power buff list
local hopList = {8, 9, 14, 15}

local REVIVE_RECOVERY={
	[const.Condition.Unconscious]=60,
	[const.Condition.Dead]=120,
	[const.Condition.Eradicated]=180,
}

function MawReviveRecovery(pl, cured)
	local c=const.Condition
	local worst=pl.Eradicated~=0 and c.Eradicated or pl.Dead~=0 and c.Dead or pl.Unconscious~=0 and c.Unconscious
	if not worst or worst>cured then
		return
	end
	local delay=pl.RecoveryDelay
	pl:SetRecoveryDelay(REVIVE_RECOVERY[worst])
	pl.RecoveryDelay=math.max(pl.RecoveryDelay, delay)
end

local function skipRemoteCast(t)
	if t.MultiplayerData then
		t.MultiplayerData.skipped=true
	end
end

local DIVINE_INTERVENTION_COOLDOWN=const.Day

function events.PlayerCastSpell(t)
	if t.SpellId~=const.Spells.DivineIntervention or not evt.IsPlayerInParty(t.PlayerIndex) then
		return
	end
	vars.divineInterventionTime=vars.divineInterventionTime or {}
	local last=vars.divineInterventionTime[t.PlayerIndex]
	local pl=t.Player
	if last and Game.Time<last+DIVINE_INTERVENTION_COOLDOWN then
		pl.DevineInterventionCasts=3
		return
	end
	pl.DevineInterventionCasts=0
	local index, castTime=t.PlayerIndex, Game.Time
	RunNextTick(function()
		if pl.DevineInterventionCasts>0 then
			vars.divineInterventionTime[index]=castTime
		end
	end)
end

--modify Spells
function events.PlayerCastSpell(t)
	--refresh everyone before and after casting
	mawRefresh(t.PlayerIndex)
	RunNextTick(function()
		mawRefresh("all")
	end)
	
	local partyHP=0
	for i=0,Party.High do
		if Party[i].Dead==0 and Party[i].Eradicated==0 then
			partyHP=partyHP+Party[i].HP
		end
	end
	
	local currentPl=Game.CurrentPlayer
	if not t.RemoteData and table.find(assassinClass, t.Player.Class) then
		skipRemoteCast(t)
		return
	end
	for i=0,Party.High do
		if Party[i]:GetIndex()==t.PlayerIndex then
			Game.CurrentPlayer=i
			ascension()
		end
	end
	Game.CurrentPlayer=currentPl
	
	if t.IsSpellScroll then -- disable for scrolls
		if t.MultiplayerData then
			t.MultiplayerData.skipped=true
		end
		return
	end
	if t.RemoteData and t.RemoteData.skipped then
		return
	end
	if not t.RemoteData and t.Player.SP<t.SPCost then
		return
	end
	--Invisibility
	if t.SpellId==19 then
		if not t.RemoteData and (Party.EnemyDetectorRed or Party.EnemyDetectorYellow) then
			skipRemoteCast(t)
			return
		end
		if not t.RemoteData then
			RunNextTick(function()
				invisCasted={true,t.Skill,t.Mastery}
				mawBuffs()
			end)
			if t.MultiplayerData then
				t.MultiplayerData[1]=invisCasted
			end
		--online code
		elseif t.RemoteData then
			invisCasted=t.RemoteData[1]
			mawBuffs()
		end
	end
	
	--cure curse
	if t.SpellId==49 then
		if not t.RemoteData then
			local sp=healingSpells[49]
			local s,m=SplitSkill(t.Player:GetSkill(const.Skills.Spirit))
			local baseHeal=sp.Base[m]+sp.Scaling[m]*s
			local mult, gotCrit=getHealSpellMultiPlier(t.Player)
			
			totHeal=baseHeal*mult
			if gotCrit then
				Game.ShowStatusText(string.format("You Heal for " .. round(totHeal) .. " Hit points(crit)"))
			else
				Game.ShowStatusText(string.format("You Heal for " .. round(totHeal) .. " Hit points"))
			end
		end
		--end of healing calculation
		if t.TargetKind == 3 then
			t.MultiplayerData[1]=round(totHeal) --total heal
			t.MultiplayerData[2]=gotCrit --crit 
		elseif t.TargetKind == 4 and t.RemoteData then
			local healData = t.RemoteData
			local name = Multiplayer.client_name(t.RemoteData.client_id)

			Party[t.TargetId].HP=math.min(Party[t.TargetId].HP+healData[1],GetMaxHP(Party[t.TargetId]))
			if Party[t.TargetId].HP>0 then
				MawReviveRecovery(Party[t.TargetId], const.Condition.Unconscious)
				Party[t.TargetId].Unconscious=0
			end
			if Party.High==0 and healData[2] then
				Game.ShowStatusText(string.format(name .. " heals you for " .. healData[1] .. " hit points(crit)"))
			elseif Party.High==0 then
				Game.ShowStatusText(string.format(name .. " heals you for " .. healData[1] .. " hit points"))
			elseif	healData[2] then
				Game.ShowStatusText(string.format(name .. " heals " .. Party[t.TargetId].Name .. " for " .. healData[1] .. " hit points(crit)"))
			else
				Game.ShowStatusText(string.format(name .. " heals " .. Party[t.TargetId].Name .. " for " .. healData[1] .. " hit points"))
			end
		elseif t.TargetKind == 4 and not t.RemoteData then
			local maxHP = GetMaxHP(Party[t.TargetId])
			local overheal = math.max(0, round(totHeal) - (maxHP - Party[t.TargetId].HP))
			Party[t.TargetId].HP=math.min(Party[t.TargetId].HP+round(totHeal),maxHP)
			if Party[t.TargetId].HP>0 then
				MawReviveRecovery(Party[t.TargetId], const.Condition.Unconscious)
				Party[t.TargetId].Unconscious=0
			end
			processHealLegendaries(t.Player, 49, const.Skills.Spirit, round(totHeal), overheal, true)
		end
	end
	
	--heroism
	if t.SpellId==const.Spells.Heroism and vars.MAWSETTINGS.buffRework~="ON" then
		if not t.RemoteData then
			t.Skill = 0
			local s,m = SplitSkill(t.Player:GetSkill(const.Skills.Spirit))
			local power = 10 + s * m/2
			local duration = Game.Time + (2 + s) * const.Hour
			if Party.SpellBuffs[9].Power <= power then
				Party.SpellBuffs[9].Power = power
				Party.SpellBuffs[9].Skill = m
				Party.SpellBuffs[9].ExpireTime= duration
			end
			if t.MultiplayerData then
				t.MultiplayerData[1]=power
				t.MultiplayerData[2]=m
				t.MultiplayerData[3]=duration
			end
		elseif t.RemoteData then
			if Party.SpellBuffs[9].Power<=	t.RemoteData[1] then
				Party.SpellBuffs[9].Power = t.RemoteData[1]
				Party.SpellBuffs[9].Skill = t.RemoteData[2]
				Party.SpellBuffs[9].ExpireTime = t.RemoteData[3]
			end
		end
	end
	--raise dead removes erad at GM
	if t.SpellId == 53 then
		if t.TargetKind == 4 and not t.RemoteData then
			local s,m=SplitSkill(t.Player:GetSkill(const.Skills.Spirit))
			MawReviveRecovery(Party[t.TargetId], m>=4 and const.Condition.Eradicated or const.Condition.Dead)
			if m>=4 then
				Party[t.TargetId].Unconscious=0
				Party[t.TargetId].Dead=0
				Party[t.TargetId].Eradicated=0
				Party[t.TargetId].HP=math.max(Party[t.TargetId].HP,1)
			end
		end
	end
	--resurrection
	if t.SpellId == 55 then
		if not t.RemoteData then
			local sp=healingSpells[55]
			local s,m=SplitSkill(t.Player:GetSkill(const.Skills.Spirit))
			local baseHeal=sp.Base[m]+sp.Scaling[m]*s
			
			local mult, gotCrit=getHealSpellMultiPlier(t.Player)
			
			totHeal=baseHeal*mult

			if gotCrit then
				Game.ShowStatusText(string.format("You Heal for " .. round(totHeal) .. " Hit points(crit)"))
			else
				Game.ShowStatusText(string.format("You Heal for " .. round(totHeal) .. " Hit points"))
			end
		end
		--end of healing calculation
		if t.TargetKind == 3 then
			t.MultiplayerData[1]=round(totHeal) --total heal
			t.MultiplayerData[2]=gotCrit --crit 
			return
		elseif t.TargetKind == 4 and t.RemoteData then
			local healData = t.RemoteData
			local name = Multiplayer.client_name(t.RemoteData.client_id)

			Party[t.TargetId].HP=math.min(Party[t.TargetId].HP+healData[1],GetMaxHP(Party[t.TargetId]))
			if Party[t.TargetId].HP>0 then
				MawReviveRecovery(Party[t.TargetId], const.Condition.Unconscious)
				Party[t.TargetId].Unconscious=0
			end
			if Party.High==0 and healData[2] then
				Game.ShowStatusText(string.format(name .. " heals you for " .. healData[1] .. " hit points(crit)"))
			elseif Party.High==0 then
				Game.ShowStatusText(string.format(name .. " heals you for " .. healData[1] .. " hit points"))
			elseif	healData[2] then
				Game.ShowStatusText(string.format(name .. " heals " .. Party[t.TargetId].Name .. " for " .. healData[1] .. " hit points(crit)"))
			else
				Game.ShowStatusText(string.format(name .. " heals " .. Party[t.TargetId].Name .. " for " .. healData[1] .. " hit points"))
			end
		elseif t.TargetKind == 4 and not t.RemoteData then
			local maxHP = GetMaxHP(Party[t.TargetId])
			local overheal = math.max(0, round(totHeal) - (maxHP - Party[t.TargetId].HP))
			if Party[t.TargetId].Dead>0 or Party[t.TargetId].Eradicated>0 then
				MawReviveRecovery(Party[t.TargetId], const.Condition.Eradicated)
				local hp=Party[t.TargetId].HP
				RunNextTick(function()
					Party[t.TargetId].HP=math.max(hp+round(totHeal), round(totHeal))
				end)
			else
				Party[t.TargetId].HP=math.min(Party[t.TargetId].HP+round(totHeal),maxHP)
				if Party[t.TargetId].HP>0 then
					MawReviveRecovery(Party[t.TargetId], const.Condition.Unconscious)
					Party[t.TargetId].Unconscious=0
				end
			end
			processHealLegendaries(t.Player, 55, const.Skills.Spirit, round(totHeal), overheal, true)
		end
	end
	
	--lesser heal
	if t.SpellId == 68 then
		if not t.RemoteData and table.find(dkClass, t.Player.Class) then
			skipRemoteCast(t)
			return
		end
		if not t.RemoteData then
			local sp=healingSpells[68]
			local s,m=SplitSkill(t.Player:GetSkill(const.Skills.Body))
			local baseHeal=sp.Base[m]+sp.Scaling[m]*s
			
			local mult, gotCrit=getHealSpellMultiPlier(t.Player)
			
			totHeal=baseHeal*mult

			--remove base heal
			tooltipHeal=totHeal
			totHeal=round(totHeal-(5+(m+1)*s))
			if gotCrit then
				Game.ShowStatusText(string.format("You Heal for " .. round(tooltipHeal) .. " Hit points(crit)"))
			else
				Game.ShowStatusText(string.format("You Heal for " .. round(tooltipHeal) .. " Hit points"))
			end
		end
		--end of healing calculation
		if t.TargetKind == 3 and t.MultiplayerData then
			t.MultiplayerData[1]=round(totHeal) --bonus heal
			t.MultiplayerData[2]=gotCrit --crit 
			t.MultiplayerData[3]=round(tooltipHeal) --total heal
			return
		elseif t.TargetKind == 4 and t.RemoteData then
			local healData = t.RemoteData
			local name = Multiplayer.client_name(t.RemoteData.client_id)

			Party[t.TargetId].HP=Party[t.TargetId].HP+healData[1]
			if Party[t.TargetId].HP>0 then
				MawReviveRecovery(Party[t.TargetId], const.Condition.Unconscious)
				Party[t.TargetId].Unconscious=0
			end
			if Party.High==0 and healData[2] then
				Game.ShowStatusText(string.format(name .. " heals you for " .. healData[3] .. " hit points(crit)"))
			elseif Party.High==0 then
				Game.ShowStatusText(string.format(name .. " heals you for " .. healData[3] .. " hit points"))
			elseif	healData[2] then
				Game.ShowStatusText(string.format(name .. "  heals " .. Party[t.TargetId].Name .. " for " .. healData[3] .. " hit points(crit)"))
			else
				Game.ShowStatusText(string.format(name .. " heals " .. Party[t.TargetId].Name .. " for " .. healData[3] .. " hit points"))
			end
		elseif t.TargetKind == 4 and not t.RemoteData then
			local maxHP = GetMaxHP(Party[t.TargetId])
			local overheal = math.max(0, round(totHeal) - (maxHP - Party[t.TargetId].HP))
			Party[t.TargetId].HP=Party[t.TargetId].HP+round(totHeal)
			if Party[t.TargetId].HP>0 then
				MawReviveRecovery(Party[t.TargetId], const.Condition.Unconscious)
				Party[t.TargetId].Unconscious=0
			end
			processHealLegendaries(t.Player, 68, const.Skills.Body, round(totHeal), overheal, true)
		end
	end
	
	--REGENERATION
	if t.SpellId==71 and vars.MAWSETTINGS.buffRework~="ON" then
		if not t.RemoteData then
			RunNextTick(function()
				regenerationCasted={true,t.Skill,t.Mastery}
				for i=0, Party.High do
					mem.call(0x4A6FCE, 1, mem.call(0x42D747, 1, mem.u4[0x75CE00]), const.Spells.Regeneration, i)
				end
				mawBuffs()
			end)
			if t.MultiplayerData then
				t.MultiplayerData[1]=regenerationCasted
			end
		--online code
		elseif t.RemoteData then
			regenerationCasted=t.RemoteData[1]
			mawBuffs()
		end
	end
	
	--cure disease, reworked to greater heal
	if t.SpellId==74 then
		if not t.RemoteData and table.find(dkClass, t.Player.Class) then
			skipRemoteCast(t)
			return
		end
		if not t.RemoteData then
			local sp=healingSpells[74]
			local s,m=SplitSkill(t.Player:GetSkill(const.Skills.Body))
			local baseHeal=sp.Base[m]+sp.Scaling[m]*s
			
			local mult, gotCrit=getHealSpellMultiPlier(t.Player)
			
			totHeal=baseHeal*mult

			if gotCrit then
				Game.ShowStatusText(string.format("You Heal for " .. round(totHeal) .. " Hit points(crit)"))
			else
				Game.ShowStatusText(string.format("You Heal for " .. round(totHeal) .. " Hit points"))
			end
		end
		--end of healing calculation
		if t.TargetKind == 3 then
			t.MultiplayerData[1]=round(totHeal) --total heal
			t.MultiplayerData[2]=gotCrit --crit 
			return
		elseif t.TargetKind == 4 and t.RemoteData then
			local healData = t.RemoteData
			local name = Multiplayer.client_name(t.RemoteData.client_id)

			Party[t.TargetId].HP=math.min(Party[t.TargetId].HP+healData[1],GetMaxHP(Party[t.TargetId]))
			if Party[t.TargetId].HP>0 then
				MawReviveRecovery(Party[t.TargetId], const.Condition.Unconscious)
				Party[t.TargetId].Unconscious=0
			end
			if Party.High==0 and healData[2] then
				Game.ShowStatusText(string.format(name .. " heals you for " .. healData[1] .. " hit points(crit)"))
			elseif Party.High==0 then
				Game.ShowStatusText(string.format(name .. " heals you for " .. healData[1] .. " hit points"))
			elseif	healData[2] then
				Game.ShowStatusText(string.format(name .. " heals " .. Party[t.TargetId].Name .. " for " .. healData[1] .. " hit points(crit)"))
			else
				Game.ShowStatusText(string.format(name .. " heals " .. Party[t.TargetId].Name .. " for " .. healData[1] .. " hit points"))
			end
		elseif t.TargetKind == 4 and not t.RemoteData then
			local maxHP = GetMaxHP(Party[t.TargetId])
			local actualHeal = math.min(round(totHeal), maxHP - Party[t.TargetId].HP)
			local overheal = round(totHeal) - actualHeal
			Party[t.TargetId].HP = Party[t.TargetId].HP + actualHeal
			if Party[t.TargetId].HP>0 then
				MawReviveRecovery(Party[t.TargetId], const.Condition.Unconscious)
				Party[t.TargetId].Unconscious=0
			end
			processHealLegendaries(t.Player, 74, const.Skills.Body, round(totHeal), overheal, true)
		end
	end
	
	--protection from Magic, no need for online code
	if t.SpellId==75 and vars.MAWSETTINGS.buffRework~="ON" then
		local s,m = SplitSkill(t.Player:GetSkill(const.Skills.Body))
		if m>=4 then
			t.Skill=10
		else
			t.Skill=math.min(t.Skill,10)
		end
	end
-- power cure
if t.SpellId == 77 then
  local totHeal, tooltipHeal, gotCrit = 0, 0, false

  if not t.RemoteData then
    -- === calcul local ===
    local sp = healingSpells and healingSpells[77] or nil
    t.Skill = 0

    local bodySkill = (t.Player and t.Player.GetSkill and t.Player:GetSkill(const.Skills.Body)) or 0
    local s, m = SplitSkill(bodySkill or 0)
    s = s or 0
    m = m or 1

    local base = (sp and sp.Base and sp.Base[m]) or 0
    local scale = (sp and sp.Scaling and sp.Scaling[m]) or 0
    local baseHeal = base + scale * s

    local multFn = (type(getHealSpellMultiPlier) == "function") and getHealSpellMultiPlier or function() return 1, false end
    local mult; mult, gotCrit = multFn(t.Player)

    local rawTotal = (baseHeal or 0) * (mult or 1)
    tooltipHeal = round(rawTotal or 0)

    -- retire le "base heal" pour rester aligné avec ton tooltip
    totHeal = round((rawTotal or 0) - (10 + 5 * s))
    if totHeal < 0 then totHeal = 0 end

    if gotCrit then
      Game.ShowStatusText("You heal the party for " .. tooltipHeal .. " hit points (crit)")
    else
      Game.ShowStatusText("You heal the party for " .. tooltipHeal .. " hit points")
    end
  end

  -- === application du soin ===
  if not t.RemoteData then
    local applyHeal = tonumber(totHeal) or 0
    local totalOverheal = 0
    if applyHeal ~= 0 then
      for i = 0, Party.High do
        local maxHP = GetMaxHP(Party[i])
        local overhealI = math.max(0, applyHeal - (maxHP - Party[i].HP))
        totalOverheal = totalOverheal + overhealI
        Party[i].HP = math.min(Party[i].HP + applyHeal, maxHP)
        if Party[i].HP > 0 then
          MawReviveRecovery(Party[i], const.Condition.Unconscious)
        end
      end
    end
    local tgt = t.TargetId
    if tgt and Party[tgt] and (Party[tgt].HP or 0) > 0 then
      Party[tgt].Unconscious = 0
    end
    processHealLegendaries(t.Player, 77, const.Skills.Body, applyHeal * (Party.High + 1), totalOverheal)

    if t.MultiplayerData then
      t.MultiplayerData[1] = round(applyHeal)       -- bonus heal appliqué
      t.MultiplayerData[2] = gotCrit               -- crit bool
      t.MultiplayerData[3] = round(tooltipHeal)    -- heal total affiché
    end

  else
    -- === branche Remote ===
    local healData = t.RemoteData or {}
    local applyHeal = tonumber(healData[1]) or 0
    local crit = not not healData[2]
    local shown = tonumber(healData[3]) or applyHeal

    if applyHeal ~= 0 then
      for i = 0, Party.High do
        Party[i].HP = (Party[i].HP or 0) + applyHeal
        if Party[i].HP > 0 then
          MawReviveRecovery(Party[i], const.Condition.Unconscious)
        end
      end
    end
    local tgt = t.TargetId
    if tgt and Party[tgt] and (Party[tgt].HP or 0) > 0 then
      Party[tgt].Unconscious = 0
    end

    local name = (Multiplayer and Multiplayer.client_name and Multiplayer.client_name(healData.client_id)) or "Ally"
    if crit then
      Game.ShowStatusText(name .. " heals the party for " .. shown .. " hit points (crit)")
    else
      Game.ShowStatusText(name .. " heals the party for " .. shown .. " hit points")
    end
  end
end

	
	--Day of the Gods
	if t.SpellId==83 then
		if not t.RemoteData then
			RunNextTick(function()
				DoGCasted={true,t.Skill,t.Mastery}
				mawBuffs()
			end)
			if t.MultiplayerData then
				t.MultiplayerData[1]=DoGCasted
			end
		--online code
		elseif t.RemoteData then
			DoGCasted=t.RemoteData[1]
			mawBuffs()
		end
	end
	--protection spells
	protectionSpells={[25]={17,14} ,[69]={1,18} ,[36]={4,15} ,[3]={6,12} ,[58]={12,17} ,[14]={0,13} } --first value is spell ID, second is school skill ID
	if protectionSpells[t.SpellId] then
		local buffId=protectionSpells[t.SpellId][1]
		if not t.RemoteData then
			t.Skill=1
			local s,m = SplitSkill(t.Player:GetSkill(protectionSpells[t.SpellId][2]))
			local power=s*math.min(m,3)
			RunNextTick(function()
				Party.SpellBuffs[buffId].Power = power
				Party.SpellBuffs[buffId].Skill = t.Mastery
				Party.SpellBuffs[buffId].ExpireTime = Game.Time+const.Hour*s
			end)
			if t.MultiplayerData then
				t.MultiplayerData[1]=power
				t.MultiplayerData[2]=Game.Time+const.Hour*s
			end
		--online code
		elseif t.RemoteData then
			Party.SpellBuffs[buffId].Power=t.RemoteData[1]
			Party.SpellBuffs[buffId].ExpireTime = t.RemoteData[2]
		end
	end
	
	--day of the gods
	if t.SpellId==85 then
		if not t.RemoteData then
			RunNextTick(function()
				DoPCasted={true,t.Skill,t.Mastery}
				mawBuffs()
			end)
			if t.MultiplayerData then
				t.MultiplayerData[1]=DoPCasted
			end
		--online code
		elseif t.RemoteData then
			DoPCasted=t.RemoteData[1]
			mawBuffs()
		end
	end
	
	local applyHoP = function(s, m)
		--calculate some common values
		local sharedPower = s + 5 --Bless/Haste/Stoneskin power value
		local commonTime = Game.Time + const.Hour
		if m == 3 then commonTime = commonTime + s * const.Hour end --Expiration for M Bless/Shield/Stoneskin
		if m > 3 then commonTime = commonTime + 5 * s * const.Hour end --Expiration for GM Bless/Shield/Stoneskin
		
		--start with Bless
		local buffId = const.PlayerBuff.Bless
		
		for i=0,Party.High do
			if Party[i].SpellBuffs[buffId].Power <= sharedPower then
				Party[i].SpellBuffs[buffId].Power = sharedPower
				Party[i].SpellBuffs[buffId].Skill = m
				Party[i].SpellBuffs[buffId].ExpireTime = commonTime
			end
		end
		
		for _, buffId in ipairs(hopList) do
			local power = sharedPower
			local expireTime = commonTime
			
			if buffId == const.PartyBuff.Haste then
				expireTime = Game.Time + const.Hour + (m + 1) * m * Const.Minute * s
			elseif buffId == const.PartyBuff.Heroism then
				power = 10 + s -- nerf * m / 2
				expireTime = Game.Time + (2 + s * (m + 1)) * const.Hour
			end
			
			if Party.SpellBuffs[buffId].Power <= power then
				Party.SpellBuffs[buffId].Power = power
				Party.SpellBuffs[buffId].Skill = m
				Party.SpellBuffs[buffId].ExpireTime = expireTime
			end
		end
	end
	
	--Hour of Power
	if t.SpellId==const.Spells.HourOfPower then
		if not t.RemoteData then
			t.Skill = 0
			local s,m = SplitSkill(t.Player:GetSkill(const.Skills.Light))
			applyHoP(s, m)
			if t.MultiplayerData then
				t.MultiplayerData[1] = s
				t.MultiplayerData[2] = m
			end
		elseif t.RemoteData then
			applyHoP(t.RemoteData[1], t.RemoteData[2])
		end
	end
	
	local partyHP2=0
	for i=0,Party.High do
		if Party[i].Dead==0 and Party[i].Eradicated==0 then
			partyHP2=partyHP2+Party[i].HP
		end
	end
	if partyHP2>partyHP and (Party.EnemyDetectorRed or Party.EnemyDetectorYellow) then	
		local healing=partyHP2-partyHP
		local id=t.PlayerIndex
		vars.healingDone=vars.healingDone or {}
		vars.healingDone[id]=vars.healingDone[id] or 0
		vars.healingDone[id]=vars.healingDone[id] + healing
		mapvars.healingDone=mapvars.healingDone or {}
		mapvars.healingDone[id]=mapvars.healingDone[id] or 0
		mapvars.healingDone[id]=mapvars.healingDone[id] + healing
	end
end

------------------------------------------------------
--Protection from Magic: immunity to Unconscious------
------------------------------------------------------
function events.DoBadThingToPlayer(t)
	if not t.Allow or t.Thing ~= const.MonsterBonus.Uncon then
		return
	end
	local buff = Party.SpellBuffs[const.PartyBuff.ProtectionFromMagic]
	if buff and buff.ExpireTime > Game.Time then
		t.Allow = false
		Game.ShowStatusText(string.format("Protection from Magic keeps %s conscious", t.Player.Name))
	end
end

------------------------------------------------------
--online data are processed in zzMAW-Multiplayer.lua--
------------------------------------------------------

--tick event to manually override buffs, as code seems to be unreliable (might be to recent skill limit removal
function mawBuffs()
	if DoGCasted and DoGCasted[1] then
		local power=DoGCasted[3]*5+DoGCasted[2]*DoGCasted[3]/2
		Party.SpellBuffs[2].Power = power
		Party.SpellBuffs[2].ExpireTime = Game.Time+const.Hour*DoGCasted[2]*2
		Sleep(1)
		DoGCasted[1]=false
	end
	if DoPCasted and DoPCasted[1] then
		local power=DoPCasted[2]*DoPCasted[3]/2
		--day of protection buff list
		local dopList = {0, 1, 4, 6, 12, 17}
		for i=1,#dopList do
			Party.SpellBuffs[dopList[i]].Power = power
			Party.SpellBuffs[dopList[i]].ExpireTime = Game.Time+const.Hour*DoPCasted[2]*2
		end
		Sleep(1)
		DoPCasted[1]=false
	end
	if invisCasted and invisCasted[1] then
		local m=invisCasted[3]-2
		local duration=m*15+m*invisCasted[2]
		Party.SpellBuffs[11].Power = invisCasted[2]
		Party.SpellBuffs[11].ExpireTime = Game.Time+duration*const.Minute*1.5
		Sleep(1)
		invisCasted[1]=false
	end
	if regenerationCasted and regenerationCasted[1] then
		for i=0, Party.High do
			Buff=Party[i].SpellBuffs[const.PlayerBuff.Regeneration]
			Buff.Power=0
			Buff.Skill=JoinSkill(regenerationCasted[2], regenerationCasted[3])
			Buff.ExpireTime=Game.Time+const.Hour*regenerationCasted[2]
			regenerationCasted[1]=false
		end
	end
	--refresh stats
	mawRefresh("all")
end

--invis fix for wall of mist
function events.AfterLoadMap()
	if Map.Name=="7d11.blv" and Party.X>-4698 and Party.X<2906 then
		Party.SpellBuffs[11].ExpireTime = Game.Time+const.Hour*10
	end
end

------------------------------
--Tooltips and mana cost fix--
------------------------------
function events.GameInitialized2()
	Game.SpellsTxt[18].Name="Chain Lightning"
	Game.SpellsTxt[18].Expert="Spell hits up to 2 times"
	Game.SpellsTxt[18].Master="Spell hits up to 3 times"
	Game.SpellsTxt[18].GM="Spell hits up to 4 times"

	--Invisibility
	Game.SpellsTxt[19].Master="Duration 15+1.5 minutes per point of skill"
	Game.SpellsTxt[19].GM="Duration 30+3 minutes per point of skill"
	--curse
	Game.SpellsTxt[49].Description=string.format(Game.SpellsTxt[49].Description .. "\n\nExpert has 1 hour limit per skill point, Master has 1 day per skill point, Grand has not time limit.")
	Game.SpellsTxt[49].Normal="n/a\n"
	Game.SpellsTxt[49].Expert="5 Mana cost: \ncures 12 + 2 HP per point of skill\n1 hour limit\n"
	Game.SpellsTxt[49].Master="8 Mana cost: \ncures 24 + 4 HP per point of skill\n1 day limit\n"
	Game.SpellsTxt[49].GM="16 Mana cost: \ncures 36 + 6 HP per point of skill\nno limit\n"
	
	--heroism
	Game.SpellsTxt[51].Description="Heroism increases the damage a character does on a successful attack by 10 + 1 point per point of skill in Spirit Magic. This spell affects the entire party at once.\nLasts for 2 hours plus 1 hour per point of skill"
	Game.SpellsTxt[51].Expert="Increases damage by 10 plus 1 per skill point"
	Game.SpellsTxt[51].Master="Increases damage by 10 plus 1.5 per skill point"
	Game.SpellsTxt[51].GM="Increases damage by 10 plus 2 per skill point"

	--greater heal
	Game.SpellsTxt[74].Name="Greater Heal"
	Game.SpellsTxt[74].ShortName="Greater Heal"
	Game.SpellsTxt[74].Normal="n/a\n"
	Game.SpellsTxt[74].Expert="n/a\n"
	
	--Protection from magic
	Game.SpellsTxt[75].Description="Protection from Magic affects the entire party at once, granting immunity to certain spells and monster abilities that cause debilitation conditions.  These are:  Poison, Disease, Stone, Paralyze, and Weak.  Every time this spell saves a character from an effect, it weakens.  The spell can survive 1 attack per point of skill in body magic up to 10 attacks--after that, Protection from Magic is broken."
	
	--protections
	protectionSpells={25,69,36,3,58,14}
	for _, i in ipairs(protectionSpells) do
		Game.SpellsTxt[i].GM="Effect is now passive"
	end
	--day of Gods 
	Game.SpellsTxt[83].Description="Temporarily increases all seven stats on all your characters by 1 per skill in Light Magic.  This spell lasts until you rest."
	Game.SpellsTxt[83].Expert="All stats increased by 10+1 per skill"
	Game.SpellsTxt[83].Master="All stats increased by 15+1.5 per skill"
	Game.SpellsTxt[83].GM="All stats increased by 20+2 per skill"

	--Day of the protection
	Game.SpellsTxt[85].Description="Simultaneously casts Protection from Fire, Air, Water, Earth, Mind, and Body, plus Feather Fall and Wizard Eye on all your characters at two times your skill in Light Magic."
	Game.SpellsTxt[85].Master="All spells cast at 1.5 times skill"
	Game.SpellsTxt[85].GM="All spells cast at 2 times skill"
	

	Game.SpellsTxt[114].Description="Mistform allows the vampire to reduce physical damage by 75%.  However, a vampire in Mistform cannot perform any physical attacks.  Vampires in Mistform are able to use spells and abilities and are affected by spells and abilities."

	
	--store non buff rework tooltips
	storeBaseText={}
	for i=1, Game.SpellsTxt.High do
		storeBaseText[i]=Game.SpellsTxt[i].Description
	end
end

-- shared life overflow fix
function randomizeHP()
	for i, pl in Party do
		pl.HP = random(1, GetMaxHP(pl))
	end
end


local function shouldParticipate(pl)
	if pl.Dead ~= 0 or pl.Eradicated ~= 0 or pl.Stoned ~= 0 then
		return false
	end
	if pl.HP<=0 then
		return false
	end
	return true
end
local function canParticipate(pl)
	if pl.Dead ~= 0 or pl.Eradicated ~= 0 or pl.Stoned ~= 0 then
		return false
	end
	return true
end

function doSharedLife(amount, spellQueueData)
	-- Calculate initial party HP for statistics tracking
	local initialPartyHP=0
	for i=0,Party.High do
		if canParticipate(Party[i]) then
			initialPartyHP=initialPartyHP+Party[i].HP
		end
	end
	
	local pl=spellQueueData.Caster
	local castedByPlayer=false
	local s,m
	if spellQueueData.FromScroll then
		s,m = spellQueueData.Skill, spellQueueData.Mastery
		castedByPlayer=false
	else -- could simply always use table data if it's provided, but this code gets player by CurrentPlayer, not by queue data, so leaving it for now to not change behavior unintentionally
		s,m = SplitSkill(pl:GetSkill(const.Skills.Spirit))
		castedByPlayer=true
	end
	-- Austerity: full base + scaling per point, as the tooltip says (the /2 and the
	-- 3/4-per-point subtraction were leftovers from when this added to the
	-- engine's own Shared Life amount; this hook replaces that code entirely).
	-- Other modes keep the old amount.
	local austerity=vars.AusterityMode
	local totHeal=healingSpells[54].Base[m]+healingSpells[54].Scaling[m]*s
	if not austerity then
		totHeal=healingSpells[54].Base[m]+healingSpells[54].Scaling[m]*s/2
	end
	local gotCrit=false
	local mult=1
	if castedByPlayer then
		mult, gotCrit=getHealSpellMultiPlier(pl)
		totHeal=totHeal*mult
	end		
	if not austerity then
		if m==3 then
			totHeal=totHeal-s*3
		elseif m>=4 then
			totHeal=totHeal-s*4
		end
	end
	totHeal=math.max(totHeal, 0)
	
	if gotCrit then
		Game.ShowStatusText(string.format("Shared Life heals for " .. round(totHeal) .. " Hit points(crit)"))
	else
		Game.ShowStatusText(string.format("Shared Life heals for " .. round(totHeal) .. " Hit points"))
	end
	--calculate total HP and determine which players can safely participate
	local fullHPs = {}	
	local sortedParty = {}
	for i=0,Party.High do
		if canParticipate(Party[i]) then
			table.insert(sortedParty, {player=Party[i], index=i, hp=Party[i].HP})
		end
		fullHPs[i]=GetMaxHP(Party[i])
	end
	-- Sort from highest to lowest HP
	table.sort(sortedParty, function(a, b) return a.hp > b.hp end)
	
	-- Add players from highest to lowest, stop if total would go below 0
	local participatingPlayers = {}
	local totalHP = totHeal
	for i, entry in ipairs(sortedParty) do
		local potentialTotal = totalHP + entry.hp
		if potentialTotal >= 0 then
			table.insert(participatingPlayers, entry)
			totalHP = potentialTotal
		else
			-- Stop adding players to prevent game over
			break
		end
	end

	local healToDistribute = totalHP
	
	-- Set participating players' HP to 0 and prepare for redistribution
	for i, entry in ipairs(participatingPlayers) do
		entry.player.HP = 0
	end
	
	-- Distribute healing to participating players with overhealing redistribution
	if #participatingPlayers > 0 then
		local remaining = healToDistribute
		local maxIterations = 1000 -- Safety limit to prevent infinite loops
		local iterations = 0
		
		while remaining > 0 and iterations < maxIterations do
			iterations = iterations + 1
			local activePlayers = {}
			local minDeficit = math.huge
			
			-- Find players who still need healing
			for i, entry in ipairs(participatingPlayers) do
				local maxHP = fullHPs[entry.index]
				local deficit = maxHP - entry.player.HP
				if deficit > 0 then
					table.insert(activePlayers, entry)
					minDeficit = math.min(minDeficit, deficit)
				end
			end
			
			-- All players at full HP, stop
			if #activePlayers == 0 then break end
			
			-- Calculate how much to give each player this iteration
			local portion = math.min(minDeficit, math.floor(remaining / #activePlayers))
			if portion == 0 and remaining > 0 then
				portion = 1
			end
			
			-- Distribute the portion, collecting any overheal
			local distributed = 0
			for i, entry in ipairs(activePlayers) do
				local maxHP = fullHPs[entry.index]
				local deficit = maxHP - entry.player.HP
				local toGive = math.min(portion, deficit, remaining - distributed)
				
				if toGive > 0 then
					entry.player.HP = entry.player.HP + toGive
					distributed = distributed + toGive
					
					-- If player is now at full HP, any excess goes to others
					if entry.player.HP >= maxHP then
						entry.player.HP = maxHP
					end
				end
			end
			
			remaining = remaining - distributed
			
			if distributed == 0 then break end
		end
	end
	
	-- Wake up unconscious players who now have positive HP
	for i, entry in ipairs(participatingPlayers) do
		if entry.player.HP > 0 then
			MawReviveRecovery(entry.player, const.Condition.Unconscious)
			entry.player.Unconscious = 0
		end
	end
	
	-- Calculate final party HP and track actual healing done for statistics
	local finalPartyHP=0
	for i=0,Party.High do
		if canParticipate(Party[i]) then
			finalPartyHP=finalPartyHP+Party[i].HP
		end
	end
	
	if castedByPlayer then
		if (Party.EnemyDetectorRed or Party.EnemyDetectorYellow) then	
			local actualHealing=finalPartyHP-initialPartyHP
			if actualHealing > 0 then
				local id=pl:GetIndex()
				vars.healingDone=vars.healingDone or {}
				vars.healingDone[id]=vars.healingDone[id] or 0
				vars.healingDone[id]=vars.healingDone[id] + actualHealing
				mapvars.healingDone=mapvars.healingDone or {}
				mapvars.healingDone[id]=mapvars.healingDone[id] or 0
				mapvars.healingDone[id]=mapvars.healingDone[id] + actualHealing
			end
		end
	end
	
	-- Return list of affected player objects
	local affectedPlayers = {}
	for i, entry in ipairs(participatingPlayers) do
		table.insert(affectedPlayers, entry.player)
	end
	return affectedPlayers
end


-- replace shared life code with my own
autohook(0x42A171, function(d)
	local amount = u4[d.ebp - 4]
	local t = getSpellQueueData(d.ebx)
	if not t then
		return -- no player spell, return to original code
	end
	t.Amount = amount
	events.call("HealingSpellPower", t)
	local affectedPlayers = doSharedLife(t.Amount, t)
	for i, pl in ipairs(affectedPlayers) do
		mem.call(0x4A6FCE, 1, mem.call(0x42D747, 1, u4[0x75CE00]), const.Spells.SharedLife, getPartyIndex(pl)) -- show animation
	end
	d:push(0x42C200) -- return to "cast successful" code
	return true
end)
--asmpatch(0x42A176, "jmp absolute 0x42C200")

mem.nop(0x426CD3, 6)

--spirit lash M increased range
mem.asmhook(0x427899, [[
cmp edi, 3
jnz @f
mov eax, 0x180
@@:
]])


--removes fly when attacking, except in certain maps
flyAllowedMaps={"elema.odm","elemf.odm","elemw.odm","out12.odm","outa1.odm","outa2.odm","outa3.odm","outb2.odm","outb3.odm","out05.odm", "out07.odm"}

function events.LoadMap()
	if table.find(flyAllowedMaps,Map.Name) then 
		if Game.BolsterAmount>100 then
			Sleep(5)
			Game.ShowStatusText("Fly is allowed without restrictions here")
		end
	end
end

function events.GameInitialized2()
	Game.SpellsTxt[21].Description= "Grants the power of flight to your characters!  This spell is very expensive and only works outdoors, but it is very useful.  Fly will drain one spell point every five minutes it is in use (i.e. when you aren't touching the ground).\n\nAt higher difficulties, with the exception of few places, attacking monsters will cancel the effect"
end

--WHEN GM ELEMENTAL BUFFS WILL BE GRANTED PASSIVELY
schools={12,13,14,15,17,18}
buffsOrdered = {6, 0, 17, 4, 12, 1}
schoolToBuff={
	[12]=17,
	[13]=21,
	[14]=18,
	[15]=16,
	[16]=15,
	[17]=20,
	[18]=19,
}

function elementalBuffs()
	if vars.MAWSETTINGS.buffRework~="ON" then
		--buffs to apply
		for i=0, Party.High do
			local pl=Party[i]
			if not table.find(dkClass,pl.Class) then
				for v=1,6 do
					local s,m=SplitSkill(pl:GetSkill(schools[v]))
					if m>=4 then
						local power=s*3
						if Party.SpellBuffs[buffsOrdered[v]].Power<=s*3 then
							if Party.SpellBuffs[buffsOrdered[v]].Power<=power then
								Party.SpellBuffs[buffsOrdered[v]].ExpireTime=Game.Time+const.Hour
								Party.SpellBuffs[buffsOrdered[v]].Power=s*3
								Party.SpellBuffs[buffsOrdered[v]].Skill=4
							end
						end
					end
				end
				--stats bonus
				for key, value in pairs(schoolToBuff) do
					local s,m=SplitSkill(pl:GetSkill(key))
					if m>=4 then
						local power=s*3
						for k=0, Party.High do
							if Party[k].SpellBuffs[value].Power<=s*3 then
								Party[k].SpellBuffs[value].Power=s*3
								Party[k].SpellBuffs[value].ExpireTime=Game.Time+const.Hour
								Party[k].SpellBuffs[value].Skill=0
							end
						end
					end
				end
			end
			--vampire night preservation (inside the loop: it needs this pl)
			local race=Game.CharacterPortraits[pl.Face].Race
			if race==const.Race.Vampire then
				local hour=Game.Time%const.Day/const.Hour
				if (hour>21 or hour<5 or  Map.IndoorOrOutdoor==1) and Map.Name~="7d25.blv" then
					pl.SpellBuffs[const.PlayerBuff.Preservation].ExpireTime=math.max(Game.Time+const.Minute*5, pl.SpellBuffs[const.PlayerBuff.Preservation].ExpireTime)
				end
			end
		end
		if Party.High==0 then
			Party.SpellBuffs[19].ExpireTime=math.max(Game.Time+const.Hour, Party.SpellBuffs[19].ExpireTime)
			Party.SpellBuffs[19].Power=math.max(10,Party.SpellBuffs[19].Power)
			Party.SpellBuffs[19].Skill=math.max(2,Party.SpellBuffs[19].Skill)
			Party.SpellBuffs[16].ExpireTime=math.max(Game.Time+const.Hour, Party.SpellBuffs[16].ExpireTime)
			Party.SpellBuffs[16].Power=math.max(2,Party.SpellBuffs[16].Power)
			Party.SpellBuffs[16].Skill=math.max(1,Party.SpellBuffs[16].Skill)
		end
	end
end

--let town portal scroll to be reused if solo
function events.PlayerCastSpell(t)
	if Party.High==0 and t.IsSpellScroll then
		if t.SpellId==31 then
			evt.Add("Items",330)
		elseif t.SpellId==33 then
			evt.Add("Items",332)
		elseif t.SpellId==16 then
			evt.Add("Items",315)
		elseif t.SpellId==21 then
			evt.Add("Items",320)
			Party.SpellBuffs[7].Caster=50
			Party.SpellBuffs[7].Skill=4
			Party.SpellBuffs[7].Power=0
			Party.SpellBuffs[7].Bits=1
			Party.SpellBuffs[7].ExpireTime=Game.Time+const.Hour*7
			t.Handled=true
			t.Player:SetRecoveryDelay(120)
		elseif t.SpellId==27 then
			evt.Add("Items",326)
		end
	end
end


---------------------------
----end OF SPELL REWORK----
---------------------------
--[[allow for spells to be learned freely in horizontal moderately
function events.CanLearnSpell(t)
	if Game.freeProgression then
		if t.Player.Spells[t.Spell] then
			return
		end
		local school=math.floor(t.Spell/11)+12
		if t.Player.Skills[school]>0 then
			vars.horizontaSpells=vars.horizontaSpells or {}
			vars.horizontaSpells[t.PlayerIndex]=vars.horizontaSpells[t.PlayerIndex] or {}
			vars.horizontaSpells[t.PlayerIndex][t.Spell]=true
			t.Player.Spells[t.Spell]=true
			Mouse.Item.Number=0
		end
	end
end
]]


masteryName={"Normal", "Expert", "Master", "GM",[0]="Normal"}

function processHealLegendaries(pl, spellId, skillType, totHeal, overheal, tickDelay)
	if totHeal <= 0 or overheal <= 0 then return end
	local id = pl:GetIndex()
	if not (vars.legendaries and vars.legendaries[id]) then return end
	
	local hasL34 = table.find(vars.legendaries[id], 34)
	local hasL35 = table.find(vars.legendaries[id], 35)
	if not hasL34 and not hasL35 then return end
	
	local s, m = SplitSkill(pl:GetSkill(skillType))
	local cost = Game.Spells[spellId]["SpellPoints" .. masteryName[m]]
	local overhealPercent = overheal / totHeal
	
	-- [34] Overhealing refunds mana
	if hasL34 then
		local manaRefund = math.floor(cost * overhealPercent)
		pl.SP = pl.SP + manaRefund
	end
	
	-- [35] Overhealing reduces recovery time equal to half overhealing amount
	if hasL35 then
		local delay = getSpellDelay(pl, spellId)
		delay = math.floor(delay * (1 - (overhealPercent / 2)))
		if tickDelay then
			RunNextTick(function()
				pl.RecoveryDelay = delay
			end)
			return
		end
		pl:SetRecoveryDelay(delay)
	end
end

function processAutoTargetHeal(spellId, pl, skillType, soundId, removeConditionFunc)
	local sp=healingSpells[spellId]
	local s,m=SplitSkill(pl:GetSkill(skillType))
	local cost=Game.Spells[spellId]["SpellPoints" .. masteryName[m]]
	
	local baseHeal=sp.Base[m]+sp.Scaling[m]*s
	local mult, gotCrit=getHealSpellMultiPlier(pl)
	totHeal=baseHeal*mult
	
	-- Show status message
	if gotCrit then
		Game.ShowStatusText(string.format("You Heal for " .. round(totHeal) .. " Hit points(crit)"))
	else
		Game.ShowStatusText(string.format("You Heal for " .. round(totHeal) .. " Hit points"))
	end

	min_index = pickLowestPartyMember()
	
	-- Calculate overheal
	local hpBefore = Party[min_index].HP
	local maxHP = GetMaxHP(Party[min_index])
	local missingHP = maxHP - hpBefore
	local overheal = math.max(0, totHeal - missingHP)
	
	-- Deduct mana
	pl.SP=pl.SP-cost
	
	-- Apply heal
	mem.call(0x4A6FCE, 1, mem.call(0x42D747, 1, mem.u4[0x75CE00]), const.Spells.Heal, min_index)
	Party[min_index].HP=math.min(Party[min_index].HP+totHeal, maxHP)
	
	-- Bug fix
	if Party[min_index].HP>0 then
		MawReviveRecovery(Party[min_index], const.Condition.Unconscious)
		Party[min_index].Unconscious=0
	end
	
	-- Remove specific conditions (if provided)
	if removeConditionFunc then
		removeConditionFunc(min_index)
	end
	
	-- [34] Overhealing refunds mana
	local overhealPercent = 0
	local id = pl:GetIndex()
	if overheal > 0 and vars.legendaries and vars.legendaries[id] and table.find(vars.legendaries[id], 34) then
		overhealPercent = overheal / totHeal
		local manaRefund = math.floor(cost * overhealPercent)
		pl.SP = pl.SP + manaRefund
	end
	
	-- Calculate and apply recovery delay
	local delay=getSpellDelay(pl,spellId)
	-- [35] Overhealing reduces recovery time equal to half overhealing amount
	if overheal > 0 and vars.legendaries and vars.legendaries[id] and table.find(vars.legendaries[id], 35) then
		if overhealPercent == 0 then
			overhealPercent = overheal / totHeal
		end
		delay = math.floor(delay * (1 - (overhealPercent / 2)))
	end
	pl:SetRecoveryDelay(delay)
	
	-- Effects
	evt.PlaySound(soundId)
	pl.Expression=40
	Party.SpellBuffs[11].ExpireTime=0 --invisibility
end

local notEnoughManaShown = false

local function checkManaForSpell(pl, spellId, skillType)
	local s,m=SplitSkill(pl:GetSkill(skillType))
	local cost=Game.Spells[spellId]["SpellPoints" .. masteryName[m]]
	if pl.SP<cost then
		if not notEnoughManaShown then
			notEnoughManaShown = true
			DoGameAction(23,0,0)
		end
		return false
	end
	return true
end

function events.Action(t)
	if t.Action==25 and autoTargetHeals then
		notEnoughManaShown = false
		ascension()
		if Game.CurrentPlayer<0 or Game.CurrentPlayer>Party.High then return end
		local pl=Party[Game.CurrentPlayer]
		local spellCast=0
		if t.Param==0 then
			spellCast=pl.QuickSpell
		elseif t.Param==1 then
			spellCast=pl.AttackSpell
		end
		--spellCast=ExtraQuickSpells.SpellSlots[pl:GetIndex()][1] might turn useful later
		
		if table.find(dkClass, Party[Game.CurrentPlayer].Class) then return end
		
		local partyHP=0
		for i=0,Party.High do
			if Party[i].Dead==0 and Party[i].Eradicated==0 then
				partyHP=partyHP+Party[i].HP
			end
		end
		
		if spellCast==55 and pl.RecoveryDelay==0 then
			if not checkManaForSpell(pl, 74, const.Skills.Body) then return end
			t.Handled=true
			Party[idx].HP=math.max(Party[idx].HP,1)
			processAutoTargetHeal(74, pl, const.Skills.Body, 16070, function(idx)
				MawReviveRecovery(Party[idx], const.Condition.Eradicated)
				Party[idx].Dead=0
				Party[idx].Eradicated=0
			end)
		elseif spellCast==68 and pl.RecoveryDelay==0 then
			if not checkManaForSpell(pl, 68, const.Skills.Body) then return end
			t.Handled=true
			processAutoTargetHeal(68, pl, const.Skills.Body, 16010)
		elseif spellCast==74 and pl.RecoveryDelay==0 then
			if not checkManaForSpell(pl, 74, const.Skills.Body) then return end
			t.Handled=true
			processAutoTargetHeal(74, pl, const.Skills.Body, 16070, function(idx)
				Party[idx].Disease1=0
				Party[idx].Disease2=0
				Party[idx].Disease3=0
			end)
		elseif spellCast==49 and pl.RecoveryDelay==0 then
			if not checkManaForSpell(pl, 49, const.Skills.Spirit) then return end
			t.Handled=true
			processAutoTargetHeal(49, pl, const.Skills.Spirit, 16010, function(idx)
				Party[idx].Cursed=0
			end)
		end
		local partyHP2=0
		for i=0,Party.High do
			if Party[i].Dead==0 and Party[i].Eradicated==0 then
				partyHP2=partyHP2+Party[i].HP
			end
		end
		if partyHP2>partyHP and (Party.EnemyDetectorRed or Party.EnemyDetectorYellow) then	
			local healing=partyHP2-partyHP
			local id=pl:GetIndex()
			vars.healingDone=vars.healingDone or {}
			vars.healingDone[id]=vars.healingDone[id] or 0
			vars.healingDone[id]=vars.healingDone[id] + healing
			mapvars.healingDone=mapvars.healingDone or {}
			mapvars.healingDone[id]=mapvars.healingDone[id] or 0
			mapvars.healingDone[id]=mapvars.healingDone[id] + healing
		end
	end
end


----------------------------------------
--CC REWORK
----------------------------------------
CCMAP={
	[const.Spells.Stun]=	{["Duration"]=const.Minute*2,["ChanceMult"]=0.01, ["BaseCost"]=1, ["ScalingCost"]=10},
	[const.Spells.Slow]=	{["Duration"]=const.Minute*6, ["ChanceMult"]=0.03, ["BaseCost"]=1, ["ScalingCost"]=3, ["School"]=const.Skills.Earth, ["DamageKind"]=const.Damage.Earth,["Debuff"]=const.MonsterBuff.Slow},
	[60]=					{["Duration"]=const.Minute*10, ["ChanceMult"]=0.05, ["BaseCost"]=5, ["ScalingCost"]=4, ["School"]=const.Skills.Mind, ["DamageKind"]=const.Damage.Mind, ["Debuff"]=const.MonsterBuff.Charm},--Mind Charm, has no const value, due to dark elf one overwriting
	[const.Spells.Charm]=	{["Duration"]=const.Minute*10, ["ChanceMult"]=0.05, ["BaseCost"]=1, ["ScalingCost"]=4, ["School"]=const.Skills.DarkElfAbility, ["DamageKind"]=const.Damage.Mind, ["Debuff"]=const.MonsterBuff.Charm},--dark elf one
	[const.Spells.Berserk]=	{["Duration"]=const.Minute*4.5, ["ChanceMult"]=0.04, ["BaseCost"]=1, ["ScalingCost"]=1.5, ["School"]=const.Skills.Mind, ["DamageKind"]=const.Damage.Mind, ["Debuff"]=const.MonsterBuff.Berserk},
	[const.Spells.MassFear]={["Duration"]=const.Minute*3, ["ChanceMult"]=0.1, ["BaseCost"]=1, ["ScalingCost"]=0.5, ["School"]=const.Skills.Mind, ["DamageKind"]=const.Damage.Mind, ["Debuff"]=const.MonsterBuff.Fear},
	[const.Spells.Fear]=	{["Duration"]=const.Minute*4, ["ChanceMult"]=0.005, ["BaseCost"]=1, ["ScalingCost"]=2, ["School"]=const.Skills.DragonAbility, ["DamageKind"]=const.Damage.Mind, ["Debuff"]=const.MonsterBuff.Fear},
	[const.Spells.Enslave]=	{["Duration"]=const.Minute*5, ["ChanceMult"]=0.07, ["BaseCost"]=1, ["ScalingCost"]=1, ["School"]=const.Skills.Mind, ["DamageKind"]=const.Damage.Mind, ["Debuff"]=const.MonsterBuff.Enslave},
	[const.Spells.Paralyze]={["Duration"]=const.Minute*3, ["ChanceMult"]=0.04, ["BaseCost"]=1, ["ScalingCost"]=3, ["School"]=const.Skills.Light, ["DamageKind"]=const.Damage.Light,["Debuff"]=const.MonsterBuff.Paralyze},	
	[const.Spells.ShrinkingRay]={["Duration"]=const.Minute*4, ["ChanceMult"]=0.01, ["BaseCost"]=1, ["ScalingCost"]=2, ["School"]=const.Skills.Dark, ["DamageKind"]=const.Damage.Dark,["Debuff"]=const.MonsterBuff.ShrinkingRay},
	[const.Spells.DarkGrasp]=	{["Duration"]=const.Minute*6, ["ChanceMult"]=0.07, ["BaseCost"]=1, ["ScalingCost"]=3, ["School"]=const.Skills.Dark, ["DamageKind"]=const.Damage.Dark, ["Debuff"]={const.MonsterBuff.ArmorHalved, const.MonsterBuff.Slow, const.MonsterBuff.DamageHalved, const.MonsterBuff.MeleeOnly}},																									
	[const.Spells.TurnUndead]={["Duration"]=const.Minute*5, ["ChanceMult"]=0.005, ["BaseCost"]=1, ["ScalingCost"]=0.5, ["School"]=const.Skills.Spirit, ["DamageKind"]=const.Damage.Spirit, ["Debuff"]=const.MonsterBuff.Fear},	
	[const.Spells.ControlUndead]={["Duration"]=const.Minute*10, ["ChanceMult"]=0.07, ["BaseCost"]=1, ["ScalingCost"]=1.5, ["School"]=const.Skills.Dark, ["DamageKind"]=const.Damage.Dark, ["Debuff"]=const.MonsterBuff.Enslave},
}
function getCCDiffMult(bolster)
	local diffMult=math.max(((bolster-100)/200)+1,1)
	if bolster==600 then 
		diffMult=3
	end
	if vars.insanityMode then
		diffMult=5
	end
	if vars.AusterityMode then
	diffMult=diffMult*2.5
	end
	return diffMult
end

--Austerity: the chance-based CC from before the February 2026 rework, as it stood
--from 15 Nov 2025. A cast lands with base chance x (1 + school skill x ChanceMult),
--at least 15% (Stun: no floor) and at most 100%, where base chance = 30/(30 +
--level/4 + resistance) and resistance is counted the old way (the monster's own
--plus half a point per level above its base level); bosses count the excess
--double. A landed CC lasts a flat time (OLD_CC_MINUTES: no mastery, Ascension,
--resistance or diminishing returns; x3 for a solo character), mana comes from the caster's
--level instead of Ascension, and recovery is that of any other spell.
OLD_CC_MINUTES={
	[const.Spells.Stun]=2, [const.Spells.Slow]=6, [60]=7, [const.Spells.Charm]=12,
	[const.Spells.Berserk]=3, [const.Spells.MassFear]=5, [const.Spells.Fear]=3,
	[const.Spells.Enslave]=4, [const.Spells.Paralyze]=4, [const.Spells.ShrinkingRay]=4,
	[const.Spells.DarkGrasp]=6, [const.Spells.TurnUndead]=5, [const.Spells.ControlUndead]=4,
}

function oldCCActive()
	return vars~=nil and vars.AusterityMode==true
end

function oldCCDuration(spellId)
	local minutes=OLD_CC_MINUTES[spellId] or 0
	if Party.High==0 then	--solo: no one else to hold the line
		minutes=minutes*3
	end
	return minutes*const.Minute
end

--the resistance a monster carried under the old bolster
function oldCCResistance(mon, damageKind)
	local lvl=math.min(getMonsterLevel(mon), 255)
	local bolster=math.max(round((lvl-Game.MonstersTxt[mon.Id].Level)/2), 0)
	return math.min(mon.Resistances[damageKind]+bolster, bolster+200)
end

function oldCCChance(mon, cc, pl, spellId)
	local s=SplitSkill(pl:GetSkill(cc.School or const.Skills.Earth))
	local lvl=math.min(getMonsterLevel(mon), 255)
	local newLevel=calcEffectChance(lvl, oldCCResistance(mon, cc.DamageKind or const.Damage.Earth), s, cc.ChanceMult, mon)
	local hit=30/(30+newLevel/4)
	if spellId~=const.Spells.Stun then
		hit=math.max(0.15, hit)
	end
	return hit
end

function events.Action(t)
	--[[
	local id=Game.CurrentPlayer
	if id<0 or id>Party.High then return end
	local mult=getCCDiffMult(Game.BolsterAmount)
	-- Apply personality mana cost reduction
	local personalityReduction = getPersonalityManaCostReduction(Party[id])
	for key, value in pairs(CCMAP) do
		local lvl=Party[id].LevelBase
		local baseCost=value.BaseCost
		local scalingCost=value.ScalingCost
		local cost=round((baseCost+(lvl/scalingCost/3))*(1+mult*2)) --edit here to change mana cost
		local finalCost = math.ceil(cost * personalityReduction)
		Game.Spells[key]["SpellPointsNormal"]=finalCost
		Game.Spells[key]["SpellPointsExpert"]=finalCost
		Game.Spells[key]["SpellPointsMaster"]=finalCost
		Game.Spells[key]["SpellPointsGM"]=finalCost
	end
]]
	--dragon fix
	Game.Spells[122]["SpellPointsNormal"]=15
	Game.Spells[122]["SpellPointsExpert"]=15
	Game.Spells[122]["SpellPointsMaster"]=25
	Game.Spells[122]["SpellPointsGM"]=30
end

--What mastery is worth on a CC duration. FlatDuration opts a spell out: it
--buys its mastery scaling somewhere else (Shrinking Ray buys targets).
--applyCCDebuff and ascendCCTooltips both go through here.
local CC_MASTERY_STEP = {0.5, 0.65, 0.8, 1}

function GetCCMasteryMult(cc, m)
	if cc.FlatDuration then
		return 1
	end
	return CC_MASTERY_STEP[math.min(math.max(m, 1), 4)]
end

--One source for CC application (MawCore/NOTES.md): engineApplied caps the
--engine's roll (min: 0 duration = resist), the impact path extends (max).
function applyCCDebuff(mon, cc, pl, spellId, resistance, engineApplied)
	if oldCCActive() then
		--engineApplied: the cast's own roll already landed it; otherwise roll here
		if getBossSkill(mon)=="Unstoppable" then
			return false
		end
		if not engineApplied and math.random()>=oldCCChance(mon, cc, pl, spellId) then
			return false
		end
		local expire=Game.Time+oldCCDuration(spellId)
		local debuffs=type(cc.Debuff)=="table" and cc.Debuff or {cc.Debuff}
		for v=1,#debuffs do
			local buff=mon.SpellBuffs[debuffs[v]]
			if engineApplied then
				buff.ExpireTime=math.min(buff.ExpireTime, expire)
			else
				buff.ExpireTime=math.max(buff.ExpireTime, expire)
			end
		end
		return true
	end
	local s, m = SplitSkill(pl:GetSkill(cc.School))
	local duration = cc.Duration * GetCCMasteryMult(cc, m)
	if spellId ~= 122 then
		local ascension = SplitSkill(pl:GetSkill(const.Skills.Learning))
		duration = duration * 1.015^ascension / (1 + resistance/100)
	end
	if Party.High == 0 then
		duration = duration * 2
	end
	local finalDuration = calcDebuffDuration(mon, cc, duration)
	local debuffs = type(cc.Debuff)=="table" and cc.Debuff or {cc.Debuff}
	for v = 1, #debuffs do
		local buff = mon.SpellBuffs[debuffs[v]]
		if engineApplied then
			buff.ExpireTime = math.min(buff.ExpireTime, Game.Time + finalDuration)
		else
			buff.ExpireTime = math.max(buff.ExpireTime, Game.Time + finalDuration)
		end
	end
	return finalDuration > 0
end

--Scripted CC casts: the engine has no effect for these ids, so the cast is
--fully ours. Rules and findings: MawCore/NOTES.md "Projectile impacts".
local scriptedCC={
	[const.Spells.Slow]=true,
	[60]=true, --mind Charm (no const: the dark elf one overwrote it)
	[const.Spells.Charm]=true, --dark elf
	[const.Spells.Berserk]=true,
	[const.Spells.Paralyze]=true,
	[const.Spells.Enslave]=true,
	[const.Spells.DarkGrasp]=true,
	[const.Spells.ControlUndead]=true,
}
CCMAP[const.Spells.ControlUndead].UndeadOnly=true
CCMAP[const.Spells.Berserk].EffectObj=6060      --"Berzerk" spell62
CCMAP[const.Spells.Enslave].EffectObj=6100      --"Enslave" spell66
CCMAP[const.Spells.ControlUndead].EffectObj=9050 --"Control Undead" spell94
CCMAP[const.Spells.Slow].EffectColor=0xC08020
CCMAP[60].EffectColor=0xFF60C0
CCMAP[const.Spells.Charm].EffectColor=0xFF60C0
CCMAP[const.Spells.Paralyze].EffectColor=0xFFFF80
CCMAP[const.Spells.DarkGrasp].EffectColor=0xA020F0

--vanilla text claims a mastery-scaled 1/2..1/4 damage cut and a Dark-skill
--duration; both are false now, so it is rebuilt from the values that apply it
function events.GameInitialized2()
	local function damageCut(buff)
		return round((1 - MawCore.Damage.monsterDamageDebuff[buff])*100)
	end
	local function baseSeconds(spellId)
		return CCMAP[spellId].Duration/const.Minute*MawCore.Formulas.gameMinuteSeconds
	end
	Game.SpellsTxt[const.Spells.ShrinkingRay].Description=string.format(
		"Shrinks even the grandest of monsters down to more manageable sizes. A shrunken monster deals %d%% less damage. Each impact covers one monster per mastery nearby, preferring those not already shrunk. Base duration %gs at every mastery, extended by Ascension. Does not stack with Dark Grasp.",
		damageCut(const.MonsterBuff.ShrinkingRay), baseSeconds(const.Spells.ShrinkingRay))
	local graspText=string.format(
		"This spell surrounds its target with the power of raw darkness, rendering it unable to fire missile attacks or cast spells. Further the target's movement is slowed, its armor class is halved and it deals %d%% less damage. Base duration %gs at Grandmaster, less below, extended by Ascension. Does not stack with Shrinking Ray.",
		damageCut(const.MonsterBuff.DamageHalved), baseSeconds(const.Spells.DarkGrasp))
	Game.SpellsTxt[const.Spells.DarkGrasp].Description=graspText
	--spell 96 is a DK spell: restoreClassText() restores non-DK characters from the
	--snapshot zzClasses takes earlier in GameInitialized2, so it needs the new
	--text too or a non-DK's tooltip shows the vanilla one
	if spellDesc and spellDesc[const.Spells.DarkGrasp] then
		spellDesc[const.Spells.DarkGrasp].Description=graspText
	end
end

local function nextReadyPartyMember()
	local cur=Game.CurrentPlayer
	for i=1,Party.High+1 do
		local slot=(cur+i)%(Party.High+1)
		if Party[slot].RecoveryDelay==0 and Party[slot]:IsConscious() then
			Game.CurrentPlayer=slot
			return
		end
	end
end

function castCCSpell(t)
	t.Handled=true
	local pl=t.Player
	local cc=CCMAP[t.SpellId]
	if not checkManaForSpell(pl, t.SpellId, cc.School) then return end
	local d1=type(cc.Debuff)=="table" and cc.Debuff[1] or cc.Debuff
	local ai=const.AIState
	local function validTarget(mon)
		return mon.AIState~=ai.Dead and mon.AIState~=ai.Invisible and mon.AIState~=ai.Removed and mon.ShowAsHostile and mon.Hostile
			and (not cc.UndeadOnly or Game.IsMonsterOfKind(mon.Id, const.MonsterKind.Undead)==1)
			and getDistanceToMonster(mon)<=4800
	end
	local lim=Map.Monsters.High
	local target, lowest=nil, math.huge
	--a valid monster under the mouse wins (spellbook crosshair resolves here)
	local mt=Mouse:GetTarget()
	if mt.Kind==3 and mt.Index<=lim and validTarget(Map.Monsters[mt.Index]) then
		target=mt.Index
	end
	if not target then
		local list=Game.GetMonstersInSight() or {}
		for i=1,#list do
			local idx=list[i]
			if idx<=lim then
				local mon=Map.Monsters[idx]
				if validTarget(mon) and getBossSkill(mon)~="Unstoppable" then
					local e=mon.SpellBuffs[d1].ExpireTime
					if e<lowest then
						lowest=e
						target=idx
					end
				end
			end
		end
	end
	if not target then
		Game.ShowStatusText("Spell Failed")
		pl:SetRecoveryDelay(30)
		nextReadyPartyMember()
		return
	end
	local s,m=SplitSkill(pl:GetSkill(cc.School))
	pl.SP=pl.SP-Game.Spells[t.SpellId]["SpellPoints"..masteryName[math.min(m,4)]]
	local snd=Game.SpellSounds[t.SpellId]
	if snd and snd>0 then
		evt.PlaySound(snd)
	end
	local mon=Map.Monsters[target]
	if applyCCDebuff(mon, cc, pl, t.SpellId, mon.Resistances[cc.DamageKind], false) then
		--DR-resisted casts show nothing: the visual doubles as hit feedback
		if cc.EffectObj then
			Game.SummonObjects(cc.EffectObj, mon.X, mon.Y, mon.Z, 0, 1)
		else
			mon:ShowSpellEffect(cc.EffectColor or 0xA020F0)
		end
	end
	pl:SetRecoveryDelay(getSpellDelay(pl, t.SpellId))
	nextReadyPartyMember()
end

--Berserk/Enslave enter engine aim mode BEFORE PlayerCastSpell can fire, so
--both quick-cast entries bypass the engine entirely (NOTES.md).
local aimlessQuickCC={[const.Spells.Berserk]=true,[const.Spells.Enslave]=true,[const.Spells.Paralyze]=true}

--entry 1: the Merge's extra quick-spell slots (Lua hotkeys -> CastQuickSpell)
function events.GameInitialized2()
	local orig=CastQuickSpell
	function CastQuickSpell(playerId, spellId)
		if aimlessQuickCC[spellId] and Party[playerId] then
			castCCSpell{Player=Party[playerId], SpellId=spellId}
			return
		end
		orig(playerId, spellId)
	end
end

--entry 2: the vanilla quick-cast keys -- Action 25, Param 0 = QuickSpell,
--Param 1 = AttackSpell (same decode as the auto-target-heal handler)
function events.Action(t)
	if t.Action==25 and not t.Handled then
		if Game.CurrentPlayer<0 or Game.CurrentPlayer>Party.High then return end
		local pl=Party[Game.CurrentPlayer]
		local spellCast=0
		if t.Param==0 then
			spellCast=pl.QuickSpell
		elseif t.Param==1 then
			spellCast=pl.AttackSpell
		end
		if aimlessQuickCC[spellCast] and pl.RecoveryDelay==0 then
			t.Handled=true
			castCCSpell{Player=pl, SpellId=spellCast}
		end
	end
end

function events.PlayerCastSpell(t)
	if CCMAP[t.SpellId] then
		if t.SpellId==const.Spells.Stun then return end --stun is handled differently
		if t.SpellId==const.Spells.ShrinkingRay then return end --impact-applied via AutoCollision below
		if scriptedCC[t.SpellId] then
			castCCSpell(t)
			return
		end
		local resistance={}
		local level={}
		local prevExpireTime={} -- Record current debuff ExpireTime before cast
		local cc=CCMAP[t.SpellId]
		for i=0,Map.Monsters.High do
			local mon=Map.Monsters[i]
			local res=mon.Resistances[cc.DamageKind]
			local lvl=mon.Level
				resistance[i]=res
				level[i]=lvl
			-- Record current ExpireTime
			if type(cc.Debuff)=="table" then
				prevExpireTime[i]=mon.SpellBuffs[cc.Debuff[1]].ExpireTime
			else
				prevExpireTime[i]=mon.SpellBuffs[cc.Debuff].ExpireTime
			end
			local s,m=SplitSkill(t.Player:GetSkill(cc.School))
			local newLevel=calcEffectChance(lvl, res, s, cc.ChanceMult, mon)
			local hit=math.max(0.15,(30/(30+newLevel/4)))
			-- Pre-check if debuff duration would be > 0 (without recording history)
			local preDuration = cc.Duration
			if Party.High==0 then preDuration = preDuration*3 end
			local wouldApply
			if oldCCActive() then
				wouldApply = getBossSkill(mon)~="Unstoppable" and oldCCChance(mon, cc, t.Player, t.SpellId)>math.random()
			else
				wouldApply = checkDebuffDuration(mon, cc, preDuration) > 0
			end
			--if hit>math.random() then
			if wouldApply then
				mon.Resistances[cc.DamageKind]=0
				mon.Level=0
				--Game.ShowStatusText("Hit" .. "  " .. hit)
			else
				mon.Resistances[cc.DamageKind]=65000
				--Game.ShowStatusText("Miss" .. "  " .. hit)
			end
			if (t.SpellId==const.Spells.TurnUndead or t.SpellId==const.Spells.ControlUndead)and Game.IsMonsterOfKind(mon.Id, const.MonsterKind.Undead)~=1 then
				mon.Resistances[cc.DamageKind]=65000
			end
		end
				
		local reset=1
		if cc.DamageKind==const.Damage.Dark then
			reset=100
		end
		function events.Tick() 
			reset=reset-1
			if reset==0 then
				events.Remove("Tick", 1)
			end
			local mult=getCCDiffMult(Game.BolsterAmount) 
				if vars.AusterityMode then
				mult=mult*2.5
				end
			for i=0,Map.Monsters.High do
				local mon=Map.Monsters[i]
				mon.Level=level[i]
				mon.Resistances[cc.DamageKind]=resistance[i]
				-- Check if ExpireTime changed (monster was affected by this spell)
				local currentExpireTime
				if type(cc.Debuff)=="table" then
					currentExpireTime=mon.SpellBuffs[cc.Debuff[1]].ExpireTime
				else
					currentExpireTime=mon.SpellBuffs[cc.Debuff].ExpireTime
				end
				if currentExpireTime > prevExpireTime[i] then
					applyCCDebuff(mon, cc, t.Player, t.SpellId, resistance[i], true)
				end
			end
		end
	end
end

--Impact-applied CC: AutoCollision fires MonsterAttacked for these object
--types; the CC and BuffPower are applied there (NOTES.md).
local ccByObjType = {
	[9030] = const.Spells.ShrinkingRay,
}
CCMAP[const.Spells.ShrinkingRay].BuffPower = 2
CCMAP[const.Spells.ShrinkingRay].SplashRadius = 512
--mastery buys targets, so it must not also buy duration
CCMAP[const.Spells.ShrinkingRay].FlatDuration = true

function events.GameInitialized2()
	for objType in pairs(ccByObjType) do
		MawEnableProjectileImpact(objType) --helper in zzMaw-Monsters (MM6 projectiles)
	end
end

local function splashTargets(cc, x, y, z, count, skipIndex)
	local debuff = type(cc.Debuff)=="table" and cc.Debuff[1] or cc.Debuff
	local ai = const.AIState
	local taken, out = {[skipIndex] = true}, {}
	for _ = 1, count do
		local fresh, freshDist, stale, staleExpire
		for i = 0, Map.Monsters.High do
			local mon = Map.Monsters[i]
			if not taken[i] and mon.Hostile and mon.AIState~=ai.Dead
					and mon.AIState~=ai.Removed and mon.AIState~=ai.Invisible
					and getBossSkill(mon)~="Unstoppable" then
				local dist = math.sqrt((mon.X-x)^2 + (mon.Y-y)^2 + (mon.Z-z)^2)
				if dist <= cc.SplashRadius then
					local expire = mon.SpellBuffs[debuff].ExpireTime
					if expire <= Game.Time then
						if not freshDist or dist < freshDist then
							fresh, freshDist = i, dist
						end
					elseif not staleExpire or expire < staleExpire then
						stale, staleExpire = i, expire
					end
				end
			end
		end
		local pick = fresh or stale
		if not pick then break end
		taken[pick] = true
		out[#out+1] = Map.Monsters[pick]
	end
	return out
end

function events.MonsterAttacked(t)
	local o = t.Attacker and t.Attacker.Object
	local spellId = o and ccByObjType[o.Type]
	if spellId and not t.Handled then
		t.Handled = true --no damage component: skip engine attack processing
		local pl = t.Attacker.Player
		local cc = CCMAP[spellId]
		if pl and cc then
			local targets = {t.Monster}
			if cc.SplashRadius then
				--the monster hit is target 1, mastery buys the rest
				local _, m = SplitSkill(pl:GetSkill(cc.School))
				for _, extra in ipairs(splashTargets(cc, o.X, o.Y, o.Z,
						math.max(m, 1) - 1, t.MonsterIndex)) do
					targets[#targets+1] = extra
				end
			end
			for _, mon in ipairs(targets) do
				if applyCCDebuff(mon, cc, pl, spellId, mon.Resistances[cc.DamageKind], false) and cc.BuffPower then
					local debuffs = type(cc.Debuff)=="table" and cc.Debuff or {cc.Debuff}
					for v=1,#debuffs do
						mon.SpellBuffs[debuffs[v]].Power=cc.BuffPower
					end
				end
			end
		end
	end
end

function events.MonsterAttacked(t)
	local o = t.Attacker and t.Attacker.Object
	local pl = t.Attacker and t.Attacker.Player
	if not (o and pl and o.Spell == const.Spells.Fear) or t.Handled then
		return
	end
	local mon = t.Monster
	local cc = CCMAP[const.Spells.Fear]
	local before = mon.SpellBuffs[cc.Debuff].ExpireTime
	local res = mon.Resistances[cc.DamageKind]
	if oldCCActive() then
		--the old roll decides the engine's own: primed here, before it resolves the hit
		local lvl = mon.Level
		if getBossSkill(mon)~="Unstoppable" and oldCCChance(mon, cc, pl, const.Spells.Fear)>math.random() then
			mon.Resistances[cc.DamageKind] = 0
			mon.Level = 0
		else
			mon.Resistances[cc.DamageKind] = 65000
		end
		RunNextTick(function()
			mon.Resistances[cc.DamageKind] = res
			mon.Level = lvl
			if mon.SpellBuffs[cc.Debuff].ExpireTime > before then
				applyCCDebuff(mon, cc, pl, const.Spells.Fear, res, true)
			end
		end)
		return
	end
	RunNextTick(function()
		if mon.SpellBuffs[cc.Debuff].ExpireTime > before then
			applyCCDebuff(mon, cc, pl, const.Spells.Fear, res, true)
		end
	end)
end

-- Debuff Groups for diminishing returns
-- Group 1: Slow/Damage reduction
-- Group 2: Fear/Charm/Control
-- Group 3: Stuns
function events.GameInitialized2()
	debuffGroups = {
	[const.MonsterBuff.Slow] = 1,
	[const.MonsterBuff.ArmorHalved] = 1,
	[const.MonsterBuff.DamageHalved] = 1,
	[const.MonsterBuff.MeleeOnly] = 1,
	[const.MonsterBuff.ShrinkingRay] = 1,
	[const.MonsterBuff.Fear] = 2,
	[const.MonsterBuff.Charm] = 2,
	[const.MonsterBuff.Berserk] = 2,
	[const.MonsterBuff.Enslave] = 2,
	[const.MonsterBuff.Paralyze] = 3,
}
end

-- Tracks CC history per monster: ccHistory[monsterIndex][group] = {{startTime, endTime}, ...} 
local CC_WINDOW = 10 * const.Minute -- 30 seconds in game time
function events.LoadMap()
	mapvars.ccHistory = mapvars.ccHistory or {}
end
function events.LeaveMap()
	mapvars.ccHistory=nil
end
function getMonsterCCRatio(monsterIndex, group)
	if not mapvars.ccHistory[monsterIndex] or not mapvars.ccHistory[monsterIndex][group] then
		return 0
	end
	local now = Game.Time
	local windowStart = now - CC_WINDOW
	local totalCCTime = 0
	local history = mapvars.ccHistory[monsterIndex][group]
	-- Clean old entries and calculate CC time in window
	local newHistory = {}
	for i, entry in ipairs(history) do
		local startTime = math.max(entry.startTime, windowStart)
		local endTime = math.min(entry.endTime, now)
		if endTime > windowStart then
			totalCCTime = totalCCTime + math.max(0, endTime - startTime)
			if entry.endTime > windowStart then
				table.insert(newHistory, entry)
			end
		end
	end
	mapvars.ccHistory[monsterIndex][group] = newHistory
	return totalCCTime / CC_WINDOW
end

-- Get duration multiplier based on CC ratio thresholds
local function getCCDurationMult(ccRatio)
	if ccRatio >= 0.6 then
		return 0
	elseif ccRatio >= 0.45 then
		return 0.25   
	elseif ccRatio >= 0.3 then
		return 0.5 
	elseif ccRatio >= 0.15 then
		return 0.75  
	else
		return 1 
	end
end

-- Check-only version: calculates duration WITHOUT recording history
function checkDebuffDuration(monster, cc, duration)
	if getBossSkill(monster)=="Unstoppable" then
		return 0
	end
	local monsterIndex = monster:GetIndex()
	local debuffList = cc.Debuff
	if type(debuffList) ~= "table" then
		debuffList = {debuffList}
	end
	
	local group = debuffGroups[debuffList[1]] or 1
	if group==1 then
		return duration
	end
	local ccRatio = getMonsterCCRatio(monsterIndex, group)
	return duration * getCCDurationMult(ccRatio)
end

-- Full version: calculates duration AND records history
function calcDebuffDuration(monster, cc, duration)
	if getBossSkill(monster)=="Unstoppable" then
		return 0
	end
	local monsterIndex = monster:GetIndex()
	local debuffList = cc.Debuff
	if type(debuffList) ~= "table" then
		debuffList = {debuffList}
	end
	
	-- Find which group this CC belongs to
	local group = debuffGroups[debuffList[1]] or 1
	if group==1 then
		return duration
	end
	-- Calculate diminishing returns based on CC ratio
	local ccRatio = getMonsterCCRatio(monsterIndex, group)
	local durationMult = getCCDurationMult(ccRatio)
	
	-- If immune, return 0 without recording
	if durationMult == 0 then
		return 0
	end
	
	local finalDuration = duration * durationMult
	if monster.NameId>=220 and monster.NameId<300 then
		finalDuration = finalDuration/2
	end

	-- Record this CC application
	mapvars.ccHistory[monsterIndex] = mapvars.ccHistory[monsterIndex] or {}
	mapvars.ccHistory[monsterIndex][group] = mapvars.ccHistory[monsterIndex][group] or {}
	table.insert(mapvars.ccHistory[monsterIndex][group], {
		startTime = Game.Time,
		endTime = Game.Time + finalDuration
	})

	return finalDuration
end


function calcEffectChance(lvl, res, skill, chance, mon)
	totRes=lvl/4+res
	mult=(1+skill*chance)
	newRes=(totRes+30)/mult-30
	newLevel=math.max(round(newRes*4),0)
	--nerfed cc effects on bosses
	if mon.NameId>=220 and mon.NameId<300 then
		newLevel=newLevel*2
	end
	return newLevel
end
------------------------------
------MANA COST CHANGE--------
------------------------------

local function byMastery(value, mastery)
	if type(value)=="table" then
		return value[mastery]
	end
	return value
end

--spell cost increase dictionary
function events.GameInitialized2()
	spellCost={}
	for i=1,132 do
		spellCost[i]={}
		for v=1,4 do
			spellCost[i][masteryName[v]] = Game.Spells[i]["SpellPoints" .. masteryName[v]]
		end
	end
	
	spells={2,6,7,8,9,10,11,15,18,20,22,24,26,29,32,37,39,41,43,44,52,59,65,70,76,78,79,84,87,90,93,97,98,99,103,111,123}
	lastIndex=-1 --used later
	--goal: tot 2 for single, 5 for shotgun, 0.8 for aoe
	--if you change values that are 0 remember to update the tooltip manually 
	spellPowers =
		{
			[2] = {coefBase = 1.5, coefScaling = 0.5, cost = {2, 2, 2, 2}, delay = {100, 95, 90, 85}, },--fire bolt
			[6] = {coefBase = 0, coefScaling = 0.8, cost = {8, 8, 8, 8}, delay = {120, 110, 100, 90}, },--fireball
			[7] = {coefBase = 1, coefScaling = 1, cost = {10, 10, 10, 10}, delay = {100, 100, 100, 100}, },--fire spike
			[8] = {coefBase = 0, coefScaling = 2, cost = {15, 15, 15, 15}, delay = {120, 120, 120, 120}, },--immolation
			[9] = {coefBase = 0.1, coefScaling = 0.05, cost = {40, 40, 40, 40}, delay = {200, 200, 200, 180}, },--meteor shower
			[10] = {coefBase = 0.4, coefScaling = 0.2, cost = {50, 50, 50, 50}, delay = {150, 150, 150, 135}, },--inferno
			[11] = {coefBase = 1, coefScaling = 1, cost = {30, 30, 30, 30}, delay = {100, 100, 100, 100}, },--incinerate
			[15] = {coefBase = 0, coefScaling = {1, 0.8, 0.7, 0.6}, cost = {4, 4, 4, 4}, delay = {100, 100, 100, 100}, },--sparks
			[18] = {coefBase = {0.8, 0.8, 0.7, 0.65}, coefScaling = {0.8, 0.8, 0.7, 0.65}, cost = {10, 10, 15, 20}, delay = {100, 100, 100, 100}, },--lightning bolt
			[20] = {coefBase = 1.25, coefScaling = 0.75, cost = {20, 20, 20, 20}, delay = {100, 100, 100, 90}, },--implosion
			[22] = {coefBase = 0.20, coefScaling = 0.1, cost = {60, 60, 60, 60}, delay = {140, 140, 140, 140}, },--starburst
			[24] = {coefBase = {1, 0.5, 0.4, 0.35}, coefScaling = {1, 0.5, 0.4, 0.35}, cost = {2, 2, 2, 2}, delay = {80, 80, 80, 80}, },--poison spray
			[26] = {coefBase = 1, coefScaling = 1, cost = {4, 4, 4, 4}, delay = {110, 100, 90, 80}, },--ice bolt
			[29] = {coefBase = 0.5, coefScaling = 1.5, cost = {10, 10, 10, 10}, delay = {100, 100, 90, 80}, },--acid burst
			[32] = {coefBase = 0.5, coefScaling = 0.5, cost = {25, 25, 25, 25}, delay = {80, 80, 80, 80}, },--ice blast
			[37] = {coefBase = 1.3, coefScaling = 0.7, cost = {4, 4, 4, 4}, delay = {110, 100, 90, 80}, },--deadly swarm
			[39] = {coefBase = 0, coefScaling = 2, cost = {8, 8, 8, 8}, delay = {100, 100, 90, 80}, },--blades
			[41] = {coefBase = 0.4, coefScaling = 0.4, cost = {15, 15, 15, 15}, delay = {110, 100, 90, 80}, },--rock blast
			[43] = {coefBase = 0.15, coefScaling = 0.10, cost = {50, 50, 50, 50}, delay = {180, 180, 180, 160}, },--death blossom
			[44] = {coefBase = 1, coefScaling = 1, cost = {30, 30, 30, 30}, delay = {90, 90, 90, 90}, },--mass distorsion
			[52] = {coefBase = 0.6, coefScaling = 0.2, cost = {15, 15, 15, 15}, delay = {100, 100, 100, 100}, },--spirit lash
			[59] = {coefBase = 1, coefScaling = 1, cost = {4, 4, 4, 4}, delay = {120, 110, 100, 90}, },--mind blast
			[65] = {coefBase = 0.5, coefScaling = 1.5, cost = {25, 25, 25, 25}, delay = {110, 110, 110, 100}, },--psychic shock
			[70] = {coefBase = 1.75, coefScaling = 0.25, cost = {4, 4, 4, 4}, delay = {110, 100, 90, 80}, },--harm
			[76] = {coefBase = 1.5, coefScaling = 0.5, cost = {25, 25, 25, 25}, delay = {110, 110, 110, 100}, },--flying fist
			[78] = {coefBase = 1.4, coefScaling = 0.6, cost = {5, 5, 5, 5}, delay = {110, 100, 90, 80}, },--light bolt
			[79] = {coefBase = 2.5, coefScaling = 2.5, cost = {10, 10, 10, 10}, delay = {120, 110, 100, 90}, },--destroy undead
			[84] = {coefBase = 0.35, coefScaling = 0.25, cost = {70, 70, 70, 70}, delay = {135, 135, 125, 110}, },--prismatic light
			[87] = {coefBase = 1, coefScaling = 1, cost = {50, 50, 50, 50}, delay = {150, 150, 150, 135}, },--sunray
			[90] = {coefBase = 1.25, coefScaling = 0.75, cost = {15, 15, 15, 15}, delay = {120, 110, 100, 90}, },--toxic cloud
			[93] = {coefBase = 0, coefScaling = {1, 0.7, 0.6, 0.55}, cost = {30, 30, 30, 30}, delay = {90, 90, 90, 90}, },--shrapmetal
			[97] = {coefBase = 0, coefScaling = 0.8, cost = {50, 50, 50, 50}, delay = {120, 120, 120, 120}, },--dragon breath
			[98] = {coefBase = 0.5, coefScaling = 0.01, cost = {55, 55, 55, 55}, delay = {250, 250, 250, 250}, },--armageddon
			[99] = {coefBase = 0.4, coefScaling = 0.2, cost = {60, 60, 60, 60}, delay = {300, 300, 300, 300}, },--souldrinker
			[201] = {},--souldrinker, needed for LEECH FIX
			[103] = {coefBase = 3, coefScaling = 1, cost = {20, 20, 20, 20}, delay = {120, 120, 120, 120}, },--darkfire bolt
			[111] = {coefBase = 0, coefScaling = 4, cost = {5, 5, 5, 5}, delay = {110, 100, 90, 80}, },--lifedrain
			[200] = {},--lifedrain, needed for LEECH FIX
			[123] = {coefBase = 0.8, coefScaling = 0.8, cost = {25, 40, 50, 60}, delay = {100, 100, 90, 90}, },--special scaling, calculate in zzClasses
		}
	local F=MawCore.Formulas
	for id, power in pairs(spellPowers) do
		if power.cost then
			for v=1,4 do
				spellCost[id][masteryName[v]]=power.cost[v]
				Game.Spells[id]["SpellPoints" .. masteryName[v]]=power.cost[v]
			end
			power.diceMin=1
			local avgDie
			power.dmgAdd, avgDie=F.spellTableDamage(power.cost[4], byMastery(power.coefBase, 4), byMastery(power.coefScaling, 4))
			power.diceMax=2*avgDie-power.diceMin
		end
		if power.delay then
			oldTable[id]=oldTable[id] or {}
			for v=1,4 do
				Game.Spells[id]["Delay" .. masteryName[v]]=power.delay[v]
				oldTable[id][v]=power.delay[v]
			end
		end
	end
end

--calculate spell Damage
function events.CalcSpellDamage(t)
	MawSpellDamage(t, WhoHitMonster())
end

--MAW's spell damage for t (t.Spell, t.Skill, t.Mastery, t.HP; the result goes in t.Result),
--cast by data.Player. noCritTag: don't tag the hit as a crit (Austerity friendly fire on the
--party uses this too, Damage.lua pstage_damageRecompute)
function MawSpellDamage(t, data, noCritTag)
	--mass distorsion
	if t.Spell == 44 then 
		if vars.AusterityMode then
			t.Result = t.HP*(0.02+0.02*t.Skill)	--Austerity: 2% of current HP + 2% per Earth skill; at most 90% after the divisors (Damage.lua)
		else
			t.Result = math.min(t.HP*0.15+t.HP*t.Skill*0.005)
		end
		return
	end
	--check for spell tier
	local spellTier=t.Spell%11
	if spellTier==0 then
		spellTier=11
	end
	--take damage info
	if spellPowers[t.Spell]==nil then return end
	diceMin=spellPowers[t.Spell].diceMin
	diceMax=spellPowers[t.Spell].diceMax
	damageAdd=spellPowers[t.Spell].dmgAdd
	local ascensionSkill=0
	if data and data.Player then
		ascensionSkill,m = SplitSkill(data.Player:GetSkill(const.Skills.Learning))
		local id=data.Player:GetIndex()
		if table.find(elementalistClass, data.Player.Class) then
			ascensionSkill=0
			m=4
			for i=12,15 do
				local skill = SplitSkill(data.Player.Skills[i])
				ascensionSkill=ascensionSkill+skill
			end
			ascensionSkill=ascensionSkill/4
			vars.eleStacks=vars.eleStacks or {}
			vars.eleStacks[id]=vars.eleStacks[id] or 0
		end
		diceMin, diceMax, damageAdd = ascendSpellDamage(ascensionSkill, m, t.Spell, data.Player:GetIndex(), nil, t.Mastery)
		if table.find(elementalistClass, data.Player.Class) then
			diceMax=round(diceMax*(1+vars.eleStacks[id]*0.1))
			damageAdd=round(damageAdd*(1+vars.eleStacks[id]*0.1))
		end
	end
	--calculate
	if t.Spell>1 and t.Spell<132 or t.Spell==200 or t.Spell==201 then
		if diceMin~=diceMax then --roll dices
			damage=0
			for i=1,t.Skill do
				damage=damage+math.random(diceMin,diceMax)
			end
			t.Result=damageAdd+damage
		else
			--equal dice (Meteor Shower, Starburst, Armageddon...): use the ascended value
			t.Result=damageAdd+diceMax*t.Skill
		end
	end
	
	--int/crit/enchant scaling
	if data and data.Player and (data.Player.Class==10 or data.Player.Class==11 or table.find(dkClass, data.Player.Class)) then return end
	local hitCritMult
	if data and data.Player then
		if data.Player.Class==10 or data.Player.Class==11 then return end --dragons scale off might
		
		local critChance, critMult, success=getCritInfo(data.Player,"spell")
		
		--int/pers scaling: same level-normalized curve as might on melee
		local int=data.Player:GetIntellect()
		local per=data.Player:GetPersonality()
		local mult=1+getIntellectDamageMultiplier(math.max(int,per), data.Player.LevelBase)
		t.Result=t.Result*mult
		if success then
			t.Result=t.Result*critMult
			hitCritMult=critMult
			if not noCritTag then
				MawCore.DamageState.setCrit(true)
			end
		end
	end
	--enchants
	if data and data.Player then
		for i=0,2 do
			local it=data.Player:GetActiveItem(i)
			if it then
				local dmg1=calcEnchantDamage(data.Player, it, 0, true, true, "damage", hitCritMult)
				local dmg2=calcFireAuraDamage(data.Player, it, 0, false, true, "damage", hitCritMult)
				damage=(dmg1+dmg2)*GetSpellEnchantMult(t.Spell, ascensionSkill, t.Mastery)
				t.Result = t.Result+damage
			end
		end
	end
	
end


--spells that borrow another spell's numbers (lifedrain and souldrinker copies)
local spellAlias={[200]=111, [201]=99}

function events.GameInitialized2()
	for copy, source in pairs(spellAlias) do
		local to, from=spellPowers[copy], spellPowers[source]
		to.dmgAdd, to.diceMin, to.diceMax=from.dmgAdd, from.diceMin, from.diceMax
		to.coefBase, to.coefScaling=from.coefBase, from.coefScaling
	end
end

--the character a spell number belongs to: the caster when known, else the character
--the spell book is being recalculated for (ascension), else the selected one
ascensionPlayer=nil
local function spellOwner(index)
	if index then
		return Party.PlayersArray[index]
	end
	if ascensionPlayer then
		return ascensionPlayer
	end
	if Game.CurrentPlayer and Game.CurrentPlayer>=0 and Game.CurrentPlayer<=Party.High then
		return Party[Game.CurrentPlayer]
	end
end

--trained level of the spell's own school, without item bonuses: it sets how much each
--die is worth, while t.Skill (items included) still sets how many dice are rolled.
--Spells 100-132 are the racial schools (Dark Elf, Vampire, Dragon), numbered on the same
--11-per-school pattern. No player found returns nil, which counts as an even split.
local function trainedSchoolSkill(spell, index)
	local pl=spellOwner(index)
	local id=spellAlias[spell] or spell
	if not pl or id<1 or id>132 then
		return nil
	end
	return (SplitSkill(pl.Skills[12+math.floor((id-1)/11)]))
end

local function spellMastery(spell, index, castMastery)
	local mastery=castMastery
	if not mastery or mastery<1 then
		local pl=spellOwner(index)
		local id=spellAlias[spell] or spell
		if pl and id>=1 and id<=132 then
			local _
			_, mastery=SplitSkill(pl.Skills[12+math.floor((id-1)/11)])
		end
	end
	if not mastery or mastery<1 then
		return 4
	end
	return math.min(mastery, 4)
end

function GetSpellMasteryRow(spell, castMastery, index)
	local power=spellPowers[spellAlias[spell] or spell]
	local mastery=spellMastery(spell, index, castMastery)
	return byMastery(power.coefBase, mastery), byMastery(power.coefScaling, mastery), power.cost[mastery]
end

-----------------------
--Focused Ascension
-----------------------
--A character whose trained Ascension is above their trained Meditation casts with the
--focused curves in MawCore.Formulas (focusBaseScale, focusDiceScale, focusMana...):
--far more damage and healing per cast, mana that grows with the spell's own cost.
--Item bonuses don't count for the comparison, so swapping gear can't flip it.
--Classes with their own spell rules (the groups in focusExcludedGroups, and dragons),
--racial spells (100+) and the spells below keep the normal formula. Seraphs can focus,
--and spellstrike adds its weapon part on top. Austerity only.
focusExcludedSpells={
	[44]=true,	--Mass Distortion
	[55]=true,	--Resurrection
}

focusExcludedGroups={shaman=true, dk=true, elementalist=true, assassin=true}

function ascensionFocusAllowed(pl)
	if not (vars and vars.AusterityMode) then
		return false
	end
	if not pl or pl.Class==10 or pl.Class==11 then
		return false
	end
	local group=MawCore.Classes and MawCore.Classes.of and MawCore.Classes.of(pl)
	if group and focusExcludedGroups[group.name] then
		return false
	end
	return true
end

function isAscensionFocused(pl)
	if not ascensionFocusAllowed(pl) then
		return false
	end
	local ascension=SplitSkill(pl.Skills[const.Skills.Learning])
	local meditation=SplitSkill(pl.Skills[const.Skills.Meditation])
	return ascension>meditation
end

function isFocusSpell(spell)
	local id=spellAlias[spell] or spell
	return id>=1 and id<=99 and not focusExcludedSpells[id]
end

function ascendSpellDamage(skill, mastery, spell, index, school, castMastery)
	--empower spell buff
	local empowerMult=1
	if vars.MAWSETTINGS.buffRework=="ON" and vars.mawbuff[28] then
		local s, m=getBuffSkill(28)
		empowerMult=1+GetBuffMultiplier(const.Spells.Haste, s, m)
	end
	
	diceMin=spellPowers[spell].diceMin*empowerMult
	diceMax=spellPowers[spell].diceMax*empowerMult
	damageAdd=spellPowers[spell].dmgAdd*empowerMult
	
	local F=MawCore.Formulas
	--focused Ascension: base and dice get their own curves, no cheap-spell boost.
	--The low end of the die stays put and the top takes all the scaling, so the
	--average roll gets the full multiplier and the "1-X" spell texts stay true.
	if isFocusSpell(spell) and isAscensionFocused(spellOwner(index)) then
		local diceMult=F.focusDiceScale(skill)*F.spellDamageMult
		diceMax=round((diceMin+diceMax)*diceMult-diceMin)
		diceMin=round(diceMin)
		damageAdd=round(damageAdd*F.focusBaseScale(skill)*F.spellDamageMult)
		return diceMin, diceMax, damageAdd
	end
	local costOf=spellPowers[spellAlias[spell] or spell]
	if not F.austerity() then
		local coefBase, coefScaling, cost=GetSpellMasteryRow(spell, castMastery, index)
		local raised=F.spellBaseCost(cost, skill)
		local refBase, refDie=F.spellTableDamage(raised, 1, 1)
		local scale=empowerMult*(costOf.delay and costOf.delay[1] or 100)/100
		local avgDie
		damageAdd, avgDie=F.ascendSpellParts(refBase*scale, refDie*scale, skill, coefBase, coefScaling, raised)
		diceMax=2*avgDie-diceMin
		diceMin, diceMax, damageAdd = round(diceMin), round(diceMax), round(damageAdd)
		return diceMin, math.max(diceMax, diceMin), damageAdd
	end
	if school==nil then
		school=trainedSchoolSkill(spell, index)
	end
	diceMax=diceMax*F.spellDiceScale(skill, school)*F.spellDamageMult
	damageAdd=damageAdd*F.spellAddScale(skill)*F.spellDamageMult
	
	--cheap-spell boost on the flat part and the dice. Only the top of the dice range
	--scales, so the top also gets (boost-1)*diceMin: the average roll then gets the
	--full boost, (diceMin + diceMax*boost + (boost-1)*diceMin)/2 = boost*(diceMin+diceMax)/2
	local boost=F.spellCheapBoost(skill, costOf and costOf.cost and costOf.cost[4])
	damageAdd=damageAdd*boost
	diceMax=diceMax*boost+(boost-1)*diceMin
		
	diceMin, diceMax, damageAdd = round(diceMin), round(diceMax), round(damageAdd)
	return diceMin, diceMax, damageAdd
end

--the ascension curve applied to a healing spell's raw base/scaling pair
function ascendHealingValues(skill, base, scaling)
	scaling=scaling*MawCore.Formulas.healScalingScale(skill)
	base=base*MawCore.Formulas.healBaseScale(skill)
	return round(scaling), round(base)
end

function ascendSpellHealing(skill, mastery, spell, healM)
	base=healingSpells[spell].Base[healM]
	scaling=healingSpells[spell].Scaling[healM]
	scaling, base = ascendHealingValues(skill, base, scaling)
	return scaling, base
end

--add enchant damage


spellbonusdamage={}
spellbonusdamage[4] = {["low"]=6, ["high"]=8}
spellbonusdamage[5] = {["low"]=18, ["high"]=24}
spellbonusdamage[6] = {["low"]=36, ["high"]=48}
spellbonusdamage[7] = {["low"]=4, ["high"]=10}
spellbonusdamage[8] = {["low"]=12, ["high"]=30}
spellbonusdamage[9] = {["low"]=24, ["high"]=60}
spellbonusdamage[10] = {["low"]=2, ["high"]=12}
spellbonusdamage[11] = {["low"]=6, ["high"]=36}
spellbonusdamage[12] = {["low"]=12, ["high"]=72}
spellbonusdamage[13] = {["low"]=12, ["high"]=12}
spellbonusdamage[14] = {["low"]=24, ["high"]=24}
spellbonusdamage[15] = {["low"]=48, ["high"]=48}
spellbonusdamage[39] = {["low"]=40, ["high"]=80}

aoespells = {6, 8, 9, 10, 15, 22, 24, 32, 41, 43, 84, 93, 97, 98, 99, 123, 201}

function GetSpellEnchantMult(spell, ascensionSkill, castMastery)
	local power=spellPowers[spell]
	if not power then
		return 0
	end
	if vars.AusterityMode then
		return 1.015^ascensionSkill/(table.find(aoespells, spell) and 2.5 or 1)
	end
	local coefBase, coefScaling=GetSpellMasteryRow(spell, castMastery)
	return (coefBase+coefScaling)/2
end

--function for tooltips
function dmgAddTooltip(skill, mastery, spell)
	_, _, dmgAdd = ascendSpellDamage(skill, mastery, spell)
	return dmgAdd
end

function diceMaxTooltip(skill, mastery, spell)
	_, diceMax, _ = ascendSpellDamage(skill, mastery, spell)
	return diceMax
end

--backup healing tooltips
local healingList={49, 54, 55, 68, 74, 77}
function events.GameInitialized2()
	baseHealTooltip={}
	for i=1,6 do
		baseHealTooltip[healingList[i]]=Game.SpellsTxt[healingList[i]].Description
	end
end
--adjust mana cost and tooltips	
local lastAscension={}
local ascensionQueued=false
local function queuedAscension()
	ascensionQueued=false
	if lastAscension.index==Game.CurrentPlayer and lastAscension.frame==MawCore.Scheduler.frame
			and lastAscension.seq==MawCore.Classes.presentSeq then
		return
	end
	ascension()
end
function events.Action(t)
	if not ascensionQueued then
		ascensionQueued=true
		RunNextTick(queuedAscension)
	end
--[[	if t.Action==25 then
		ascension()
		local id=Game.CurrentPlayer
		if id>=0 and id<=Party.High then
			local pl=Party[id]
			local spellCast=0
			if t.Param==0 then
				spellCast=pl.QuickSpell
			elseif t.Param==1 then
				spellCast=pl.AttackSpell
			end
			local s,m=SplitSkill(pl.Skills[11+math.ceil(spellCast/11)])
			if pl.SP<Game.Spells[spellCast]["SpellPoints" .. masteryName[m] ] then
				--DoGameAction(23,0,0)
				t.Handled=true
				debug.Message(t.Action)
			else
				Game.ShowStatusText(id .. "  " .. spellCast .. "  " ..Game.Spells[spellCast]["SpellPoints" .. masteryName[m] ])
			end
		end
	end
	]]
end

function events.SelectedPlayerChanged(t)
	local index=t.Player
	if index==-1 then
		local lowestDelay=math.huge
		for i=0,Party.High do
			local delay=Party[i].RecoveryDelay
			if delay<lowestDelay then
				lowestDelay=delay
				index=i
			end
		end
	end
	if index>=0 and index<=Party.High then
		checkSkills(index)
		ascension(index)
	end
end

local function meleeSchoolSlot(spell)
	for _, slots in pairs(MawCore.MeleeSchool.SLOTS) do
		if table.find(slots, spell) then
			return true
		end
	end
	return false
end

function events.ShowSpellInfo(t)
	local index=Game.CurrentPlayer
	if index<0 or index>Party.High then
		return
	end
	ascension(index, t.SpellId)
	ascensionSpellText(index, t.SpellId)
	if MawCore.MeleeSchool.active() and meleeSchoolSlot(t.SpellId) then
		MawCore.MeleeSchool.apply(index)
	end
end

-----------------------
--Healing Spells
-----------------------
healingSpellList={const.Spells.RemoveCurse,const.Spells.Resurrection,const.Spells.Heal,const.Spells.CureDisease,const.Spells.PowerCure}

-- Calculate personality-based mana cost reduction
function getPersonalityManaCostMult(personality, level)
	level = math.min(level,1000)

	local personalityDivisor = 10 + (level) * 60 / 1000
	local reductionPercent = personality / personalityDivisor
	return (0.99^reductionPercent)
end

function getPersonalityManaCostReduction(pl)
	return getPersonalityManaCostMult(pl:GetPersonality(), getTotalLevel())
end

local function onlyList(list, only)
	if not only then
		return list
	end
	return table.find(list, only) and {only} or {}
end

local function onlyMap(map, only)
	if not only then
		return map
	end
	return {[only]=map[only]}
end

--Mana cost of the control spells.
local function ascendCCSpellCosts(pl, s, m, personalityReduction, only)
	--Austerity (old CC): the caster's level sets the cost, x(1 + 2 x difficulty), at every mastery
	local oldCC=oldCCActive()
	local diff=oldCC and getCCDiffMult(Game.BolsterAmount)
	local _, ccCostMult=GetAscensionCostMults(pl, s, m)
	for key, value in pairs(onlyMap(CCMAP, only)) do
		for i=1,4 do
			local baseCost = spellCost[key][masteryName[i]]*ccCostMult
			if oldCC then
				baseCost = round((value.BaseCost+pl.LevelBase/value.ScalingCost/3)*(1+diff*2))
			end
			local finalCost=math.min(math.ceil(baseCost * personalityReduction), 65000)
			Game.Spells[key]["SpellPoints" .. masteryName[i]]=finalCost
		end
		if key==122 then
			Game.Spells[key]["SpellPointsNormal"]=15
			Game.Spells[key]["SpellPointsExpert"]=15
			Game.Spells[key]["SpellPointsMaster"]=25
			Game.Spells[key]["SpellPointsGM"]=30
		end
	end
end


--monsters no longer carry bolstered resistances, so the CC tooltips assume a
--monster at the caster's level and convert: roughly 1 resistance per 2 levels
CC_TOOLTIP_LEVELS_PER_RESISTANCE = 2
learnableSpells={{1,2,3,4},{5,6,7},{8,9,10},{11}}
local tierMinMastery={}
for m=1,#learnableSpells do
	for _,tier in ipairs(learnableSpells[m]) do
		tierMinMastery[tier]=m
	end
end

function GetSpellMinMastery(spellId)
	return tierMinMastery[spellId%11==0 and 11 or spellId%11] or 1
end

local masteryField={"Normal", "Expert", "Master", "GM"}

local function ascendCCTooltips(pl, s, spell)
	if oldCCActive() then
		--old CC: a flat duration, and the chance against a monster of your level
		--(resistance about half its level, as under the old bolster)
		local L=math.min(pl.LevelBase, 255)
		local key, value=spell, CCMAP[spell]
		if value then
			local seconds=oldCCDuration(key)/const.Minute*MawCore.Formulas.gameMinuteSeconds
			local skill=SplitSkill(pl:GetSkill(value.School or const.Skills.Earth))
			local chance=math.min(30/(30+L*0.75)*(1+skill*value.ChanceMult), 1)
			if key~=const.Spells.Stun then
				chance=math.max(chance, 0.15)
			end
			local line=string.format("Duration: %g seconds\nChance: %d%% against a monster of your level (+%g%% per skill level)",
				seconds, round(chance*100), value.ChanceMult*100)
			local minMastery=GetSpellMinMastery(key)
			for m=1,#masteryField do
				Game.SpellsTxt[key][masteryField[m]] = m<minMastery and "n/a" or line
			end
		end
		return
	end
	local resistance=pl.LevelBase/CC_TOOLTIP_LEVELS_PER_RESISTANCE
	local key, value=spell, CCMAP[spell]
	if value then
		--same shape as applyCCDebuff
		local duration=value.Duration/const.Minute*MawCore.Formulas.gameMinuteSeconds
			*1.015^s/(1 + resistance/100)
		local minMastery=GetSpellMinMastery(key)
		for m=1,#masteryField do
			local line=string.format("Duration: %.1f seconds", duration*GetCCMasteryMult(value, m))
			if value.SplashRadius then
				line=string.format("%s, %d target%s", line, m, m>1 and "s" or "")
			end
			Game.SpellsTxt[key][masteryField[m]] = m<minMastery and "n/a" or line
		end
	end
end

--effective Ascension skill and mastery: Elementalists and Shamans use the
--average of their magic schools at GM instead of the Ascension skill
local function ascensionLevel(pl)
	local level=pl:GetSkill(const.Skills.Learning)
	lastLevel=level
	local s,m = SplitSkill(level)
	local elementalist=false
	local id=pl:GetIndex()
	if table.find(elementalistClass, pl.Class) then
		elementalist=true
		s=0
		m=4
		for i=12,15 do
			local skill = SplitSkill(pl.Skills[i])
			s=s+skill
		end
		s=s/4
		vars.eleStacks=vars.eleStacks or {}
		vars.eleStacks[id]=vars.eleStacks[id] or 0
	end
	if table.find(shamanClass, pl.Class) then
		s=0
		m=4
		for i=12,18 do
			local skill = SplitSkill(pl.Skills[i])
			s=s+skill
		end
		s=s/7
	end
	return s, m, elementalist, id
end
GetAscensionLevel=ascensionLevel

function GetAscensionCostMults(pl, s, m)
	local F=MawCore.Formulas
	local spellMult, ccMult, healMult=F.damageManaScale(s, m), F.ccManaScale(s, m), F.spellManaScale(s, m)
	if table.find(shamanClass, pl.Class) and not F.austerity() then
		return F.shamanAscensionCost(spellMult), F.shamanAscensionCost(ccMult), F.shamanAscensionCost(healMult)
	end
	return spellMult, ccMult, healMult
end

function GetAscensionBaseCost(pl, cost, s)
	local F=MawCore.Formulas
	local raised=F.spellBaseCost(cost, s)
	if table.find(shamanClass, pl.Class) and not F.austerity() then
		raised=cost*F.shamanAscensionCost(raised/cost)
	end
	return raised
end

--Mana cost of every damage spell.
local function ascendSpellCosts(pl, s, m, elementalist, id, personalityReduction, only)
	--Austerity Shaman: damage spells use the Ascension skill itself (Novice at most), so they pay
	--its mana cost like any caster, and on top of it a cost that grows like their school bonus
	local costMult=GetAscensionCostMults(pl, s, m)
	if table.find(shamanClass, pl.Class) and vars.AusterityMode then
		local a, am=SplitSkill(pl:GetSkill(const.Skills.Learning))
		costMult=MawCore.Formulas.shamanSpellCostMult(MawCore.Formulas.shamanSchoolSum(pl))*MawCore.Formulas.spellManaScale(a, am)
	end
	for _, num in ipairs(onlyList(spells, only)) do
		for i=1,4 do
			local cost=spellCost[num][masteryName[i]]
			local raised=GetAscensionBaseCost(pl, cost, s)
			local baseCost = raised*costMult
			Game.Spells[num]["SpellPoints" .. masteryName[i]]=math.min(math.ceil(baseCost * personalityReduction), 65000)
			if elementalist then
				local baseCost=round((raised+vars.eleStacks[id])*MawCore.Formulas.damageManaScale(s, m))
				Game.Spells[num]["SpellPoints" .. masteryName[i]]=math.min(round(math.ceil(baseCost*(1+vars.eleStacks[id]*0.075) * personalityReduction)),65000)
			end
		end
		if num==44 then	
			if vars.AusterityMode then	--Austerity: trained Earth^2.1/15, no items: the player sets the price
				local earth=SplitSkill(pl.Skills[const.Skills.Earth])
				Game.Spells[num]["SpellPointsGM"]=math.min(math.max(math.ceil(earth^2.1/15 * personalityReduction), 1), 65000)
			else
				Game.Spells[num]["SpellPointsGM"]=math.ceil(math.min(pl.LevelBase, 255)^1.4/12.5 * personalityReduction)
			end
		end
	end				
end

--change tooltips according to ascended damage
local damageTooltip={
	[2]=function(s, m)
		Game.SpellsTxt[2].Description=string.format("Launches a burst of fire at a single target.  Damage is %s+1-%s points of damage per point of skill in Fire Magic.   Firebolt is safe, effective and has a low casting cost.",dmgAddTooltip(s, m,2),diceMaxTooltip(s, m,2))
	end,
	[6]=function(s, m)
		Game.SpellsTxt[6].Description=string.format("Fires a ball of fire at a single target. When it hits, the ball explodes damaging all those nearby, including your characters if they're too close.  Fireball does 1-%s points of damage per point of skill in Fire Magic.",diceMaxTooltip(s, m,6))
	end,
	--fire spikes fix
	[7]=function(s, m)
		Game.SpellsTxt[7].Description="Drops a Fire Spike on the ground that waits for a creature to get near it before exploding.  Fire Spikes last until you leave the map or they are triggered."
		Game.SpellsTxt[7].Expert=string.format("Causes 1-%s points of damage per point of skill, 5 spikes maximum",diceMaxTooltip(s, m,7))
		Game.SpellsTxt[7].Master=string.format("Causes 1-%s points of damage per point of skill, 7 spikes maximum",diceMaxTooltip(s, m,7))
		Game.SpellsTxt[7].GM=string.format("Causes 1-%s points of damage per point of skill, 9 spikes maximum",diceMaxTooltip(s, m,7))
	end,
	----------------------------------------
	[8]=function(s, m)
		Game.SpellsTxt[8].Description=string.format("Reserve a mana percentage to surround your characters with a very hot fire that is only harmful to others.  The spell will deliver %s points of damage plus 1-%s per point of skill to all nearby monsters for as long as they remain in the area of effect.",dmgAddTooltip(s, m,8),diceMaxTooltip(s, m,8))
	end,
	[9]=function(s, m)
		Game.SpellsTxt[9].Description=string.format("Summons flaming rocks from the sky which fall in a large radius surrounding your chosen target.  Try not to be near the victim when you use this spell.  A single meteor does %s points of damage plus %s per point of skill in Fire Magic.  This spell only works outdoors.",dmgAddTooltip(s, m,9),diceMaxTooltip(s, m,9))
	end,
	[10]=function(s, m)
		Game.SpellsTxt[10].Description=string.format("Inferno burns all monsters in sight when cast, excluding your characters.  One or two castings can clear out a room of weak or moderately powerful creatures. Each monster takes %s points of damage plus %s per point of skill in Fire Magic.  This spell only works indoors.",dmgAddTooltip(s, m,10),diceMaxTooltip(s, m,10))
	end,
	[11]=function(s, m)
		Game.SpellsTxt[11].Description=string.format("Among the strongest direct damage spells available, Incinerate inflicts massive damage on a single target.  Only the strongest of monsters can expect to survive this spell.  Damage is %s points plus 1-%s per point of skill in Fire Magic.",dmgAddTooltip(s, m,11),diceMaxTooltip(s, m,11))
	end,
	[15]=function(s, m)
		Game.SpellsTxt[15].Description=string.format("Sparks fires small balls of lightning into the world that bounce around until they hit something or dissipate. It is hard to tell where they will go, so this spell is best used in a room crowded with small monsters. Each spark does 1-%s per point of skill in Air Magic.",diceMaxTooltip(s, m,15))
	end,
	[18]=function(s, m)
		Game.SpellsTxt[18].Description=string.format("Lightning Bolt discharges electricity from the caster's hand to a single target.  It always hits and does %s points plus 1-%s points of damage per point of skill in Air Magic.\n\nThe spell then arcs to a second target, hitting it as well.",dmgAddTooltip(s, m,18),diceMaxTooltip(s, m,18))
	end,
	[20]=function(s, m)
		Game.SpellsTxt[20].Description=string.format("Implosion is a nasty spell that affects a single target by destroying the air around it, causing a sudden inrush from the surrounding air, a thunderclap, and %s points plus 1-%s points of damage per point of skill in Air Magic.",dmgAddTooltip(s, m,20),diceMaxTooltip(s, m,20))
	end,
	[22]=function(s, m)
		Game.SpellsTxt[22].Description=string.format("Calls stars from the heavens to smite and burn your enemies.  Twenty stars are called, and the damage for each star is %s points plus %s per point of skill in Air Magic. Try not to get caught in the blast! This spell only works outdoors.",dmgAddTooltip(s, m,22),diceMaxTooltip(s, m,22))
	end,
	[24]=function(s, m)
		Game.SpellsTxt[24].Description=string.format("Sprays poison at monsters directly in front of your characters.  Damage is low, but few monsters have resistance to Water Magic, so it usually works.  Each shot does %s points of damage plus 1-%s per point of skill.",dmgAddTooltip(s, m,24),diceMaxTooltip(s, m,24))
	end,
	[26]=function(s, m)
		Game.SpellsTxt[26].Description=string.format("Fires a bolt of ice at a single target.  The missile does %s + 1-%s points of damage per point of skill in Water Magic.",dmgAddTooltip(s, m,26),diceMaxTooltip(s, m,26))
	end,
	[29]=function(s, m)
		Game.SpellsTxt[29].Description=string.format("Acid burst squirts a jet of extremely caustic acid at a single victim.  It always hits and does %s points of damage plus 1-%s per point of skill.",dmgAddTooltip(s, m,29),diceMaxTooltip(s, m,29))
	end,
	[32]=function(s, m)
		Game.SpellsTxt[32].Description=string.format("Fires a ball of ice in the direction the caster is facing.  The ball will shatter when it hits something, launching 7 shards of ice in all directions except the caster's.  The shards will ricochet until they strike a creature or melt.  Each shard does %s points of damage plus 1-%s per point of skill in Water Magic.",dmgAddTooltip(s, m,32),diceMaxTooltip(s, m,32))
	end,
	[34]=function(s, m)
		Game.SpellsTxt[34].Description="Slaps a monster with magical force, forcing it to recover from the stun spell before it can do anything else.  Stun also knocks monsters back a little, giving you a chance to get away while the getting is good.  The greater your skill in Earth Magic, the greater the effect of the spell."
	end,
	[37]=function(s, m)
		Game.SpellsTxt[37].Description=string.format("Summons a swarm of biting, stinging insects to bedevil a single target.  The swarm does %s points of damage plus 1-%s per point of skill in Earth Magic.",dmgAddTooltip(s, m,37),diceMaxTooltip(s, m,37))
	end,
	[39]=function(s, m)
		Game.SpellsTxt[39].Description=string.format("Fires a rotating, razor-thin metal blade at a single monster.  The blade does 1-%s points of damage per point of skill in Earth Magic.\n\nBlades is the only spell capable to deal Physical damage.",diceMaxTooltip(s, m,39))
	end,
	[41]=function(s, m)
		Game.SpellsTxt[41].Description=string.format("Releases a magical stone into the world that will explode when it comes into contact with a creature or enough time passes.  The rock will bounce and roll until it finds a resting spot, so be careful not to be caught in the blast.  The explosion causes %s points of damage plus 1-%s points of damage per point of skill in Earth Magic.",dmgAddTooltip(s, m,41),diceMaxTooltip(s, m,41))
	end,
	[43]=function(s, m)
		Game.SpellsTxt[43].Description=string.format("Launches a magical stone which bursts in air, sending shards of explosive earth raining to the ground.  The damage is 1-%s per point of skill in Earth Magic for each shard.  This spell can only be used outdoors.",diceMaxTooltip(s, m,43))
	end,
	--Game.SpellsTxt[44].Description=string.format("Increases the weight of a single target enormously for an instant, causing internal damage equal to %s%% of the monster's hit points plus another %s%% per point of skill in Earth Magic.  The bigger they are, the harder they fall.",dmgAddTooltip(s, m,44),diceMaxTooltip(s, m,44))
	[44]=function(s, m)
		if vars and vars.AusterityMode then
			Game.SpellsTxt[44].Description="Increases the weight of a single target enormously for an instant, causing internal damage equal to 2%% of the monster's current hit points plus another 2%% per point of skill in Earth Magic, at most 90%%. The bigger they are, the harder they fall."
		else
			Game.SpellsTxt[44].Description="Increases the weight of a single target enormously for an instant, causing internal damage equal to 15%% of the monster's hit points plus another 0.5%% per point of skill in Earth Magic. The bigger they are, the harder they fall."
		end
	end,
	[52]=function(s, m)
		Game.SpellsTxt[52].Description=string.format("This spell weakens the link between a target's body and soul, causing %s + 1-%s points of damage per point of skill in Spirit Magic to all monsters near the caster.",dmgAddTooltip(s, m,52),diceMaxTooltip(s, m,52))
	end,
	[59]=function(s, m)
		Game.SpellsTxt[59].Description=string.format("Fires a bolt of mental force which damages a single target's nervous system.  Mind Blast does %s points of damage plus 1-%s per point of skill in Mind Magic.",dmgAddTooltip(s, m,59),diceMaxTooltip(s, m,59))
	end,
	[65]=function(s, m)
		Game.SpellsTxt[65].Description=string.format("Similar to Mind Blast, Psychic Shock targets a single creature with mind damaging magic--only it has a much greater effect.  Psychic Shock does %s points of damage plus 1-%s per point of skill in Mind Magic.",dmgAddTooltip(s, m,65),diceMaxTooltip(s, m,65))
	end,
	[70]=function(s, m)
		Game.SpellsTxt[70].Description=string.format("Directly inflicts magical damage upon a single creature.  Harm does %s points of damage plus 1-%s per point of skill in Body Magic.",dmgAddTooltip(s, m,70),diceMaxTooltip(s, m,70))
	end,
	[76]=function(s, m)
		Game.SpellsTxt[76].Description=string.format("Flying Fist throws a heavy magical force at a single opponent that does %s points of damage plus 1-%s per point of skill in Body Magic.",dmgAddTooltip(s, m,76),diceMaxTooltip(s, m,76))
		Game.SpellsTxt[76].Description=string.format("Flying Fist throws a heavy magical force at a single opponent that does %s points of damage plus 1-%s per point of skill in Body Magic.",dmgAddTooltip(s, m,76),diceMaxTooltip(s, m,76))
	end,
	[78]=function(s, m)
		Game.SpellsTxt[78].Description=string.format("Fires a bolt of light at a single target that does %s + 1-%s points of damage per point of skill in light magic.  Damage vs. Undead is doubled.",dmgAddTooltip(s, m,78),diceMaxTooltip(s, m,78))
	end,
	[79]=function(s, m)
		Game.SpellsTxt[79].Description=string.format("Calls upon the power of heaven to undo the evil magic that extends the lives of the undead, inflicting %s points of damage plus 1-%s per point of skill in Light Magic upon a single, unlucky target.  This spell only works on the undead.",dmgAddTooltip(s, m,79),diceMaxTooltip(s, m,79))
	end,
	[84]=function(s, m)
		Game.SpellsTxt[84].Description=string.format("Inflicts %s points of damage plus %s per point of skill in Light Magic on all creatures in sight.  This spell can only be cast indoors.",dmgAddTooltip(s, m,84),diceMaxTooltip(s, m,84))
	end,
	[87]=function(s, m)
		Game.SpellsTxt[87].Description=string.format("Sunray is the second most devastating damage spell in the game. It does %s points of damage plus 1-%s points per point of skill in Light Magic, by concentrating the light of the sun on one unfortunate creature. Indoors it can be cast at any time; outdoors it only works during the day.",dmgAddTooltip(s, m,87),diceMaxTooltip(s, m,87))
	end,
	[90]=function(s, m)
		Game.SpellsTxt[90].Description=string.format("A poisonous cloud of noxious gases is formed in front of the caster and moves slowly away from your characters.  The cloud does %s points of damage plus 1-%s per point of skill in Dark Magic and lasts until something runs into it.",dmgAddTooltip(s, m,90),diceMaxTooltip(s, m,90))
	end,
	[93]=function(s, m)
		Game.SpellsTxt[93].Description=string.format("Fires a blast of hot, jagged metal in front of the caster, striking any creature that gets in the way.  Each piece inflicts 1-%s points of damage per point of skill in Dark Magic.",diceMaxTooltip(s, m,93))
	end,
	[97]=function(s, m)
		Game.SpellsTxt[97].Description=string.format("Dragon Breath empowers the caster to exhale a cloud of toxic vapors that targets a single monster and damage all creatures nearby, doing 1-%s points of damage per point of skill in Dark Magic.",diceMaxTooltip(s, m,97))
	end,
	[98]=function(s, m)
		Game.SpellsTxt[98].Description=string.format("This spell is the town killer. Armageddon inflicts %s points of damage plus %s point of damage for every point of Dark skill your character has to every creature on the map, including all your characters. It can only be cast three times per day and only outdoors.",dmgAddTooltip(s, m,98),diceMaxTooltip(s, m,98))
	end,
	[99]=function(s, m)
		Game.SpellsTxt[99].Description=string.format("This horrible spell sucks the life from all creatures in sight, friend or enemy.  Souldrinker then transfers that life to your party in much the same fashion as Shared Life.  Damage (and healing) is %s + 1-%s per point of skill.",dmgAddTooltip(s, m,99),diceMaxTooltip(s, m,99))
	end,
	[103]=function(s, m)
		Game.SpellsTxt[103].Description=string.format("This frightening ability grants the Dark Elf the power to wield Darkfire, a dangerous combination of the powers of Dark and Fire. Any target stricken by the Darkfire bolt resists with either its Fire or Dark resistance--whichever is lower. Damage is %s points of damage plus 1-%s per point of skill.",dmgAddTooltip(s, m,103),diceMaxTooltip(s, m,103))
	end,
	[111]=function(s, m)
		Game.SpellsTxt[111].Description=string.format("Lifedrain allows the vampire to damage his or her target and simultaneously heal based on the damage done in the Lifedrain.  This ability does 1-%s points of damage per skill.",diceMaxTooltip(s, m,111))
		Game.SpellsTxt[111].Master="Faster recovery rate"
		Game.SpellsTxt[111].GM="Fastest recovery rate"
	end,
	[123]=function(s, m)
		Game.SpellsTxt[123].Description="This ability is an upgraded version of the normal Dragon breath weapon attack.  It acts much like a fireball, striking its target and exploding out to hit everything near it, except the explosion does much more damage than most fireballs."
	end,
}

local function ascendDamageTooltips(s, m, spell)
	local tooltip=damageTooltip[spell]
	if tooltip then
		tooltip(s, m)
	end
end

function getBaseHealingSpells()
	--Austerity doubles Shared Life's per-point healing
	local sharedLifeScale=vars and vars.AusterityMode and 2 or 1
	if vars.insanityMode then
		return {
			[const.Spells.RemoveCurse]=    {["Cost"]={0,15,30,60,[0]=0}, ["Base"]={0,20,40,60,[0]=0}, ["Scaling"]={0,8,12,16}},
			[const.Spells.SharedLife]=    {["Cost"]={0,0,25,40,[0]=0}, ["Base"]={0,0,0,0,[0]=0}, ["Scaling"]={0,0,7*sharedLifeScale,9*sharedLifeScale}},
			[const.Spells.Resurrection]={["Cost"]={0,0,0,300,[0]=0}, ["Base"]={0,0,0,450,[0]=0}, ["Scaling"]={0,0,0,50}},
			[const.Spells.Heal]=        {["Cost"]={6,15,24,40,[0]=0}, ["Base"]={12,24,36,48,[0]=0}, ["Scaling"]={6,9,12,15}},
			[const.Spells.CureDisease]=    {["Cost"]={0,0,45,100,[0]=0}, ["Base"]={0,0,50,100,[0]=0}, ["Scaling"]={0,0,16,25}},
			[const.Spells.PowerCure]=    {["Cost"]={0,0,0,150,[0]=0}, ["Base"]={0,0,0,50,[0]=0}, ["Scaling"]={0,0,0,12}}
		}
	end
	return {
		[const.Spells.RemoveCurse]=    {["Cost"]={0,5,10,20,[0]=0}, ["Base"]={0,10,20,30,[0]=0}, ["Scaling"]={0,4,6,8}},
		[const.Spells.SharedLife]=    {["Cost"]={0,0,25,40,[0]=0}, ["Base"]={0,0,0,0,[0]=0}, ["Scaling"]={0,0,7*sharedLifeScale,9*sharedLifeScale}},
		[const.Spells.Resurrection]={["Cost"]={0,0,0,100,[0]=0}, ["Base"]={0,0,0,150,[0]=0}, ["Scaling"]={0,0,0,21}},
		[const.Spells.Heal]=        {["Cost"]={2,4,6,8,[0]=0}, ["Base"]={4,8,12,16,[0]=0}, ["Scaling"]={2,3,4,6}},
		[const.Spells.CureDisease]=    {["Cost"]={0,0,15,25,[0]=0}, ["Base"]={0,0,25,40,[0]=0}, ["Scaling"]={0,0,7,10}},
		[const.Spells.PowerCure]=    {["Cost"]={0,0,0,30,[0]=0}, ["Base"]={0,0,0,15,[0]=0}, ["Scaling"]={0,0,0,4}}
	}
end

--normal-difficulty heal costs: focused Ascension puts these in the cost exponent and
--multiplies by the Insanity premium (insanity cost / normal cost) afterwards
local healNormalCost={[49]={0,5,10,20}, [54]={0,0,25,40}, [55]={0,0,0,100}, [68]={2,4,6,8}, [74]={0,0,15,25}, [77]={0,0,0,30}}

--focused heal numbers for one mastery: base, scaling and mana cost before Personality.
--Also used by spellstrike's channeled healing (Spellstrike.lua), which prices heals per player.
function focusedHealValues(spell, mastery, a, am)
	local base=getBaseHealingSpells()[spell]
	local F=MawCore.Formulas
	local normal=healNormalCost[spell] and healNormalCost[spell][mastery] or 0
	local cost=0
	if normal>0 then
		cost=F.focusMana(normal, a, am)*base.Cost[mastery]/normal
	end
	return base.Base[mastery]*F.focusHealBaseScale(a), base.Scaling[mastery]*F.focusHealDiceScale(a), cost
end

local function ascendHealingSpells(pl, s, m, personalityReduction, only)
	-----------------------
	--Healing Spells
	-----------------------
	local base=getBaseHealingSpells()
	if only then
		if not (healingSpells and base[only]) then
			return
		end
		healingSpells[only]=base[only]
	else
		healingSpells=base
	end
	local focused=isAscensionFocused(pl)
	local F=MawCore.Formulas
	local _, _, spellCostMult=GetAscensionCostMults(pl, s, m)
	for _, spell in ipairs(onlyList(healingList, only)) do
		for v=1,4 do
			if focused and isFocusSpell(spell) then
				local base, scaling, focusCost=focusedHealValues(spell, v, s, m)
				healingSpells[spell].Cost[v]=math.min(round(focusCost*personalityReduction), 65000)
				healingSpells[spell].Base[v]=round(base)
				healingSpells[spell].Scaling[v]=round(scaling)
			else
				local baseCost = healingSpells[spell].Cost[v]*spellCostMult
				healingSpells[spell].Cost[v]=math.min(round(baseCost*personalityReduction), 65000)
				healingSpells[spell].Scaling[v], healingSpells[spell].Base[v]=ascendSpellHealing(s, m, spell, v)
			end
		end
	end
	--shaman modifier
	if table.find(shamanClass, pl.Class) then
		local s=0
		for school=12,18 do
			skill=SplitSkill(pl.Skills[school])
			s=s+skill
		end
		local mult=MawCore.Formulas.shamanHealBonus(s)
		local costMult=vars.AusterityMode and MawCore.Formulas.shamanHealCostMult(s) or 1
		for i=1,5 do
			if not only or healingList[i]==only then
				for v=1,4 do
					healingSpells[healingList[i]].Scaling[v]=round(healingSpells[healingList[i]].Scaling[v]*mult)
					healingSpells[healingList[i]].Base[v]=round(healingSpells[healingList[i]].Base[v]*mult)
					healingSpells[healingList[i]].Cost[v]=math.min(round(healingSpells[healingList[i]].Cost[v]*costMult), 65000)
				end
			end
		end
	end
end

local healCost={
	[49]=function(sp)
		Game.Spells[49]["SpellPointsExpert"]=math.ceil(sp.Cost[2])
		Game.Spells[49]["SpellPointsMaster"]=math.ceil(sp.Cost[3])
		Game.Spells[49]["SpellPointsGM"]=math.ceil(sp.Cost[4])
	end,
	[54]=function(sp)
		Game.Spells[54]["SpellPointsMaster"]=math.ceil(sp.Cost[3])
		Game.Spells[54]["SpellPointsGM"]=math.ceil(sp.Cost[4])
	end,
	[55]=function(sp)
		Game.Spells[55]["SpellPointsGM"]=math.ceil(sp.Cost[4])
	end,
	[68]=function(sp)
		Game.Spells[68]["SpellPointsNormal"]=math.ceil(sp.Cost[1])
		Game.Spells[68]["SpellPointsExpert"]=math.ceil(sp.Cost[2])
		Game.Spells[68]["SpellPointsMaster"]=math.ceil(sp.Cost[3])
		Game.Spells[68]["SpellPointsGM"]=math.ceil(sp.Cost[4])
	end,
	[74]=function(sp)
		Game.Spells[74]["SpellPointsMaster"]=math.ceil(sp.Cost[3])
		Game.Spells[74]["SpellPointsGM"]=math.ceil(sp.Cost[4])
	end,
	[77]=function(sp)
		Game.Spells[77]["SpellPointsGM"]=math.ceil(sp.Cost[4])
	end,
}

local function ascendHealingCosts(only)
	if not healingSpells then
		return
	end
	for spell, cost in pairs(onlyMap(healCost, only)) do
		cost(healingSpells[spell])
	end
end

local healTooltip={
	[49]=function(sp)
		Game.SpellsTxt[49].Expert=string.format("%s Mana cost: \ncures %s + %s HP per point of skill\n1 day limit\n",sp.Cost[2], sp.Base[2], sp.Scaling[2])
		Game.SpellsTxt[49].Master=string.format("%s Mana cost: \ncures %s + %s HP per point of skill\n1 day limit\n",sp.Cost[3], sp.Base[3], sp.Scaling[3])
		Game.SpellsTxt[49].GM=string.format("%s Mana cost: \ncures %s + %s HP per point of skill\n1 day limit\n",sp.Cost[4], sp.Base[4], sp.Scaling[4])
	end,
	[54]=function(sp)
		Game.SpellsTxt[54].Master=string.format("Adds %s + %s HP per point of skill to the pool", sp.Base[3], sp.Scaling[3])
		Game.SpellsTxt[54].GM=string.format("Adds %s + %s HP per point of skill to the pool", sp.Base[4], sp.Scaling[4])
	end,
	[53]=function(sp)
		Game.SpellsTxt[53].GM="Removes Death and Eradication with no time limit"
	end,
	[55]=function(sp)
		Game.SpellsTxt[55].GM=string.format("Cures %s + %s HP per point of skill", sp.Base[4], sp.Scaling[4])
	end,
	[68]=function(sp)
		Game.SpellsTxt[68].Normal=string.format("%s Mana cost: \ncures %s + %s HP per point of skill",sp.Cost[1], sp.Base[1], sp.Scaling[1])
		Game.SpellsTxt[68].Expert=string.format("%s Mana cost: \ncures %s + %s HP per point of skill",sp.Cost[2], sp.Base[2], sp.Scaling[2])
		Game.SpellsTxt[68].Master=string.format("%s Mana cost: \ncures %s + %s HP per point of skill",sp.Cost[3], sp.Base[3], sp.Scaling[3])
		Game.SpellsTxt[68].GM=string.format("%s Mana cost: \ncures %s + %s HP per point of skill",sp.Cost[4], sp.Base[4], sp.Scaling[4])
	end,
	[74]=function(sp)
		Game.SpellsTxt[74].Master=string.format("%s Mana cost: \ncures %s + %s HP per point of skill\n1 day limit\n",sp.Cost[3], sp.Base[3], sp.Scaling[3])
		Game.SpellsTxt[74].GM=string.format("%s Mana cost: \ncures %s + %s HP per point of skill\nno limit\n",sp.Cost[4], sp.Base[4], sp.Scaling[4])
	end,
	[77]=function(sp)
		Game.SpellsTxt[77].GM=string.format("%s Mana cost: \ncures %s + %s HP per point of skill",sp.Cost[4], sp.Base[4], sp.Scaling[4])
	end,
}

local function ascendHealingTooltips(spell)
	local tooltip=healTooltip[spell]
	if tooltip and healingSpells then
		tooltip(healingSpells[spell])
	end
end

local function ascendReservedCosts(only)
	if vars.MAWSETTINGS.buffRework=="ON" then
		for _, sp in ipairs(onlyList(buffSpellList, only)) do
			if buffSpell[sp] or utilitySpell[sp] then
				for v=1,4 do
					Game.Spells[sp]["SpellPoints" .. masteryName[v]]=0
				end
			end
		end
	end
end

local function ascendRemaining(pl, s, m, id, spell)
	--ADD CAST RECOVERY TIME 
	
	--haste
	local haste=math.floor(pl:GetSpeed()/10)
	if HasSpellHasteEnchant(pl) then
		haste=haste+20
	end
	
	adjustSpellTooltips(spell)

	if vars.MAWSETTINGS.buffRework=="ON" then
		if table.find(buffSpellList, spell) then
			local sp=spell
			if buffSpell[sp] then
				local cost, percent=getBuffCost(pl, sp)
				percent=round(percent*10000)/100
				local txt=StrColor(255,0,0,"\nNot Active")
				if vars.mawbuff[sp] then
					for j=0, Party.High do
						if Party[j]:GetIndex()==vars.mawbuff[sp] then
							txt=StrColor(0,255,0,"\nActive (" .. Party[j].Name .. ")")
						end
					end
				end
				if vars.legendaries and vars.legendaries[id] and table.find(vars.legendaries[id], 32) then
					Game.SpellsTxt[sp].Description=Game.SpellsTxt[sp].Description .. "\n\nHealth Reserved: " .. StrColor(0,255,0,percent .. "%" .. txt)
				else
					Game.SpellsTxt[sp].Description=Game.SpellsTxt[sp].Description .. "\n\nMana Reserved: " .. StrColor(0,100,255,percent .. "%" .. txt)
				end					
			elseif utilitySpell[sp] then
				local cost, percent=getBuffCost(pl, sp)
				cost=round(cost)
				local txt=StrColor(255,0,0,"\nNot Active")
				if vars.mawbuff[sp] then
					for j=0, Party.High do
						if Party[j]:GetIndex()==vars.mawbuff[sp] then
							txt=StrColor(0,255,0,"\nActive(" .. Party[j].Name .. ")")
						end
					end
				end
				if vars.legendaries and vars.legendaries[id] and table.find(vars.legendaries[id], 32) then
					Game.SpellsTxt[sp].Description=oldSpellTooltips[sp] .. "\n\nHealth Reserved: " .. StrColor(0,255,0,cost .. txt)
				else
					Game.SpellsTxt[sp].Description=oldSpellTooltips[sp] .. "\n\nMana Reserved: " .. StrColor(0,100,255,cost .. txt)
				end			
			end
			for v=1,4 do
				if buffSpell[sp] then
					Game.SpellsTxt[sp].Normal=""
					Game.SpellsTxt[sp].Expert=""
					Game.SpellsTxt[sp].Master=""
					Game.SpellsTxt[sp].GM=""
				elseif utilitySpell[sp] then
					Game.SpellsTxt[sp].Normal=""
					Game.SpellsTxt[sp].Expert=""
					Game.SpellsTxt[sp].Master=""
					Game.SpellsTxt[sp].GM=""
				end
			end
		end
	end

	local i=spell
	do
		local skill=11+math.ceil(i/11)
		local magicS, magicM=SplitSkill(pl.Skills[skill])
		if magicM>0 then
			local speed=getSpellDelay(pl,i)
			if table.find(spells, i) then
				Game.SpellsTxt[i].Description=Game.SpellsTxt[i].Description .. "\n\nRecovery time: " .. speed
			elseif healingSpells[i] then
				Game.SpellsTxt[i].Description=Game.SpellsTxt[i].Description .. "\n\nRecovery time: " .. speed
			elseif CCMAP[i] and i~=122 then
				Game.SpellsTxt[i].Description=oldSpellTooltips[i] .. "\n\nControl Spell duration is reduced by monster level but increased by Ascension; Recovery time is reduced by Spell Skill. Duration shown is against a level " .. pl.LevelBase .. " monster. Control duration against bosses is halved.\n\nRecovery time: " .. speed
			elseif buffSpell and (buffSpell[i] or utilitySpell[i]) then
				Game.SpellsTxt[i].Description=Game.SpellsTxt[i].Description .. "\n\nRecovery time: " .. oldTable[i][magicM]
			else
				Game.SpellsTxt[i].Description=oldSpellTooltips[i] .. "\n\nRecovery time: " .. oldTable[i][magicM]
			end
		end
		local capMastery=Skillz.MasteryLimit(pl,skill)
		local tier=i%11==0 and 11 or i%11
		if not pl.Spells[i] then
			local txt=StrColor(255,0,0,"\n\nCan't learn")
			for k=1,capMastery do
				if table.find(learnableSpells[k],tier) then
					txt=StrColor(255,0,0,"\n\nNot Learned")
				end
			end
			
			if table.find(spells, i) then
				Game.SpellsTxt[i].Description=Game.SpellsTxt[i].Description .. txt
			elseif healingSpells[i] then
				Game.SpellsTxt[i].Description=Game.SpellsTxt[i].Description .. txt
			elseif buffSpell and (buffSpell[i] or utilitySpell[i]) then
				Game.SpellsTxt[i].Description=Game.SpellsTxt[i].Description .. txt
			else
				Game.SpellsTxt[i].Description=oldSpellTooltips[i] .. txt
			end
		end
	end
end

--Focused Ascension: every other spell up to 99 gets the focused mana cost (damage,
--control, utility, and buffs while Buff Rework is off). Healing spells are priced in
--ascendHealingSpells; buffs under Buff Rework reserve mana instead of costing it.
--Game.Spells costs are shared by the whole party, so every cost this pass sets is
--put back to the spell's base cost before the next character is recalculated
--(the normal passes then set the ones they manage, as before).
local focusTouched={}
local function restoreFocusCosts(only)
	for id in pairs(focusTouched) do
		if not only or id==only then
			for v=1,4 do
				Game.Spells[id]["SpellPoints" .. masteryName[v]]=spellCost[id][masteryName[v]]
			end
			focusTouched[id]=nil
		end
	end
end

local function ascendFocusCosts(pl, s, m, personalityReduction, only)
	if not isAscensionFocused(pl) then
		return
	end
	local F=MawCore.Formulas
	local rework=vars.MAWSETTINGS.buffRework=="ON"
	local first, last=1, 99
	if only then
		first, last=only, math.min(only, 99)
	end
	for id=first,last do
		local reserved=rework and ((buffSpell and buffSpell[id]) or (utilitySpell and utilitySpell[id]))
		if isFocusSpell(id) and not (healingSpells and healingSpells[id]) and not reserved then
			for v=1,4 do
				local base=spellCost[id][masteryName[v]]
				if base and base>0 then
					Game.Spells[id]["SpellPoints" .. masteryName[v]]=math.min(math.ceil(F.focusMana(base, s, m)*personalityReduction), 65000)
					focusTouched[id]=true
				end
			end
		end
	end
end

function ascension(customIndex, only)
	local index=customIndex or Game.CurrentPlayer
	if index> Party.High then
		Game.CurrentPlayer=0
	end
	if index>=0 and index<=Party.High then
		if not only then
			lastAscension.index, lastAscension.frame, lastAscension.seq=index, MawCore.Scheduler.frame, MawCore.Classes.presentSeq
		end
		local pl=Party[index]
		restoreFocusCosts(only)
		
		if table.find(dkClass, pl.Class) then
			dkCosts(only)
			return
		end
		if table.find(assassinClass, pl.Class) then
			assassinCosts(pl, only)
			return
		end

		local s, m, elementalist, id = ascensionLevel(pl)
		local personalityReduction = getPersonalityManaCostReduction(pl)

		ascensionPlayer=pl
		ascendSpellCosts(pl, s, m, elementalist, id, personalityReduction, only)
		ascendHealingSpells(pl, s, m, personalityReduction, only)
		ascendHealingCosts(only)
		ascendReservedCosts(only)
		ascendCCSpellCosts(pl, s, m, personalityReduction, only)
		ascendFocusCosts(pl, s, m, personalityReduction, only)
		ascensionPlayer=nil
	end
end

local function restoreClassText(spell)
	for _, store in ipairs{spellDesc, spellDesc2} do
		local saved=store[spell]
		if saved then
			local txt=Game.SpellsTxt[spell]
			txt.Description, txt.Normal, txt.Expert, txt.Master, txt.GM=saved.Description, saved.Normal, saved.Expert, saved.Master, saved.GM
		end
	end
end

function ascensionSpellText(index, spell)
	local pl=Party[index]
	restoreClassText(spell)
	if table.find(dkClass, pl.Class) then
		adjustSpellTooltips(spell)
		dkTexts(index, spell)
		return
	end
	if table.find(assassinClass, pl.Class) then
		adjustSpellTooltips(spell)
		assassinTexts(spell)
		return
	end
	local s, m, elementalist, id = ascensionLevel(pl)
	ascensionPlayer=pl
	--Austerity Shaman damage spells use the Ascension skill itself, not the school average
	ascendDamageTooltips(table.find(shamanClass, pl.Class) and vars.AusterityMode and SplitSkill(pl:GetSkill(const.Skills.Learning)) or s, m, spell)
	if baseHealTooltip[spell] then
		Game.SpellsTxt[spell].Description=baseHealTooltip[spell]
	end
	ascendHealingTooltips(spell)
	ascendRemaining(pl, s, m, id, spell)
	ascendCCTooltips(pl, s, spell)
	ascensionPlayer=nil
end

---------------
-- BUFF REWORK (MAW SPELL)
---------------

function events.GameInitialized2()
	spScaling={}
	for i=0,Game.Classes.SPFactor.High do
		spScaling[i]=Game.Classes.SPFactor[i]
	end
	hpScalings={}
	for i=0,Game.Classes.HPFactor.High do
		hpScalings[i]=Game.Classes.HPFactor[i]
	end

	--dk
	spScaling[56]=3
	spScaling[57]=6
	spScaling[58]=9
	--shaman
	spScaling[59]=1
	spScaling[60]=1.5
	spScaling[61]=2
	--assassin
	spScaling[const.Class.Thief]=7.5
	spScaling[const.Class.Rogue]=7.5
	spScaling[const.Class.Assassin]=7.5
	spScaling[const.Class.Spy]=7.5

	vars = vars or {}
	vars.MAWSETTINGS = vars.MAWSETTINGS or {}

	-- map OFF local
	vars._maw_local_off = vars._maw_local_off or {}
end

-- === Tables d’origine ===
buffSpell={
[3]= {["Cost"]=60, ["Sound"]=10020, ["PartyBuff"]=6},--fire res
[4]= {["Cost"]=90, ["Sound"]=10040,},                --fire aura
[14]={["Cost"]=60, ["Sound"]=11020,["PartyBuff"]=0}, --air res
[25]={["Cost"]=60, ["Sound"]=12020,["PartyBuff"]=17},--water res
[36]={["Cost"]=60, ["Sound"]=13020,["PartyBuff"]=4}, --earth res
[58]={["Cost"]=60, ["Sound"]=15020,["PartyBuff"]=12},--mind res
[69]={["Cost"]=60, ["Sound"]=16020,["PartyBuff"]=1}, --body res
[5]= {["Cost"]=120,["Sound"]=10040,["PartyBuff"]=8}, --haste
[8]= {["Cost"]=40, ["Sound"]=10070,["PartyBuff"]=10},--immolation
[17]={["Cost"]=75, ["Sound"]=11050,["PartyBuff"]=14},--shield
[28]={["Cost"]=150,["Sound"]=10070,},                --empower magic
[38]={["Cost"]=75, ["Sound"]=13040,["PartyBuff"]=15},--stoneskin
[46]={["Cost"]=75, ["Sound"]=14010,["SingleBuff"]=1},--bless
[47]={["Cost"]=75, ["Sound"]=14020,["SingleBuff"]=4},--fate
[50]={["Cost"]=120,["Sound"]=14050,["SingleBuff"]=11},--preservation
[51]={["Cost"]=120,["Sound"]=14060,["PartyBuff"]=9}, --Heroism
[56]={["Cost"]=120,["Sound"]=15020,},                --Meditation
[71]={["Cost"]=120,["Sound"]=16040,["SingleBuff"]=12},--Regeneration
[73]={["Cost"]=75, ["Sound"]=16060,["SingleBuff"]=6},--Hammerhands
[75]={["Cost"]=180,["Sound"]=16080,["PartyBuff"]=13},--Protection from magic
[83]={["Cost"]=200,["Sound"]=17050,["PartyBuff"]=2}, --day of the gods
[85]={["Cost"]=150,["Sound"]=17070,["MultiBuff"]={6,0,17,4,12,1}},--day of Protection
[86]={["Cost"]=300,["Sound"]=17080,["MultiBuff"]={8,14,15}, ["SingleBuff"]=4},--hour of power
[91]={["Cost"]=150,["Sound"]=18020,},               --vampiric aura
[95]={["Cost"]=10, ["Sound"]=18060,["SingleBuff"]=10},--pain reflection
}
utilitySpell={
[1]= {["Cost"]=5,  ["Sound"]=10000,["PartyBuff"]=16},--torch
[12]={["Cost"]=5,  ["Sound"]=11000,["PartyBuff"]=19},--wizard eye
--[19]={["Cost"]=100,["Sound"]=11070,["PartyBuff"]=11},--Invisibility
--[21]={["Cost"]=120,["Sound"]=11090,["PartyBuff"]=7}, --fly
[27]={["Cost"]=20, ["Sound"]=12040,["PartyBuff"]=18},--water walk
--[124]={["Cost"]=20,["Sound"]=21020,["PartyBuff"]=7}, --fly
}

buffSpellList={1,3,4,12,14,21,25,27,28,36,56,58,69,5,8,17,38,46,47,50,51,71,73,75,83,85,86,91,95}
utilityBuffs={16,19,11,18}

mawPartyBuffList={6,0,17,4,12,1,8,10,14,15,9,13,2,16,19,18}
mawPartyBuffIgnore={16,19,11,18,10}
mawSingleBuffList={1,4,11,12,6,10}

--Multiplier buffs (haste, shield, empower, fate, heroism, hammerhands) as a
--fraction: 0.15 = +15%. Flat base plus the per-skill-point scaling, exactly
--what the effect sites used to compute inline -- one function so every site
--(and the tooltips) read the same numbers.
function GetBuffMultiplier(spellId, s, m)
	local bf=buffPower[spellId]
	if not bf then
		return 0
	end
	return bf.Base[m]/100 + bf.Scaling[m]*s/1000
end

--stat part of the rework buffs: fraction of the total stat granted.
--10% base, +1% per 5 skill levels (7 for light), capped at 20%
function GetBuffStatPct(s, light)
	local perLevel=light and 7 or 5
	return math.min(10+s/perLevel, 20)/100
end

buffPower={
	--resistance buffs: halved base, and the caster-level term is level/4
	[3]= {["Base"]={[0]=0,10,10,10,10}, ["Scaling"]={[0]=0,2,2,2,2}},
	[14]= {["Base"]={[0]=0,10,10,10,10}, ["Scaling"]={[0]=0,2,2,2,2}},
	[25]= {["Base"]={[0]=0,10,10,10,10}, ["Scaling"]={[0]=0,2,2,2,2}},
	[36]= {["Base"]={[0]=0,10,10,10,10}, ["Scaling"]={[0]=0,2,2,2,2}},
	[58]= {["Base"]={[0]=0,10,10,10,10}, ["Scaling"]={[0]=0,2,2,2,2}},
	[69]= {["Base"]={[0]=0,10,10,10,10}, ["Scaling"]={[0]=0,2,2,2,2}},
	[5]=  {["Base"]={[0]=0,10,10,10,10}, ["Scaling"]={[0]=0,2,2,2,2}},
	[17]= {["Base"]={[0]=0,15,15,15,15}, ["Scaling"]={[0]=0,3,3,3,3}},
	[28]= {["Base"]={[0]=0,15,15,15,15}, ["Scaling"]={[0]=0,3,3,3,3}},
	[38]= {["Base"]={[0]=0,20,20,20,20}, ["Scaling"]={[0]=0,2,2,2,2}},
	[46]= {["Base"]={[0]=0,20,20,20,20}, ["Scaling"]={[0]=0,2,2,2,2}},
	[47]= {["Base"]={[0]=0,5,5,5,5},    ["Scaling"]={[0]=0,1,1,1,1}},
	[51]= {["Base"]={[0]=0,15,15,15,15},["Scaling"]={[0]=0,3,3,3,3}},
	[56]= {["Base"]={[0]=0,10,10,10,10},["Scaling"]={[0]=0,2,2,2,2}},
	[71]= {["Base"]={[0]=0,5,5,5,5},    ["Scaling"]={[0]=0,2,2,2,2}},
	[73]= {["Base"]={[0]=0,15,15,15,15},["Scaling"]={[0]=0,3,3,3,3}},
	[83]= {["Base"]={[0]=0,20,20,20,20},["Scaling"]={[0]=0,2,2,2,2}},
	[85]= {["Base"]={[0]=0,10,10,10,10},["Scaling"]={[0]=0,2,2,2,2}},
	[86]= {["Base"]={[0]=0,10,10,10,10},["Scaling"]={[0]=0,2,2,2,2}},
}

-- === Gestion Load / Leave et purge des spéciaux ===
function events.LoadMap()
	if vars.MAWSETTINGS and vars.MAWSETTINGS.buffRework=="OFF" then return end
	if not vars.mawbuff then
		vars.mawbuff={}
		for i=1,#buffSpellList do
			vars.mawbuff[buffSpellList[i]]=false
		end
	end
	--remove buffs from pedestal/scrolls if going into another outside map
	if Map.IsOutdoor() then
		for i=1, #buffSpellList do
			local buff=buffSpellList[i]
			if vars.mawbuff[buff] then
				if type(vars.mawbuff[buff])=="string" and vars.mawbuff[buff]~=Map.Name and vars.mawbuff[buff]~="Temple" then
					vars.mawbuff[buff]=false
				end
			end
		end
	end
	--remove temples even indoor (flag LeaveMap)
	for i=1, #buffSpellList do
		if removeTempleBuffs then
			local buff=buffSpellList[i]
			if vars.mawbuff[buff] and vars.mawbuff[buff]=="Temple" then
				vars.mawbuff[buff]=false
			end
		end
	end
	removeTempleBuffs=false

	-- ré-appliquer l’état rework si actif
	if vars.MAWSETTINGS.buffRework=="ON" then
		mawBuffApply()
	end
end

function events.LeaveMap()
	if vars.MAWSETTINGS and vars.MAWSETTINGS.buffRework=="ON" then
		removeTempleBuffs=true
	end
end

-- interception Action & Cast
function events.Action(t)
	if t.Action==142 and (buffSpell[t.Param] or utilitySpell[t.Param]) and vars.MAWSETTINGS.buffRework=="ON" then
		t.Handled=true
		local pl=Party[t.Param2]
		local id=pl:GetIndex()
		mawBuffCast(pl, id, t.Param)
	end
end

function events.PlayerCastSpell(t)
	if (buffSpell[t.SpellId] or utilitySpell[t.SpellId]) and vars.MAWSETTINGS.buffRework=="ON" then
		-- Scrolls & Pedestals
		if t.TargetKind==4 or t.IsSpellScroll then
			vars.mawbuff[t.SpellId]=Map.Name
			RunNextTick(function()
				mawBuffApply()
			end)
		else
			t.Handled=true
			mawBuffCast(t.Player, t.PlayerIndex, t.SpellId)
		end
	end
end

function getBuffCost(pl, spellId)
	local cost=0
	local percentageDecrease=0
	if buffSpell[spellId] then
		local id=pl:GetIndex()
		local s,m=SplitSkill(Skillz.get(pl,52))
		local div=spScaling[pl.Class]+m/2
		if vars.legendaries and vars.legendaries[id] and table.find(vars.legendaries[id], 32) then
			div=hpScalings[pl.Class]+m/2
		end
		percentageDecrease=(buffSpell[spellId].Cost/div)*0.01
		for i=0, Party.High do
			if id==Party[i]:GetIndex() and vars.maxManaPool[i] then
				if vars.legendaries and vars.legendaries[id] and table.find(vars.legendaries[id], 32) then
					cost=vars.maxHPPool[i]*percentageDecrease
				else
					cost=vars.maxManaPool[i]*percentageDecrease
				end
			end
		end
	elseif utilitySpell[spellId] then
		cost=round(utilitySpell[spellId].Cost)
	end
	return cost, percentageDecrease
end

--maw manual buff cast
function mawBuffCast(pl, index, spellId)
	if vars.mawbuff[spellId]~=index then --cast buff
		local id=-1
		for i=0, Party.High do
			if Party[i]:GetIndex()==index then
				id=i
			end
		end
		if id==-1 then return end

		local pl=Party[id]
		if not vars.maxManaPool then
			vars.maxManaPool={}
			vars.currentManaPool={}
			vars.maxHPPool={}
			vars.currentHPPool={}
			for i=0,Party.High do
				local sp=Party[i]:GetFullSP()
				vars.maxManaPool[i]=sp
				vars.currentManaPool[i]=sp
				local hp=Party[i]:GetFullHP()
				vars.maxHPPool[i]=hp
				vars.currentHPPool[i]=hp
			end
		end

		local sound
		if buffSpell[spellId] then
			sound=buffSpell[spellId].Sound
		elseif utilitySpell[spellId] then
			sound=utilitySpell[spellId].Sound
		end

		local cost=getBuffCost(pl, spellId)

		--focused Ascension: Immolation still reserves its usual share, but only if its
		--focused cast cost would fit in the caster's maximum mana
		if spellId==const.Spells.Immolation and isAscensionFocused(pl) then
			local s, m=SplitSkill(pl:GetSkill(const.Skills.Learning))
			local _, fireM=SplitSkill(pl:GetSkill(const.Skills.Fire))
			local base=spellPowers[spellId].cost[math.max(fireM, 1)]
			local castCost=math.ceil(MawCore.Formulas.focusMana(base, s, m)*getPersonalityManaCostReduction(pl))
			if castCost>pl:GetFullSP() then
				Game.ShowStatusText(string.format("Immolation would cost %s mana, more than your maximum", castCost))
				return
			end
		end

		if vars.legendaries and vars.legendaries[index] and table.find(vars.legendaries[index], 32) then --reserve HP instead
			if vars.currentHPPool[id]<cost and not Game:GetCurrentHouse() then
				Game.ShowStatusText("Not enough Hit Points")
				return
			end
		elseif vars.currentManaPool[id]<cost and not Game:GetCurrentHouse() then
			Game.ShowStatusText("Not enough Mana")
			return
		end

		vars.mawbuff[spellId]=index
		-- clear override OFF si on rebuff
		vars._maw_local_off[spellId] = nil

		for i=0, Party.High do
			mem.call(0x4A6FCE, 1, mem.call(0x42D747, 1, mem.u4[0x75CE00]), spellId, i)
		end
		evt.PlaySound(sound)
		local delay=getSpellDelay(pl,spellId)
		if not delay or Game:GetCurrentHouse() then --donation en Temple
			vars.mawbuff[spellId]="Temple"
		else
			pl:SetRecoveryDelay(delay)
		end

		RunNextTick(function()
			mawBuffApply()
		end)
	else
		-- === DEBUFF local : pose un override OFF de 90s pour ignorer les retours distants
		vars.mawbuff[spellId]=false
		vars._maw_local_off[spellId] = Game.Time + const.Minute + const.Second*30

		RunNextTick(function()
			mawBuffApply()
			Game.ShowStatusText("Buff Disabled")
		end)
	end
end

function mawBuffApply()
	if vars.MAWSETTINGS and vars.MAWSETTINGS.buffRework=="OFF" then return end
	-- reset party buffs de base
	for i=1, #mawPartyBuffList do
		local id=mawPartyBuffList[i]
		Party.SpellBuffs[id].ExpireTime=0
		if not table.find(mawPartyBuffIgnore, id) then
			Party.SpellBuffs[id].Power=0
			Party.SpellBuffs[id].Skill=0
		end
	end
	local s, m=getBuffSkill(1)
	Party.SpellBuffs[16].Power=m+1

	-- reset single buffs de base (sauf exceptions)
	for j=0, Party.High do
		local pl=Party[j]
		for k=1,#mawSingleBuffList do
			local id=mawSingleBuffList[k]
			if vars.buffToIgnore and vars.buffToIgnore[j] and vars.buffToIgnore[j][id] and vars.buffToIgnore[j][id]>Game.Time then
				pl.SpellBuffs[id].ExpireTime=vars.buffToIgnore[j][id]
			else
				pl.SpellBuffs[id].ExpireTime=0
			end
		end
	end

	for i=1, #buffSpellList do
		local buff=buffSpellList[i]
		if vars.mawbuff[buff] then
			-- si override OFF actif, on n’applique pas
			if vars._maw_local_off[buff] and Game.Time < vars._maw_local_off[buff] then
				goto skip_apply_this_buff
			end

			-- déterminer expiration cible
			local isSpecial = (type(vars.mawbuff[buff])=="string")
			local expireTarget = Game.Time + const.Week

			local pl=GetPlayerFromIndex(vars.mawbuff[buff])
			if (pl and pl:IsConscious()) or isSpecial or type(vars.mawbuff[buff])=="table" then
				if buff==75 then
					Party.SpellBuffs[13].Power=50
					Party.SpellBuffs[13].Skill=4
				end
				if buff==85 then
					for i2=1, #buffSpell[buff].MultiBuff do
						local buffId=buffSpell[buff].MultiBuff[i2]
						Party.SpellBuffs[buffId].ExpireTime=math.max(Party.SpellBuffs[buffId].ExpireTime, expireTarget)
					end
				elseif buff==86 then
					for i2=1, #buffSpell[buff].MultiBuff do
						local buffId=buffSpell[buff].MultiBuff[i2]
						Party.SpellBuffs[buffId].ExpireTime=math.max(Party.SpellBuffs[buffId].ExpireTime, expireTarget)
					end
					local buffId=buffSpell[buff].SingleBuff
					for j2=0, Party.High do
						Party[j2].SpellBuffs[buffId].ExpireTime=math.max(Party[j2].SpellBuffs[buffId].ExpireTime, expireTarget)
					end
				elseif buffSpell[buff] and buffSpell[buff].PartyBuff then
					local buffId=buffSpell[buff].PartyBuff
					Party.SpellBuffs[buffId].ExpireTime=math.max(Party.SpellBuffs[buffId].ExpireTime, expireTarget)
					if buffId==8 then
						Party.SpellBuffs[buffId].ExpireTime=math.max(Party.SpellBuffs[buffId].ExpireTime, expireTarget)
					end
				elseif buffSpell[buff] and buffSpell[buff].SingleBuff then
					local buffId=buffSpell[buff].SingleBuff
					for j2=0, Party.High do
						Party[j2].SpellBuffs[buffId].ExpireTime=math.max(Party[j2].SpellBuffs[buffId].ExpireTime, expireTarget)
					end
				elseif utilitySpell[buff] and utilitySpell[buff].PartyBuff then
					local buffId=utilitySpell[buff].PartyBuff
					if type(vars.mawbuff[buff])=="string" then
						Party.SpellBuffs[buffId].Caster=1
					elseif type(vars.mawbuff[buff])=="number" then
						Party.SpellBuffs[buffId].Caster=vars.mawbuff[buff]+1
					else
						Party.SpellBuffs[buffId].Caster=1
					end
					Party.SpellBuffs[buffId].Bits=1
					Party.SpellBuffs[buffId].ExpireTime=math.max(Party.SpellBuffs[buffId].ExpireTime, expireTarget)
				end
			end
			if vars.mawbuff[8] then
				if type(vars.mawbuff[8])=="string" then
					Party.SpellBuffs[10].Caster=1
				else
					Party.SpellBuffs[10].Caster=vars.mawbuff[8]+1
				end
			end
		end
		::skip_apply_this_buff::
	end

	--vampire night preservation
	for k=0, Party.High do
		local pl=Party[k]
		local race=Game.CharacterPortraits[pl.Face].Race
		if race==const.Race.Vampire then
			local hour=Game.Time%const.Day/const.Hour
			if (hour>21 or hour<5 or  Map.IndoorOrOutdoor==1) and Map.Name~="7d25.blv" then
				pl.SpellBuffs[const.PlayerBuff.Preservation].ExpireTime=math.max(Game.Time+const.Minute*5, pl.SpellBuffs[const.PlayerBuff.Preservation].ExpireTime)
			end
		end
	end
	if Party.High==0 then
		Party.SpellBuffs[19].ExpireTime=math.max(Game.Time+const.Hour, Party.SpellBuffs[19].ExpireTime)
		Party.SpellBuffs[19].Power=math.max(10,Party.SpellBuffs[19].Power)
		Party.SpellBuffs[19].Skill=math.max(2,Party.SpellBuffs[19].Skill)
		Party.SpellBuffs[16].ExpireTime=math.max(Game.Time+const.Hour, Party.SpellBuffs[16].ExpireTime)
		Party.SpellBuffs[16].Power=math.max(3,Party.SpellBuffs[16].Power)
		Party.SpellBuffs[16].Skill=math.max(1,Party.SpellBuffs[16].Skill)
	end

	for i=1,#vars.NPCFollowers do
		if Game.NPC[vars.NPCFollowers[i]].Profession==38 then
			Party.SpellBuffs[19].ExpireTime=math.max(Game.Time+const.Hour, Party.SpellBuffs[19].ExpireTime)
			Party.SpellBuffs[19].Power=math.max(10,Party.SpellBuffs[19].Power)
			Party.SpellBuffs[19].Skill=math.max(2,Party.SpellBuffs[19].Skill)
		end
	end

	--magic potion fix
	if vars.magicResistancePotionExpire and vars.magicResistancePotionExpire>Game.Time then
		Party.SpellBuffs[13].ExpireTime=vars.magicResistancePotionExpire
		Party.SpellBuffs[13].Power=4
		Party.SpellBuffs[13].Skill=10
	end

	--shadow bosses
	if mapvars.bossData then
		for index, bossInfo in pairs(mapvars.bossData) do
			if bossInfo.Skills == "Shadow" or bossInfo.Skills == "Omnipotent" then
				local mon = Map.Monsters[index]
				if mon then
					local distance = getDistance(mon.X, mon.Y, mon.Z)
					if distance < 2000 and mon.HP > 0 and mon.AIState ~= 19 then
						Party.SpellBuffs[const.PartyBuff.WizardEye].ExpireTime = 0
					end
				end
			end
		end
	end
	mawRefresh("all")
	buffManaLock()
end

function buffManaLock()
	if vars.MAWSETTINGS and vars.MAWSETTINGS.buffRework=="OFF" then return end
	vars.maxManaPool={}
	vars.currentManaPool={}
	vars.maxHPPool={}
	vars.currentHPPool={}
	local partyIndexes={}
	for i=0,Party.High do
		local id=Party[i]:GetIndex()
		partyIndexes[id]=i
		local sp=Party[i]:GetFullSP()
		vars.maxManaPool[i]=sp
		vars.currentManaPool[i]=sp
		local hp=Party[i]:GetFullHP()
		vars.maxHPPool[i]=hp
		vars.currentHPPool[i]=hp
	end
	for i=1, #buffSpellList do
		local spell=buffSpellList[i]
		if vars.mawbuff[spell] then
			local index=vars.mawbuff[spell]
			local id=partyIndexes[index]
			if id then
				local pl=Party[id]
				local s,m=SplitSkill(Skillz.get(pl,52))
				if vars.legendaries and vars.legendaries[index] and table.find(vars.legendaries[index], 32) then
					if buffSpell[spell] then
						local div=hpScalings[pl.Class]+m/2
						local percentageDecrease=(buffSpell[spell].Cost/div)*0.01
						vars.currentHPPool[id]=vars.currentHPPool[id]-vars.maxHPPool[id]*percentageDecrease
					elseif utilitySpell[spell] then
						vars.currentHPPool[id]=vars.currentHPPool[id]-round(utilitySpell[spell].Cost*(1-m/10))
					end
				else
					if buffSpell[spell] then
						local div=spScaling[pl.Class]+m/2
						local percentageDecrease=(buffSpell[spell].Cost/div)*0.01
						vars.currentManaPool[id]=vars.currentManaPool[id]-vars.maxManaPool[id]*percentageDecrease
					elseif utilitySpell[spell] then
						vars.currentManaPool[id]=vars.currentManaPool[id]-round(utilitySpell[spell].Cost*(1-m/10))
					end
				end
			end
		end
	end
	for i=0, Party.High do
		if table.find(assassinClass,Party[i].Class) or table.find(dkClass,Party[i].Class) then
			vars.currentManaPool[i]=vars.maxManaPool[i]
			vars.currentHPPool[i]=vars.maxHPPool[i]
		end
		Party[i].SP = math.min(math.ceil(vars.currentManaPool[i]), Party[i].SP)
		Party[i].HP = math.min(math.ceil(vars.currentHPPool[i]), Party[i].HP)
	end
end

function GetPlayerFromIndex(index)
	for i=0,Party.High do
		local player=Party[i]
		if player:GetIndex()==index then
			return player
		end
	end
	return false
end

-- NOTE:
--  - si vars.mawbuff[spell] est un {s,m,l} (table), on retourne tel quel
--  - si c’est un "string" (Temple/Map.Name) on retourne une valeur >0 pour l’appliquer localement,
--    mais le MULTI côté client filtre ces spéciaux pour éviter la re-diffusion.
function getSpecialBuffSkill()
	return 7,3,40
end

local function getCasterBuffSkill(spell)
	local id=vars.mawbuff[spell]
	if type(id)=="table" then
		return id[1], id[2], id[3]
	end
	if type(id)=="string" then
		-- spécial (Temple/Scroll/Piédestal) : applique localement
		local s, m, level=getSpecialBuffSkill()
		if MAW_StrongerRemoteBuff then
			return MAW_StrongerRemoteBuff(spell, s, m, level)
		end
		return s, m, level
	end
	local player=GetPlayerFromIndex(id)
	if player and player:IsConscious() then
		local school=11+math.ceil(spell/11)
		local s,m=SplitSkill(player.Skills[school])
		if spell==83 or spell==85 or spell==86 then
			s=math.min(s,skillEffectCap.dayBuff)
		else
			s=math.min(s,skillEffectCap.buff)
		end
		return s, m, player.LevelBase
	else
		return 0,0,0
	end
end

POTION_BUFF_MASTERY=3

POTION_BUFF_MIN=0.75
POTION_BUFF_MAX=1.5
POTION_BUFF_FULL_POWER=200
POTION_BUFF_SKILL_SPAN=50
POTION_BUFF_SKILL_SPAN_WIDE=70
DAY_OF_PROTECTION_SKILL_PENALTY=1.4
local wideSpanBuffs={[83]=true, [85]=true}
POTION_LEVEL_PER_POWER=0.5

function GetPotionBuffFraction(power)
	local t=math.min(math.max(power or 0, 0), POTION_BUFF_FULL_POWER)/POTION_BUFF_FULL_POWER
	return POTION_BUFF_MIN+(POTION_BUFF_MAX-POTION_BUFF_MIN)*t
end

function GetPotionBuffSkill(power, spell)
	local span=wideSpanBuffs[spell] and POTION_BUFF_SKILL_SPAN_WIDE
		or POTION_BUFF_SKILL_SPAN
	return span*(GetPotionBuffFraction(power)-1)
end

function GetPotionBuffLevel(power)
	return (power or 0)*POTION_LEVEL_PER_POWER*GetPotionBuffFraction(power)
end

--per drinker: only the character who drank it benefits
function setPotionBuff(pl, spell, expireTime, power)
	vars.mawPotionBuff=vars.mawPotionBuff or {}
	local index=pl:GetIndex()
	vars.mawPotionBuff[index]=vars.mawPotionBuff[index] or {}
	vars.mawPotionBuff[index][spell]=expireTime
	vars.mawPotionBuffPower=vars.mawPotionBuffPower or {}
	vars.mawPotionBuffPower[index]=vars.mawPotionBuffPower[index] or {}
	vars.mawPotionBuffPower[index][spell]=power
end

function potionBuffActive(pl, spell)
	if not pl then
		return false
	end
	local list=vars.mawPotionBuff and vars.mawPotionBuff[pl:GetIndex()]
	return list~=nil and list[spell]~=nil and list[spell]>Game.Time
end

HOUR_OF_POWER_DIVISOR=1.5

function buffValueMult(spell, s, m, level)
	return GetBuffMultiplier(spell, s, m)
end

function buffValueFlat(spell, s, m, level)
	local bf=buffPower[spell]
	if not bf then
		return 0
	end
	return (bf.Base[m]+level/4)*(1+bf.Scaling[m]/100*s)
end

function bestBuffSource(spell, pl, valueOf)
	local s, m, level=getBuffSkill(spell, pl)
	local s2, m2, level2=getBuffSkill(86)
	if s2>0 then
		s2=s2/HOUR_OF_POWER_DIVISOR
		if valueOf(spell, s2, m2, level2)>valueOf(spell, s, m, level) then
			return s2, m2, level2
		end
	end
	return s, m, level
end

--the power this drinker's potion was brewed at; a missing entry reads as 0
function potionBuffPower(pl, spell)
	local list=vars.mawPotionBuffPower and vars.mawPotionBuffPower[pl:GetIndex()]
	return (list and list[spell]) or 0
end

FLAT_BUFF_LEVEL_DIVISOR=4
local flatBuffs={[3]=true, [14]=true, [25]=true, [36]=true, [38]=true,
	[46]=true, [58]=true, [69]=true, [85]=true}

local function buffStrength(spell, s, m, level)
	local bf=buffPower[spell]
	if not bf then
		return s
	end
	local strength=(bf.Base[m] or 0)+(bf.Scaling[m] or 0)*s/10
	if flatBuffs[spell] then
		strength=strength+level/FLAT_BUFF_LEVEL_DIVISOR
	end
	return strength
end

function getBuffSkill(spell, pl)
	local s, m, level=getCasterBuffSkill(spell)
	if potionBuffActive(pl, spell) then
		local power=potionBuffPower(pl, spell)
		local ps, plevel=GetPotionBuffSkill(power, spell), GetPotionBuffLevel(power)
		if buffStrength(spell, ps, POTION_BUFF_MASTERY, plevel)
				> buffStrength(spell, s, m, level) then
			return ps, POTION_BUFF_MASTERY, plevel
		end
	end
	return s, m, level
end

	
	--code to make buff work is elsewhere

--tooltips
function buffReworkNames()
	if vars.MAWSETTINGS.buffRework=="ON" then
		Game.SpellsTxt[28].Name = "Empower Magic"
		Game.SpellsTxt[56].Name = "Meditation"
		Game.SpellsTxt[91].Name="Vampiric Aura"
	end
end

local buffText={
	--fire resistance
	[3]=function()
		local id=3
		local sp=Game.SpellsTxt[id]
		local bf=buffPower[id]
		sp.Description = string.format("Reserve a percentage of your mana to enhance your party's Fire Resistance by %s (plus 1 for every 4 caster levels, increased by %s%% per skill level, up to double bonus) and Intellect by 10%% of the total stat, plus 1%% every 5 skill levels, up to 20%%.\nThis effect remains active until deactivated or lose consciousness.", bf.Base[1], bf.Scaling[1])
	end,
	--fire aura
	[4]=function()
		local id=4
		local sp=Game.SpellsTxt[id]
		local bf=buffPower[id]
		sp.Description = string.format("Causes your party weapons to burn with a magical fire, giving the weapons fire enchant, on top of any other enchants")
	end,
	--air resistance
	[14]=function()
		local id=14
		local sp=Game.SpellsTxt[id]
		local bf=buffPower[id]
		sp.Description = string.format("Reserve a percentage of your mana to enhance your party's Air Resistance by %s (plus 1 for every 4 caster levels, increased by %s%% per skill level, up to double bonus) and Speed by 10%% of the total stat, plus 1%% every 5 skill levels, up to 20%%.\nThis effect remains active until deactivated or lose consciousness.", bf.Base[1], bf.Scaling[1])
	end,
	--water resistance
	[25]=function()
		local id=25
		local sp=Game.SpellsTxt[id]
		local bf=buffPower[id]
		sp.Description = string.format("Reserve a percentage of your mana to enhance your party's Water Resistance by %s (plus 1 for every 4 caster levels, increased by %s%% per skill level, up to double bonus) and Luck by 10%% of the total stat, plus 1%% every 5 skill levels, up to 20%%.\nThis effect remains active until deactivated or lose consciousness.", bf.Base[1], bf.Scaling[1])
	end,
	--earth res
	[36]=function()
		local id=36
		local sp=Game.SpellsTxt[id]
		local bf=buffPower[id]
		sp.Description = string.format("Reserve a percentage of your mana to enhance your party's Earth Resistance by %s (plus 1 for every 4 caster levels, increased by %s%% per skill level, up to double bonus) and Endurance by 10%% of the total stat, plus 1%% every 5 skill levels, up to 20%%.\nThis effect remains active until deactivated or lose consciousness.", bf.Base[1], bf.Scaling[1])
	end,
	--mind res
	[58]=function()
		local id=58
		local sp=Game.SpellsTxt[id]
		local bf=buffPower[id]
		sp.Description = string.format("Reserve a percentage of your mana to enhance your party's Mind Resistance by %s (plus 1 for every 4 caster levels, increased by %s%% per skill level, up to double bonus) and Personality by 10%% of the total stat, plus 1%% every 5 skill levels, up to 20%%.\nThis effect remains active until deactivated or lose consciousness.", bf.Base[1], bf.Scaling[1])
	end,
	--body res
	[69]=function()
		local id=69
		local sp=Game.SpellsTxt[id]
		local bf=buffPower[id]
		sp.Description = string.format("Reserve a percentage of your mana to enhance your party's Body Resistance by %s (plus 1 for every 4 caster levels, increased by %s%% per skill level, up to double bonus) and Might by 10%% of the total stat, plus 1%% every 5 skill levels, up to 20%%.\nThis effect remains active until deactivated or lose consciousness.", bf.Base[1], bf.Scaling[1])
	end,
	--Bless
	[46]=function()
		local id=46
		local sp=Game.SpellsTxt[id]
		local bf=buffPower[id]
		sp.Description = string.format("Reserve a percentage of your mana to enhance your party's Attack by a flat %s plus 1 for every 2 caster levels, increased by %s%% per skill level, up to double bonus, and Accuracy by 10%% of the total stat, plus 1%% every 5 skill levels, up to 20%%.\nThis effect remains active until deactivated or lose consciousness.", bf.Base[1], bf.Scaling[1])
	end,
	--Haste
	[5]=function()
		local id=5
		local sp=Game.SpellsTxt[id]
		local bf=buffPower[id]
		sp.Description = string.format("Reserve a percentage of your mana to increase your party Recovery speed by %s%% plus %s%% per Skill Level, up to double bonus.\nThis effect remains active until deactivated or lose consciousness.", bf.Base[1],bf.Scaling[1]/10)
	end,
	--Shield
	[17]=function()
		local id=17
		local sp=Game.SpellsTxt[id]
		local bf=buffPower[id]
		sp.Description = string.format("Reserve a percentage of your mana to reduce any incoming magic damage to your party by %s%% plus %s%% per Skill Level, up to double bonus.\nThis effect remains active until deactivated or lose consciousness.", bf.Base[1],bf.Scaling[1]/10)
	end,
	--Stoneskin
	[38]=function()
		local id=38
		local sp=Game.SpellsTxt[id]
		local bf=buffPower[id]
		sp.Description = string.format("Reserve a percentage of your mana to enhance your party's Armor Class by %s.\nYou get an additional 1 point for every 2 caster levels, increased by %s%% per skill level, up to double bonus.\nThis effect remains active until deactivated or lose consciousness.", bf.Base[1],bf.Scaling[1])
	end,
	--Empower Magic
	[28]=function()
		local id=28
		local sp=Game.SpellsTxt[id]
		local bf=buffPower[id]
		sp.Description = string.format("Reserve a percentage of your mana to increase spell damage of your party by %s%% plus %s%% per Skill Level, up to double bonus.\nThis effect remains active until deactivated or lose consciousness.", bf.Base[1],bf.Scaling[1]/10)
	end,
	--fate
	[47]=function()
		local id=47
		local sp=Game.SpellsTxt[id]
		local bf=buffPower[id]
		sp.Description = string.format("Reserve a percentage of your mana to increase critical chance of your party by %s%% plus %s%% per Skill Level, up to double bonus.\nThis effect remains active until deactivated or lose consciousness.", bf.Base[1],bf.Scaling[1]/10)
	end,
	--heroism
	[51]=function()
		local id=51
		local sp=Game.SpellsTxt[id]
		local bf=buffPower[id]
		sp.Description = string.format("Reserve a percentage of your mana to increase your party melee damage by %s%% plus %s%% per Skill Level, up to double bonus.\nThis effect remains active until deactivated or lose consciousness.", bf.Base[1],bf.Scaling[1]/10)
	end,
	--meditation
	[56]=function()
		local id=56
		local sp=Game.SpellsTxt[id]
		local bf=buffPower[id]
		sp.Description = string.format("Reserve a percentage of your mana to increase your party mana regen.\nRegen depends on the mana pool, caster level and it's increased by %s%% per skill point, up to double bonus.\nThis effect remains active until deactivated or lose consciousness.", bf.Scaling[1])
	end,
	--regeneration
	[71]=function()
		local id=71
		local sp=Game.SpellsTxt[id]
		local bf=buffPower[id]
		sp.Description = string.format("Reserve a percentage of your mana to increase your party health regen.\nRegen depends on the health pool, caster level and it's increased by %s%% per skill point, up to double bonus.\nThis effect remains active until deactivated or lose consciousness.", bf.Scaling[1])
	end,
	--Hammerhands
	[73]=function()
		local id=73
		local sp=Game.SpellsTxt[id]
		local bf=buffPower[id]
		sp.Description = string.format("Reserve a percentage of your mana to increase your party unarmed damage by %s%% plus %s%% per Skill Level, up to double bonus.\nStaves with GM skill and Unarmed is considered as unarmed as well.\nThis effect remains active until deactivated or lose consciousness.", bf.Base[1],bf.Scaling[1]/10)
	end,
	--day of the gods
	[83]=function()
		local id=83
		local sp=Game.SpellsTxt[id]
		local bf=buffPower[id]
		sp.Description = string.format("Reserve a percentage of your mana to increase all seven stats on all your characters by 10%% of the total stat, plus 1%% every 7 Light skill levels, up to 20%%.\nThis effect remains active until deactivated or lose consciousness.")
	end,
	--day of protection
	[85]=function()
		local id=85
		local sp=Game.SpellsTxt[id]
		local bf=buffPower[id]
		sp.Description = string.format("Reserve a percentage of your mana to enhance all of your party's Resistances by %s.\nWhile the base effects remain consistent, each additional 3 levels in Light Magic will enhance the effects equivalently to only 2 levels.\nThis effect remains active until deactivated or lose consciousness.", bf.Base[1], bf.Scaling[1])
	end,
	--hour of power
	[86]=function()
		local id=86
		local sp=Game.SpellsTxt[id]
		local bf=buffPower[id]
		sp.Description = string.format("Reserve a percentage of your mana to simultaneously casts Haste, Shield, Stone Skin, and Fate on all your characters.\nWhile the base effects remain consistent, each additional 3 levels in Light Magic will enhance the effects equivalently to only 2 levels.\nThis effect remains active until deactivated or lose consciousness.")
	end,
	--preservation
	[50]=function()
		local id=50
		local sp=Game.SpellsTxt[id]
		local bf=buffPower[id]
		sp.Description = string.format("Reserve a percentage of your mana to  tightly binds the soul to the body. This will delay death due to massive hit point loss, but will not stop a character from going unconscious. If a preserved character's hit points are too low when the spell wears off, he or she will die.\nThis effect remains active until deactivated or lose consciousness.")
	end,
	--Protection from magic
	[75]=function()
		local id=75
		local sp=Game.SpellsTxt[id]
		local bf=buffPower[id]
		sp.Description = string.format("Reserve a percentage of your mana to affect the entire party at once, granting immunity to certain spells and monster abilities that cause debilitation conditions.  These are:  Poison, Disease, Stone, Paralyze, Weak, Death and Eradicated.\nThis effect remains active until deactivated or lose consciousness.")
	end,
	--pain reflection
	[95]=function()
		local id=95
		local sp=Game.SpellsTxt[id]
		local bf=buffPower[id]
		sp.Description = string.format("Reserve a percentage of your mana.\nWhen a monster hits a character with Pain Reflection active, the monster takes damage equal to what it inflicted on the character.")
	end,
	--vampiric aura
	[91]=function()
		local id=91
		local sp=Game.SpellsTxt[id]
		local bf=buffPower[id]
		sp.Description = "Enchants party weapons with the Vampiric ability.  Damage inflicted on monsters will be given to the weapon's wielder as extra hit points, up to his or her normal hit point maximum."
	end,
	--Torch
	[1]=function()
		local id=1
		local sp=Game.SpellsTxt[id]
		local bf=buffPower[id]
		sp.Description = string.format("Reserve a flat amount of mana to increase the radius of light surrounding your party in the dark.\nThis effect remains active until deactivated or lose consciousness.")
	end,
	--wizard eye
	[12]=function()
		local id=12
		local sp=Game.SpellsTxt[id]
		local bf=buffPower[id]
		sp.Description = string.format("Reserve a flat amount of mana to show the locations of monsters and other points of interest while outdoors in the minimap.\nThis effect remains active until deactivated or lose consciousness.")
	end,
	--[[Invisibility
		local id=19
		local sp=Game.SpellsTxt[id]
		local bf=buffPower[id]
		sp.Description = string.format("Reserve a flat amount of mana\nInvisibility works on the minds of nearby creatures, making them unable to notice the party unless spoken to or attacked.  Any attack you make, regardless of whether or not it hits or misses, will break this spell. This spell can't be cast while hostile monsters are nearby.\nThis effect remains active until deactivated, attacking or lose consciousness. While active and no monster is in the nearbies, it gets casted automatically.")
	]]
	--Fly
	[21]=function()
		local id=21
		local sp=Game.SpellsTxt[id]
		local bf=buffPower[id]
		sp.Description = string.format("Reserve a flat amount of mana to grants the power of flight to your characters!  Only works outdoors, but it is very useful.  Fly will drain one spell point every five minutes it is in use (i.e. when you aren't touching the ground).\nThis effect remains active until deactivated or lose consciousness.")
	end,
	--Water walk
	[27]=function()
		local id=27
		local sp=Game.SpellsTxt[id]
		local bf=buffPower[id]
		sp.Description = string.format("Reserve a flat amount of mana\nOnly useful outdoors, Water Walk lets your characters walk along the surface of water without sinking.\nThis effect remains active until deactivated or lose consciousness.")
	end,
}

function adjustSpellTooltips(only)
	if vars.MAWSETTINGS.buffRework=="ON" then
		if not only then
			--the school part-5 descs set in the OFF branch stick for the whole
			--session (engine pointers); put the engine text back
			for _,sk in ipairs{const.Skills.Fire,const.Skills.Air,const.Skills.Water,
					const.Skills.Earth,const.Skills.Spirit,const.Skills.Mind,const.Skills.Body} do
				Skillz.restoreDesc(sk,5)
			end
		end
		for id, text in pairs(onlyMap(buffText, only)) do
			text()
		end
		if not only then
			buffReworkNames()
		end
	else
		for i=1,#buffSpellList do
			local id=buffSpellList[i]
			if not only or id==only then
				Game.SpellsTxt[id].Description=storeBaseText[id]
			end
		end
		
		if not only then
			--passive spell buffs
			Skillz.setDesc(const.Skills.Fire,5,"Grants 3 Intellect to all party per skill point")
			Skillz.setDesc(const.Skills.Air,5,"Grants 3 Speed to all party per skill point")
			Skillz.setDesc(const.Skills.Water,5,"Grants 3 Luck to all party per skill point")
			Skillz.setDesc(const.Skills.Earth,5,"Grants 3 Endurance to all party per skill point")
			Skillz.setDesc(const.Skills.Spirit,5,"Grants 3 Accuracy to all party per skill point")
			Skillz.setDesc(const.Skills.Mind,5,"Grants 3 Personality to all party per skill point")
			Skillz.setDesc(const.Skills.Body,5,"Grants 3 Might to all party per skill point")
		end
	end
end

--store older Tooltips, need to be after any tooltip change
function events.GameInitialized2()
	adjustSpellTooltips()
	oldSpellTooltips={}
	for i=1,132 do
		oldSpellTooltips[i]=Game.SpellsTxt[i].Description
	end
end

function events.PlayerCastSpell(t)
	if t.SpellId==const.Spells.SummonWisp then
		local nMon=Map.Monsters.High
		local s,m=SplitSkill(t.Player:GetSkill(const.Skills.Light))
		local maxSpawns=m*2-3
		RunNextTick(function()
			if nMon==Map.Monsters.High then
				local currentSummoned=0
				for i=0, Map.Monsters.High do
					local mon=Map.Monsters[i]
					if mon.Id==99 and mon.HP>0 and mon.Ally==9999 then
						currentSummoned=currentSummoned+1
					end
				end
				if currentSummoned<maxSpawns then
					pseudoSpawnpoint{monster = 97,  x = Party.X, y = Party.Y, z = Party.Z, count = 1, powerChances = {0, 0, 100}, radius = 256, group = 9999,transform = function(mon) mon.ShowOnMap = true mon.Hostile = false mon.Velocity=350 mon.Ally=9999 end}
				end
			end
		end)
	end
end

--The share of a character's mana pool the buffs are holding, 0..1, by party
--slot. Only meaningful under the buff rework, which is what owns
--vars.currentManaPool.
function getReservedManaShare(slot)
	if vars.MAWSETTINGS.buffRework~="ON" or not vars.currentManaPool then
		return 0
	end
	local pool=vars.currentManaPool[slot]
	if type(pool)~="number" or slot<0 or slot>Party.High then
		return 0
	end
	local fullSP=Party[slot]:GetFullSP()
	if fullSP<=0 then
		return 0
	end
	return math.min(math.max(1-pool/fullSP, 0), 1)
end

function getMeditationRegen(slot, extraSkill)
	if slot<0 or slot>Party.High then
		return 0, 0
	end
	local pl=Party[slot]
	local s,m=SplitSkill(pl:GetSkill(const.Skills.Meditation))
	s=s+(extraSkill or 0)
	local id=pl:GetIndex()
	local legendary20=vars.legendaries and vars.legendaries[id]
		and table.find(vars.legendaries[id], 20) and true or false
	return MawCore.Formulas.meditationRegenPerSec(pl:GetFullSP(), s, m,
		getReservedManaShare(slot), legendary20)
end

function getMaxMana(pl)
	if vars.MAWSETTINGS.buffRework=="ON" and vars.currentManaPool then
		local index=pl:GetIndex()
		for i=0, Party.High do
			local p=Party[i]
			if p:GetIndex()==index then
				if vars.currentManaPool[i] then
					return vars.currentManaPool[i]
				else
					local sp=pl:GetFullSP()
					return sp
				end
			end
		end
	else
		local sp=pl:GetFullSP()
		return sp
	end	
end


--set reference coord and desired range
function getClosestMonsterInRange(mon,range)
	local X,Y,Z=mon.X,mon.Y,mon.Z
	local closestMonster = nil
	local closestDistance = math.huge
	local ignoreList={mon:GetIndex()}
	if Multiplayer and Multiplayer.in_game then
		local playerList=Multiplayer.client_monsters()
		for key,value in pairs(playerList) do
			table.insert(ignoreList, value)
		end
	end
	for i=0,Map.Monsters.high do
		distance=range+1
		local X2, Y2, Z2 = XYZ(Map.Monsters[i])
		if Map.Monsters[i].HP>0 then
			distance=((X-X2)^2+(Y-Y2)^2+(Z-Z2)^2)^0.5
		end
		if distance <= range and distance < closestDistance then
			if not table.find(ignoreList,i) then
				closestMonster = i
				closestDistance = distance
			end
		end
	end
	--will return as monster index
	return closestMonster
end

function events.KeyDown(t)
	if Game.CurrentScreen==8 and t.Key==const.Keys.TAB then
		local id=Game.CurrentPlayer
		if id<0 or id>Party.High then return end
		local pl=Party[id]
		local tabs={}
		for i=12,23 do
			if pl.Skills[i]>0 then
				table.insert(tabs,i-12)
			end
		end
        local firstTab=next(tabs)
        --if no spells known, do nothing
        if firstTab==nil then return end
		local currentTab=pl.SpellBookPage
        local currentIndexTab=table.find(tabs, currentTab)
        --check if spell page is already selected on valid page, set as first available page if not
        if currentIndexTab==nil then currentIndexTab=firstTab end
		local book=tabs[currentIndexTab+1]
		if not table.find(tabs,book) then
			book=tabs[1]
		end
		DoGameAction(87,book,0)
	end
end

--[[
local invisBooks={418, 1220, 1924}
local starburstBooks={421, 1223, 1927}

local booksPic={"sbair3","sbair3","sbair3"}
local booksPicGM={"sbair4","sbair4","sbair4"}
if disableSpellBookRework then
	booksPic={"item210","7item192","book4"}
    booksPicGM={"item209","7item193","book5"}
end

function events.LoadMap()
	if vars.insanityMode then
		for i=1,3 do
			Game.ItemsTxt[invisBooks[i] ].Picture=booksPicGM[i]
			Game.ItemsTxt[starburstBooks[i] ].Picture=booksPic[i]
		end
		Game.SpellsTxt[19].Master="n/a"
		Game.SpellsTxt[22].Master="This spell is as good as it will ever get!"
	else
		for i=1,3 do
			Game.ItemsTxt[invisBooks[i] ].Picture=booksPic[i]
			Game.ItemsTxt[starburstBooks[i] ].Picture=booksPicGM[i]
			Game.SpellsTxt[19].Master="Duration 15+1.5 minutes per point of skill"
			Game.SpellsTxt[22].Master="n/a"
		end
	end
end
]]
--[[
function events.CanLearnSpell(t)
	if vars.insanityMode then
		if t.Spell==const.Spells.Invisibility then
			t.NeedMastery = 4
		elseif t.Spell==const.Spells.Starburst then
			t.NeedMastery = 3
		end
	end
end
]]


function events.GameInitialized2()
	baseSchoolsTxtAssassin={}
	for i=1,5 do
		baseSchoolsTxtAssassin[i]={[12]=Skillz.getDesc(12,i), [13]=Skillz.getDesc(13,i), [14]=Skillz.getDesc(14,i), [15]=Skillz.getDesc(15,i)}
	end

	spellDesc2={}
	for key, value in pairs(assassinSpellList) do
		for i=1,#assassinSpellList[key] do
			local spellID=assassinSpellList[key][i]
			spellDesc2[spellID]={}
			spellDesc2[spellID]["Name"]=Game.SpellsTxt[value[i]].Name
			spellDesc2[spellID]["Description"]=Game.SpellsTxt[value[i]].Description
			spellDesc2[spellID]["Normal"]=Game.SpellsTxt[value[i]].Normal
			spellDesc2[spellID]["Expert"]=Game.SpellsTxt[value[i]].Expert
			spellDesc2[spellID]["Master"]=Game.SpellsTxt[value[i]].Master
			spellDesc2[spellID]["GM"]=Game.SpellsTxt[value[i]].GM
		end
	end

	
	function events.CalcStatBonusByItems(t)
		if t.Stat==const.Stats.SpellPoints and table.find(assassinClass, t.Player.Class) then
			local pl=t.Player
			local s,m=SplitSkill(pl:GetSkill(const.Skills.Earth))
			t.Result=m*10
		end
	end	
end

local bookStart={400,1202,1902}
local names={"fire","air","water","earth","spirit","mind","body","light","dark"}
function events.GameInitialized2()
	if disableSpellBookRework then return end
	local txt=Game.ItemsTxt
	for i=1, 9 do
		txt[970+i].NotIdentifiedName="Book"
		
		local increaser=(i-1)*11
		local mm6increaser=(i-1)*13
		local name="sb" .. names[i]
		for j=0,10 do
			local m=1
			if j>=10 then
				m=4
			elseif j>6 then
				m=3
			elseif j>3 then
				m=2
			end
			txt[bookStart[1]+j+increaser].Picture=name .. m
			txt[bookStart[2]+j+increaser].Picture=name .. m
			if j==5 then
				txt[bookStart[3]+j+mm6increaser+2].Picture=name .. 2
				txt[bookStart[3]+j+mm6increaser+1].Picture=name .. 2
				txt[bookStart[3]+j+mm6increaser].Picture=name .. 1
				txt[bookStart[3]+j+mm6increaser-1].Picture=name .. 1
			elseif j>5 then
				txt[bookStart[3]+j+2+mm6increaser].Picture=name .. m
			else
				txt[bookStart[3]+j+mm6increaser].Picture=name .. m
			end
		end
	end
	
	--unidentified books
	txt[971].Picture="sbfireu"
	txt[972].Picture="sbairu"
	txt[973].Picture="sbwateru"
	txt[974].Picture="sbearthu"
	txt[975].Picture="sbspiritu"
	txt[976].Picture="sbmindu"
	txt[977].Picture="sbbodyu"
	txt[978].Picture="sblightu"
	txt[979].Picture="sbdarku"
	txt[971].Name="Fire Magic Book"
	txt[972].Name="Air Magic Book"
	txt[973].Name="Water Magic Book"
	txt[974].Name="Earth Magic Book"
	txt[975].Name="Spirit Magic Book"
	txt[976].Name="Mind Magic Book"
	txt[977].Name="Body Magic Book"
	txt[978].Name="Light Magic Book"
	txt[979].Name="Dark Magic Book"
	txt[971].Notes="A scorched grimoire that radiates gentle heat; a heat-seal brands the cover, and the pages grow too hot to hold unless you're versed in Fire."
	txt[972].Notes="Feather-light pages hum with static; a whirling air-sigil scatters the lines to the wind, settling only for one trained in Air."
	txt[973].Notes="Damp vellum where ink ripples like tides; a water-ward dissolves every character into droplets unless a Water adept calls them back."
	txt[974].Notes="Heavy as quarried rock, grit packed in the spine; a stone-seal weighs the script down, rising into legible relief for those attuned to Earth."
	txt[975].Notes="A calm glow lingers between the leaves; a spirit-binding sigil veils the prayers, and they fade to silence without skill in Spirit."
	txt[976].Notes="Margins of tight glyphs that reorder themselves; a thought-lock scrambles the text into riddles unless a Mind disciple aligns it."
	txt[977].Notes="Thick, herb-scented vellum warm to the pulse; a vigor-ward stiffens the pages, relaxing only for the steady hands of Body practitioners."
	txt[978].Notes="A pale radiance seeps through the cover; a sun-seal flares too bright to read, dimming into clarity for those trained in Light."
	txt[979].Notes="Ink like pooled night that drinks the torchglow; a shadow-ward devours the lines, revealing them only to readers skilled in Dark."
	
	for i=971, 979 do
		Game.ItemsTxt[i].SpriteIndex=78
	end

end

function events.ItemGenerated(t)
	if disableSpellBookRework then return end
	if Game.HouseScreen==2 or Game.HouseScreen==95 then return end
	local it=t.Item
	if (it.Number>=400 and it.Number<=498) then
		it.BonusStrength=it.Number
		local school=math.ceil((it.Number-399)/11)
		it.Number=970+school
	end
	if (it.Number>=1202 and it.Number<=1300) then
		it.BonusStrength=it.Number
		local school=math.ceil((it.Number-1201)/11)
		it.Number=970+school
	end
	if (it.Number>=1902 and it.Number<=2018) then
		it.BonusStrength=it.Number
		local school=math.ceil((it.Number-1901)/13)
		it.Number=970+school
	end
end

function events.CanCastTownPortal(t)
	if vars.madnessMode and (Party.EnemyDetectorYellow or Party.EnemyDetectorRed) then
		t.CanCast=false
		RunNextTick(function()
			Game.ShowStatusText("Madness is not a place for cowards")
		end)
	end
end

--target closest enemy if there are no monster in the mouse

function events.PlayerCastSpell(t)
	BeginGrabObjects()
	local targetSpell=t.SpellId
	if Mouse:GetTarget().Kind==3 then return end --monster in the mouse
	RunNextTick(function()
		local obj=GrabObjects()
		if not obj then 
			--debug.Message("No Object")
			return 
		end
		if obj.Spell~=targetSpell then 
			--debug.Message("Wrong Object")
			--debug.Message(dump(obj))
			return 
		end
		local MonList = Game.GetMonstersInSight()
		local closestEnemyDistance=math.huge
		local changeTarget=false
		local target=-1
		local ai=const.AIState
		local lim = Map.Monsters.High
		for i=1,#MonList do
			local tar=MonList[i]
			if tar<=lim then
				local mon=Map.Monsters[tar]
				if  mon.AIState~=ai.Dead and mon.AIState~=ai.Invisible and mon.AIState~=ai.Removed and mon.ShowAsHostile and mon.Hostile then 
					local distance=getDistanceToMonster(mon)
					if distance<closestEnemyDistance then
						changeTarget=true
						target=tar
						closestEnemyDistance=distance
					end
				end
			end
		end
		if changeTarget then
			obj.Target=3+target*8
		end
	end)
end


function events.MonsterAttacked(t)
	data=WhoHitMonster()
	if data.Spell==111 then
		data.Spell=200
		data.Object.Spell=200
	elseif data.Spell==99 then
		data.Spell=201
		data.Object.Spell=201
	end
end

--[[
ironman code
function events.PartyDies(t)
	t.Handled=true
	local gold=Party.Gold
	local continentId=TownPortalControls.MapOfContinent(Map.MapStatsIndex)
	RunNextTick(function()
		local lvl1=vars.MMLVL[1]
		local lvl2=vars.MMLVL[2]
		local lvl3=vars.MMLVL[3]
		local lvl4=vars.MMLVL[4]
		--local MapsToStart = {"out01.odm", "7out01.odm", "oute3.odm", "oute3.odm"}
		for i=0,Party.High do
			local pl=Party[i]
			for j=0,pl.Conditions.High do
				pl.Conditions[j]=0
			end
			pl.HP=GetMaxHP(pl)
			pl.SP=getMaxMana(pl)
		end
		--ForceStartNewGame(MapsToStart[continentId], true)
		ForceStartNewGame("oute3.odm", true)
		Party.Gold=gold
		vars.MMLVL[1]=lvl1
		vars.MMLVL[2]=lvl2
		vars.MMLVL[3]=lvl3
		vars.MMLVL[4]=lvl4
	end)
end

-- player's death
local i1, u1, u2, u4, r4, i4, mstr, mcopy, toptr = mem.i1, mem.u1, mem.u2, mem.u4, mem.r4, mem.i4, mem.string, mem.copy, mem.topointer

local code_backup = {}
local hook_code = {}

local std_events = events
function mulhook(addr, backup_size, htype, f)
	local hookf = htype == 2 and mem.autohook2 or mem.autohook

	mem.IgnoreProtection(true)
	code_backup[addr] = mstr(addr, backup_size, true)
	hookf(addr, f)
	hook_code[addr] = mstr(addr, backup_size, true)
	mem.IgnoreProtection(false)
end
mulhook(0x4614d4, 6, 2, function(d)
	local t = {Handled = false}
	events.call("PartyDies", t)
	if t.Handled then
		d:push(0x461856)
		return true
	end
end)

]]

function mawTick_InsanityShieldStrip()
	if vars.insanityMode then
		if Party.SpellBuffs[11].ExpireTime>=Game.Time then
			if Party.EnemyDetectorRed then
				Party.SpellBuffs[11].ExpireTime=0
			end
		end
	end
end

--Tick handlers above run as MawCore scheduler tasks (ms; 0=frame, -1=poke only)
function events.GameInitialized2()
	local every=MawCore.Scheduler.every
	every("spells/insanity-shield-strip", 100, mawTick_InsanityShieldStrip)
end

