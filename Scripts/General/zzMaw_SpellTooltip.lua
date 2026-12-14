--function for tooltips
function dmgAddTooltip(skill, mastery, spell)
	_, _, dmgAdd = ascendSpellDamage(skill, mastery, spell)
	return dmgAdd
end

function diceMaxTooltip(skill, mastery, spell)
	_, diceMax, _ = ascendSpellDamage(skill, mastery, spell)
	return diceMax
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
		--same damage at every mastery (Austerity rules v3 dropped the old x8/6 and x10/6)
		local scale={Master=1, GM=1}
		Game.SpellsTxt[7].Master=string.format("Causes 1-%s points of damage per point of skill, 7 spikes maximum",round(diceMaxTooltip(s, m,7)*scale.Master))
		Game.SpellsTxt[7].GM=string.format("Causes 1-%s points of damage per point of skill, 9 spikes maximum",round(diceMaxTooltip(s, m,7)*scale.GM))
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
		Game.SpellsTxt[98].Description=string.format("This spell is the town killer. Armageddon inflicts %s points of damage plus %s point of damage for every point of Dark skill your character has to every creature on the map, including all your characters. It can only be cast three times (four at Grandmaster) before resting, and only outdoors.",dmgAddTooltip(s, m,98),diceMaxTooltip(s, m,98))
	end,
	[99]=function(s, m)
		Game.SpellsTxt[99].Description=string.format("This horrible spell sucks the life from all creatures in sight, friend or enemy.  Souldrinker then transfers that life to your party in much the same fashion as Shared Life.  Damage (and healing) is %s + 1-%s per point of skill.",dmgAddTooltip(s, m,99),diceMaxTooltip(s, m,99))
	end,
	[103]=function(s, m)
		Game.SpellsTxt[103].Description=string.format("This frightening ability grants the Dark Elf the power to wield Darkfire, a dangerous combination of the powers of Dark and Fire. Any target stricken by the Darkfire bolt resists with either its Fire or Dark resistance--whichever is lower. Damage is %s points of damage plus 1-%s per point of skill.",dmgAddTooltip(s, m,103),diceMaxTooltip(s, m,103))
	end,
	[111]=function(s, m)
		Game.SpellsTxt[111].Description=string.format("Lifedrain allows the vampire to damage his or her target and simultaneously heal based on the damage done in the Lifedrain.  This ability does 1-%s points of damage per skill.",diceMaxTooltip(s, m,111))
		if MawCore.Formulas.austerity() then	--Austerity's table: damage grows with mastery (x5/3 and x7/3, MawSpellDamage)
			Game.SpellsTxt[111].Master=string.format("Damage 1-%s per point of skill",round(diceMaxTooltip(s, m,111)/3*5))
			Game.SpellsTxt[111].GM=string.format("Damage 1-%s per point of skill",round(diceMaxTooltip(s, m,111)/3*7))
		else
			Game.SpellsTxt[111].Master="Faster recovery rate"
			Game.SpellsTxt[111].GM="Fastest recovery rate"
		end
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
		for id, text in pairs(only and {[only]=buffText[only]} or buffText) do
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

local dkText={
	-- Spell 26: Icy Touch
	[26]=function(pl)
		local mult26 = DKDamageMult[26]
		Game.SpellsTxt[26].Description="This spell is exclusive to Death Knights and deals damage equal to " .. (mult26[1]*100) .. "% of current weapon damage."
		Game.SpellsTxt[26].Normal="Deals damage equal to " .. (mult26[1]*100) .. "% of Melee damage"
		Game.SpellsTxt[26].Expert="Monster slows by 1/2 of speed"
		Game.SpellsTxt[26].Master="Damage Increased to " .. (mult26[3]*100) .. "%"
		Game.SpellsTxt[26].GM="Monster slows by 1/4 of speed"
	end,
	-- Spell 29: Frostbite
	[29]=function(pl)
		local mult29 = DKDamageMult[29]
		Game.SpellsTxt[29].Description="This is the strongest single damage spell available to death knights and deals damage equal to " .. (mult29[1]*100) .. "% of current weapon damage."
		Game.SpellsTxt[29].Expert="n/a"
		Game.SpellsTxt[29].Master="Deals damage equal to " .. (mult29[3]*100) .. "% of Melee damage"
		Game.SpellsTxt[29].GM="Deals damage equal to " .. (mult29[4]*100) .. "% of Melee damage"
	end,
	-- Spell 32: Ice Bomb
	[32]=function(pl)
		local mult32 = DKDamageMult[32]
		Game.SpellsTxt[32].Description="Throw an ice bomb that shatters upon hitting something, most effective versus big foes or multiple enemies.\nDeals damage equal to " .. (mult32[1]*100) .. "% of current weapon damage."
		Game.SpellsTxt[32].Expert="n/a"
		Game.SpellsTxt[32].Master="n/a"
		Game.SpellsTxt[32].GM="Each hit deals damage equal to " .. (mult32[4]*100) .. "% of Melee damage"
	end,
	[68]=function(pl)
		local bloodS, bloodM=SplitSkill(pl.Skills[const.Skills.Body])
		local FHP=pl:GetFullHP()
		local leech=MawCore.Formulas.bloodLeech
		Game.SpellsTxt[68].Description="Activating this spell imbues the knight body with blood, leeching life upon attacking at the cost of 6 spell points."
		Game.SpellsTxt[68].Normal="Leeches " .. round(leech(FHP, bloodS, 1)) .. " Hit Points"
		Game.SpellsTxt[68].Expert="Leeches " .. round(leech(FHP, bloodS, 2)) .. " Hit Points"
		Game.SpellsTxt[68].Master="Leeches " .. round(leech(FHP, bloodS, 3)) .. " Hit Points"
		Game.SpellsTxt[68].GM="Leeches " .. round(leech(FHP, bloodS, 4)) .. " Hit Points"
	end,
	-- Spell 74: Superior Blood Leech
	[74]=function(pl)
		local bloodS, bloodM=SplitSkill(pl.Skills[const.Skills.Body])
		local FHP=pl:GetFullHP()
		local leech=MawCore.Formulas.bloodLeech
		Game.SpellsTxt[74].Description="Activating this spell imbues the knight essence with blood, leeching a superior amount of life upon attacking at the cost of 12 spell points."
		Game.SpellsTxt[74].Master="n/a"
		Game.SpellsTxt[74].GM="Leeches " .. round(leech(FHP, bloodS, 4) * 2) .. " Hit Points"
	end,
	-- Spell 76: Asphyxiate (no entry in DKDamageMult, but description mentions 110% and 140%)
	[76]=function(pl)
		local mult76= DKDamageMult[76]
		Game.SpellsTxt[76].Description="Asphyxiate the target deal damage equal to " .. (mult76[3]*100) .. "% and making him unable to act for 4 seconds"
		Game.SpellsTxt[76].Master="No additional effects"
		Game.SpellsTxt[76].GM="Damage increased to " .. (mult76[4]*100) .. "%"
	end,
	-- Spell 90: Death Coil
	[90]=function(pl)
		local mult90 = DKDamageMult[90]
		Game.SpellsTxt[90].Description="A deadly spell capable to heal the caster upon hitting the target by an amount equal to double the Life leech enchant. Deals damage equal to " .. (mult90[1]*100) .. "% of the base weapon damage"
		Game.SpellsTxt[90].Normal="N/A"
		Game.SpellsTxt[90].Expert="Deals damage equal to " .. (mult90[2]*100) .. "%"
		Game.SpellsTxt[90].Master="Leech amount increased by 50%"
		Game.SpellsTxt[90].GM="Damage increased to " .. (mult90[4]*100) .. "%"
	end,
	[96]=function(pl)
		Game.SpellsTxt[96].Description=string.format("Activating this spell imbues the knight's body with dark powers. Every melee hit costs %d spell points and leaves the target dealing %d%% less damage for %gs, refreshed on each hit.",
			MawCore.Classes.DKManaCost[96],
			round((1 - MawCore.Damage.monsterDamageDebuff[const.MonsterBuff.DamageHalved])*100),
			MawCore.Damage.dkGraspDuration/const.Minute*MawCore.Formulas.gameMinuteSeconds)
		Game.SpellsTxt[96].Expert="n/a"
		Game.SpellsTxt[96].Master="No additional effects"
		Game.SpellsTxt[96].GM="Target also loses the ability to attack at range"
	end,
	-- Spell 97: Death Breath
	[97]=function(pl)
		local mult97 = DKDamageMult[97]
		Game.SpellsTxt[97].Description="A lethal explosion dealing huge damage to all monsters in the area. Can be used safely also in close combat.\nDeals damage equal to " .. (mult97[1]*100) .. "% of weapon damage"
		Game.SpellsTxt[97].Expert="n/a"
		Game.SpellsTxt[97].Master="n/a"
		Game.SpellsTxt[97].GM="This spell is as good as it will ever be!"
	end,
}

function dkTexts(id, only)
	local pl=Party[id]
	for spell, text in pairs(only and {[only]=dkText[only]} or dkText) do
		text(pl)
	end
end

local assassinText={
	[6]=function()
		Game.SpellsTxt[6].Description=string.format("Fires a ball of fire at a single target. When it hits, the ball explodes damaging all those nearby, including your characters if they're too close.  Fireball does %s%% of a melee attack damage.",assassinSpells[6].DamageMult*100)
	end,
	[7]=function()
		Game.SpellsTxt[7].Description=string.format("Drops a Fire Spike on the ground that waits for a creature to get near it before exploding.  Fire Spikes last until you leave the map or they are triggered. Fire Spike does %s%% of a melee attack damage.",assassinSpells[7].DamageMult*100)
	end,
	[18]=function()
		Game.SpellsTxt[18].Description=string.format("Lightning Bolt discharges electricity from the caster's hand to a single target.  It always hits and does %s%% of a melee attack damage.\n\nThe spell then arcs to a second target, hitting it as well.",assassinSpells[18].DamageMult*100)
		Game.SpellsTxt[18].Expert="Spell hits up to 2 times"
		Game.SpellsTxt[18].Master="Spell hits up to 3 times"
		Game.SpellsTxt[18].GM="Spell hits up to 4 times"
	end,
	[24]=function()
		Game.SpellsTxt[24].Description=string.format("Sprays poison at monsters directly in front of your characters.  Damage is low, but few monsters have resistance to Water Magic, so it usually works.  Each shot does %s%% of a melee attack damage.",assassinSpells[24].DamageMult*100)
	end,
	[29]=function()
		Game.SpellsTxt[29].Description=string.format("Acid burst squirts a jet of extremely caustic acid at a single victim.  It always hits and does %s%% of a melee attack damage.",assassinSpells[29].DamageMult*100)
	end,
	[34]=function()
		Game.SpellsTxt[34].Description=string.format("Slaps a monster with magical force, forcing it to recover from the stun spell before it can do anything else.  Stun also knocks monsters back a little, giving you a chance to get away while the getting is good.  The greater your skill in Earth Magic, the greater the effect of the spell. Stun does %s%% of a melee attack damage.",assassinSpells[34].DamageMult*100)
	end,
	[39]=function()
		Game.SpellsTxt[39].Description=string.format("Fires a rotating, razor-thin metal blade at a single monster.  The blade does %s%% of a melee attack damage.\n\nBlades is the only spell capable to deal Physical damage.",assassinSpells[39].DamageMult*100)
	end,
	[44]=function()
		Game.SpellsTxt[44].Description=string.format("Increases the weight of a single target enormously for an instant, causing internal damage equal to %s%% of a melee attack damage.",assassinSpells[44].DamageMult*100)
	end,
}

function assassinTexts(only)
	for spell, text in pairs(only and {[only]=assassinText[only]} or assassinText) do
		text()
	end
	for key, value in pairs(only and {[only]=assassinSpells[only]} or assassinSpells) do
		if assassinSpells[key].StackCost>0 then
			Game.SpellsTxt[key].Description=Game.SpellsTxt[key].Description .. "\n\nThis Ability requires " .. assassinSpells[key].StackCost .. " Combo Points to be casted."
		end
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
	local s, m, elementalist, id = GetAscensionLevel(pl)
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
	if t.SpellId==const.Spells.TownPortal then
		local txt=Game.SpellsTxt[t.SpellId]
		txt.GM=(vars.madnessMode and "" or txt.GM .. "\n") .. "Allows you to teleport between different dimensions"
	end
	if MawCore.MeleeSchool.active() and meleeSchoolSlot(t.SpellId) then
		MawCore.MeleeSchool.apply(index)
	end
end
