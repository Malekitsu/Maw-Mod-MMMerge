local function safeGet(get, p)
	if type(p) ~= "number" or p == 0 then
		return nil, nil
	end
	local ok, index, obj = pcall(get, p)
	if ok then
		return index, obj
	end
	return nil, nil
end

local ENGINE_ROLLED_OBJECTS = {[500] = true, [505] = true, [510] = true, [515] = true, [520] = true, [525] = true,
	[530] = true, [535] = true, [540] = true, [545] = true, [555] = true}

function MawIsPhysicalHit(who, damageKind)
	local mon, action = who and who.Monster, who and who.MonsterAction
	if mon and (action == 0 or action == 1) then
		return mon["Attack" .. (action + 1)].Type == const.Damage.Phys
	end
	return damageKind == const.Damage.Phys
end

function MawEngineRollsHit(who)
	if not who then
		return false
	end
	if who.Object then
		return ENGINE_ROLLED_OBJECTS[who.Object.Type] == true
	end
	return who.MonsterAction == 0 or who.MonsterAction == 1
end

function MawRollDodge(mon, pl)
	if not mon or not pl then
		return nil
	end
	if getBossSkill(mon)=="Skilled" then
		return true
	end
	return CalcHitOrMiss(getMonsterLevel(mon), pl:GetSpeed())
end

local function rollHit(this, player)
	local _, mon = safeGet(internal.GetMonster, this)
	local _, pl = safeGet(internal.GetPlayer, player)
	local who = WhoHitPlayer()
	if mon and pl and who and not MawIsPhysicalHit(who) then
		return true
	end
	return MawRollDodge(mon, pl)
end

mem.hookfunction(0x425893, 0, 2, function(d, def, this, player)
	local ok, hit = pcall(rollHit, this, player)
	if not ok or hit == nil then
		return def(this, player)
	end
	return hit and 1 or 0
end)
