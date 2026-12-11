local armageddonHit

mem.autohook2(0x42C9F3, function(d)
	local index = (mem.u4[d.ebp - 0x1C] - Party.PlayersArray["?ptr"]) / Party.PlayersArray[0]["?size"]
	armageddonHit = {
		Player = Party.PlayersArray[index],
		PlayerIndex = index,
		Spell = const.Spells.Armageddon,
		SpellSkill = Game.ArmageddonSkill,
		SpellMastery = mem.i4[d.ebp - 0xC],
	}
end)

mem.hookcall(0x401B9D, 1, 3, function(d, def, this, mon, kind, damage)
	local hit = armageddonHit
	if not hit then
		return def(this, mon, kind, damage)
	end
	local t = {Spell = hit.Spell, Skill = hit.SpellSkill, Mastery = hit.SpellMastery, HP = 0, Result = damage}
	MawSpellDamage(t, hit)
	MawCore.DamageState.setCustomAttacker(hit)
	damage = def(this, mon, kind, round(t.Result))
	MawCore.DamageState.clearCustomAttacker()
	return damage
end)

mem.hookcall(0x401C2E, 1, 2, function(d, def, pl, damage, kind)
	MawCore.DamageState.setCustomAttacker(armageddonHit)
	damage = def(pl, damage, kind)
	MawCore.DamageState.clearCustomAttacker()
	return damage
end)
