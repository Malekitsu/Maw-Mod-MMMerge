-- SkillTooltip.lua -- per-player skill tooltip text (SKILL_TOOLTIPS.md).
--
-- The desc store holds static text only; anything dynamic is a builder
-- fn(pl, skillId, part) -> string registered per (skill, part) slot, and
-- getTooltipText(pl, skillId [, withBonus]) composes the hint at click time.
-- Return nil from a builder to fall through to the static store.
--
-- Slots: 1 = body, part n = mastery row for mastery n-1 (2 Novice, 3 Expert,
-- 4 Master, 5 Grand, 6 Supreme, ...).

local SkillTooltip = {}
MawCore.SkillTooltip = SkillTooltip

local Formulas = MawCore.Formulas

-- damageMultiplier (zzMAW-Skills) is only filled by the in-game skill
-- recalc; on the creation screen it's nil, so fall back to 1
local function meleeMult(pl)
	local t = damageMultiplier and damageMultiplier[pl:GetIndex()]
	return t and t.Melee or 1
end

function dkDamageRow()
	return dkDamageSkill[1] .. "-" .. dkDamageSkill[2] .. "-" .. dkDamageSkill[3] .. "-" .. dkDamageSkill[4]
end

-- index part -> row label; also the source for SkillsUI's mastery name
-- array (the engine's four name slots get redirected to these strings)
SkillTooltip.masteryNames = {"", "Novice", "Expert", "Master", "Grand",
	"Supreme", "Ultimate", "Ascended", "Deity"}

local builders = {}		-- [skillId][part] = {fn = fn, label = label}

function SkillTooltip.set(id, part, fn, label)
	builders[id] = builders[id] or {}
	assert(not builders[id][part],
		("skill tooltip: builder %d/%d already registered"):format(id, part))
	builders[id][part] = {fn = fn, label = label or "?"}
end

function SkillTooltip.remove(id, part)
	if builders[id] and builders[id][part] then
		builders[id][part] = nil
		return true
	end
	return false
end

-- builder first, static desc store second
function SkillTooltip.partText(pl, id, part)
	local b = builders[id] and builders[id][part]
	if b then
		local text = b.fn(pl, id, part)
		if text then
			return text
		end
	end
	return Skillz.getDesc(id, part)
end

-- SkillsUI copies at most HINT_CAP - 1 = 4095 bytes of the tooltip into its buffer
local TOOLTIP_MAX_BYTES = 4095
local HINT_SEPARATOR = "\n\n"
local hintErrorsShown = {}

-- text, info: info = {baseLen = bytes without the trainer hint, hintLen = bytes of
-- the hint if there is one, status = "inserted" (appended) | "skipped" (too long) | "nil" (no
-- hint) | "error"}; TrainerHint.probe reports it
function SkillTooltip.build(pl, skillId, withBonus)
	if withBonus == nil then
		withBonus = true
	end
	local race = Game.CharacterPortraits[pl.Face].Race
	local clas = pl.Class
	local mNames = SkillTooltip.masteryNames
	local s = {SkillTooltip.partText(pl, skillId, 1), " \n"}
	for part = 2, 20 do
		local txt = SkillTooltip.partText(pl, skillId, part)
		local mn = mNames[part]
		if not txt or txt == "" or not mn or mn == "" then
			break
		end
		local m = part - 1
		local r, g, b = 255, 0, 0
		if MawCore.Skills.API.MasteryTable_get(race, clas, skillId) >= m then
			r, g, b = 255, 255, 255
		elseif MawCore.Skills.API.MasteryTable_get(race,
				MawCore.Skills.nextClass(clas), skillId) >= m then
			r, g, b = 255, 255, 0
		end
		s[#s + 1] = StrColor(r, g, b,
			string.format("%s:\t%03d%s\t000\n", mn, 72, txt))
	end
	if withBonus then
		local raw = Skillz.get(pl, skillId)
		local buffed = pl:GetSkill(skillId)
		local diff = bit.band(buffed, 0x3FF) - bit.band(raw, 0x3FF)
		if diff ~= 0 then
			s[#s + 1] = string.format("\n\n Bonus: %s%d", diff > 0 and "+" or "", diff)
		end
	end
	local text = table.concat(s)
	local info = {baseLen = #text, status = "nil"}
	-- optional trainer hint (TrainerHint.lua). It runs under pcall: an error
	-- escaping from here would make SkillsUI replace the whole tooltip.
	-- It is only ever APPENDED: inserting it before the mastery rows made the
	-- game show no skill tooltip at all (play test 2026-10-24)
	local TH = MawCore.TrainerHint
	if TH then
		local ok, hint = pcall(TH.text, pl, skillId)
		if not ok then
			hint = tostring(hint)
			info.status = "error"
			info.error = hint
			if not hintErrorsShown[hint] then
				hintErrorsShown[hint] = true
				print("[TrainerHint] " .. hint)
			end
		elseif type(hint) == "string" then
			info.hintLen = #hint
			-- over the buffer SkillsUI would cut the end off
			if #text + #HINT_SEPARATOR + #hint < TOOLTIP_MAX_BYTES then
				text = text .. HINT_SEPARATOR .. hint
				info.status = "inserted"
			else
				info.status = "skipped"
			end
		end
	end
	return text, info
end

function SkillTooltip.getTooltipText(pl, skillId, withBonus)
	return (SkillTooltip.build(pl, skillId, withBonus))
end

function SkillTooltip.describe()
	local out = {"skill tooltip builders:"}
	local ids = {}
	for id in pairs(builders) do
		ids[#ids + 1] = id
	end
	table.sort(ids)
	for _, id in ipairs(ids) do
		local parts = {}
		for part in pairs(builders[id]) do
			parts[#parts + 1] = part
		end
		table.sort(parts)
		-- one line per id when every part shares a label, else one per slot
		local label = builders[id][parts[1]].label
		for _, part in ipairs(parts) do
			if builders[id][part].label ~= label then
				label = nil
				break
			end
		end
		if label then
			out[#out + 1] = ("  %3d/%s %s"):format(id, table.concat(parts, ","), label)
		else
			for _, part in ipairs(parts) do
				out[#out + 1] = ("  %3d/%d %s"):format(id, part, builders[id][part].label)
			end
		end
	end
	if #out == 1 then
		out[#out + 1] = "  (none)"
	end
	return table.concat(out, "\n")
end

------------------------------------------------------------------------
-- Dynamic builders -- bodies verbatim from the legacy Tick/Action
-- rewriters. Base strings stay captured in the legacy files (timing) and
-- per-player vars are still read via Game.CurrentPlayer: SKILL_TOOLTIPS.md.
------------------------------------------------------------------------

-- was zzMAW-Skills.lua "DINAMIC SKILL TOOLTIP" events.Tick

SkillTooltip.set(30, 1, function(pl)
	local FHP = GetMaxHP(pl)
	local s, m = SplitSkill(pl:GetSkill(30))
	local hpRegen = round(Formulas.hpRegenPerSec(FHP, s, m) * 10) / 10
	local hpRegen2 = round(Formulas.hpRegenPerSec(FHP, s + 1, m) * 10) / 10
	local nextBonus = round((hpRegen2 - hpRegen) * 10) / 10
	local txt = string.format("%s\n\nCurrent HP Regeneration: %s\nNext Level Bonus: %s HP Regen", baseRegStr, StrColor(0, 255, 0, hpRegen), StrColor(0, 255, 0, "+" .. nextBonus))
	--dragon melee leech, shown only for dragons
	local leech = getDragonRegenLeech(pl)
	if leech > 0 then
		local leechNext = leech * (s + 1) / s
		txt = txt .. string.format("\n\nMelee Life Leech vs equal level: %s\nNext Level Bonus: %s\n(lower against higher level monsters)",
			StrColor(255, 80, 80, round(leech * 1000) / 10 .. "%"),
			StrColor(255, 80, 80, "+" .. round((leechNext - leech) * 1000) / 10 .. "%\n"))
	end
	return txt
end, "regeneration + dragon leech")

SkillTooltip.set(28, 1, function(pl)
	local slot = Game.CurrentPlayer
	local raw = getMeditationRegen(slot)
	local spRegen2 = round((getMeditationRegen(slot, 1) - raw) * 100) / 100
	local spRegen = raw > 10 and round(raw * 10) / 10 or round(raw * 100) / 100
	return string.format("%s\n\nIncreases spell points based on SP per level and mastery\n\nCurrent SP Regeneration: %s\nNext Level Bonus: %s SP Regen\n", baseMedStr, StrColor(60, 60, 255, spRegen), StrColor(60, 60, 255, "+" .. spRegen2))
end, "meditation SP regen")

-- Austerity rules v3: the per-rank rule and what the next rank adds (Formulas.austSpell),
-- shown under the Ascension heading
local function austRankRule(a)
	local F = MawCore.Formulas
	local P = F.austSpell
	local d = (P.growth - 1)*100
	local mn = (P.manaGrowth - 1)*100
	local nd = F.austCurve(P.growth, a + 1)/F.austCurve(P.growth, a) - 1
	local nm = F.austCurve(P.manaGrowth, a + 1)/F.austCurve(P.manaGrowth, a) - 1
	return string.format("\n\nEach Ascension rank: +%g%% damage and +%g%% mana per second, compounding up to rank %d; past it each rank adds %g%% and %g%% of the rank %d value. Casts get %g%% slower per rank, and damage and mana per cast %g%% higher to match.\nYour next rank: %s damage, %s mana per second.",
		d, mn, P.breakRank, d, mn, P.breakRank, P.slowPerRank*100, P.slowPerRank*100,
		StrColor(0, 255, 0, string.format("+%.1f%%", nd*100)),
		StrColor(255, 100, 100, string.format("+%.1f%%", nm*100)))
end

SkillTooltip.set(const.Skills.Learning, 1, function(pl)
	-- same effective skill/mastery the spell recalc uses (Elementalists and
	-- Shamans average their schools); fall back to the raw skill
	local s, m
	if GetAscensionLevel then
		s, m = GetAscensionLevel(pl)
	else
		s, m = SplitSkill(pl:GetSkill(const.Skills.Learning))
	end
	local F = MawCore.Formulas
	local spellCostMult, ccCostMult = F.damageManaScale(s, m), F.ccManaScale(s, m)
	if GetAscensionCostMults then
		spellCostMult, ccCostMult = GetAscensionCostMults(pl, s, m)
	end
	local function pct(mult)
		return shortenNumber(round((mult - 1) * 100), 3)
	end
	-- mana can end up below the base cost at high mastery: green when cheaper
	local function manaStr(mult)
		local v = pct(mult)
		if mult < 1 then
			return StrColor(0, 255, 0, v .. "%")
		end
		return StrColor(255, 100, 100, "+" .. v .. "%")
	end
	local function damageStr(mult)
		local v = pct(mult)
		if mult < 1 then
			return StrColor(255, 100, 100, v .. "%")
		end
		return StrColor(0, 255, 0, "+" .. v .. "%")
	end
	-- focused Ascension (trained Ascension above trained Meditation, zzMaw-Spells.lua)
	local focusLine = ""
	if ascensionFocusAllowed and ascensionFocusAllowed(pl) then
		local a = SplitSkill(pl.Skills[const.Skills.Learning])
		local med = SplitSkill(pl.Skills[const.Skills.Meditation])
		if isAscensionFocused(pl) then
			local d4, c4 = F.austOverload(s, 4)
			local d30 = F.austOverload(s, 30)
			local _, c25 = F.austOverload(s, 25)
			local d60, c60 = F.austOverload(s, 60)
			return string.format("%s\n\n%s (trained Ascension %s is above Meditation %s)\n\nAt skill %s:\n- Damage spells: mana cost x C less C mana, never below the normal cost, C = 1 + Ascension x spell cost/30 (%s for a 4 mana spell, %s for 25 mana, %s for 60 mana); damage %s for a 4 mana spell, %s for 30 mana, %s for 60 mana and up (the dearer the spell, the less it gains); normal cast time\n\n- Healing base: %s\n- Healing scaling: %s\n\n- Utility and control spells: listed cost x C less C mana, C as for damage spells:\n  a 2 mana spell costs %s, a 10 mana spell %s, a 30 mana spell %s\n- Heal and other cast time: %s\n",
				baseAscStr,
				StrColor(255, 170, 0, "Focused casting: ON"), a, med,
				StrColor(255, 255, 100, round(s * 10) / 10),
				StrColor(255, 100, 100, string.format("x%.2f", c4)),
				StrColor(255, 100, 100, string.format("x%.2f", c25)),
				StrColor(255, 100, 100, string.format("x%.2f", c60)),
				StrColor(0, 255, 0, string.format("x%.2f", d4)),
				StrColor(0, 255, 0, string.format("x%.2f", d30)),
				StrColor(0, 255, 0, string.format("x%.2f", d60)),
				StrColor(0, 255, 0, "+" .. pct(F.focusHealBaseScale(s)) .. "%"),
				StrColor(0, 255, 0, "+" .. pct(F.focusHealDiceScale(s)) .. "%"),
				StrColor(255, 100, 100, shortenNumber(math.ceil(F.austOverloadCost(2, s, 2)), 3)),
				StrColor(255, 100, 100, shortenNumber(math.ceil(F.austOverloadCost(10, s, 10)), 3)),
				StrColor(255, 100, 100, shortenNumber(math.ceil(F.austOverloadCost(30, s, 30)), 3)),
				StrColor(255, 100, 100, "+" .. pct(F.ascensionRecoveryMult(s)) .. "%"))
		end
		focusLine = string.format("\nFocused casting: OFF. Train Ascension above Meditation (now %s vs %s) for much stronger, much costlier spells.\n", a, med)
	end
	if not F.austerity() then
		local spell = pl.AttackSpell == 0 and pl.QuickSpell or pl.AttackSpell
		local power = spellPowers[spell]
		local castTime = F.ascensionRecoveryMult(s)
		local lines = {}
		if power and power.coefBase then
			local _, schoolMastery = SplitSkill(pl.Skills[math.ceil(spell / 11) + 11])
			local coefBase, coefScaling, cost = GetSpellMasteryRow(spell, math.max(schoolMastery, 1))
			if coefBase > 0 then
				lines[#lines + 1] = "- Damage base: " .. damageStr(F.spellAddAscension(s, cost))
			end
			if coefScaling > 0 then
				lines[#lines + 1] = "- Damage scaling: " .. damageStr(F.spellDiceAscension(s, cost))
			end
			lines[#lines + 1] = "- Mana cost: " .. manaStr(GetAscensionBaseCost(pl, cost, s) / cost * spellCostMult)
		elseif healingSpells and healingSpells[spell] then
			local _, _, healCostMult = GetAscensionCostMults(pl, s, m)
			lines[#lines + 1] = "- Healing base: " .. damageStr(F.healBaseScale(s))
			lines[#lines + 1] = "- Healing scaling: " .. damageStr(F.healScalingScale(s))
			lines[#lines + 1] = "- Mana cost: " .. manaStr(healCostMult)
		elseif CCMAP[spell] then
			lines[#lines + 1] = "- Mana cost: " .. manaStr(ccCostMult)
			castTime = 1.015 ^ (s - SplitSkill(pl:GetSkill(math.ceil(spell / 11) + 11)))
		end
		if #lines == 0 then
			return string.format("%s\n\nAssign a spell to show ascension effect\n", baseAscStr)
		end
		lines[#lines + 1] = "- Cast time: " .. manaStr(castTime)
		return string.format("%s\n\nCurrent bonuses at skill %s on %s:\n%s\n",
			baseAscStr,
			StrColor(255, 255, 100, round(s * 10) / 10),
			Game.SpellsTxt[spell].Name,
			table.concat(lines, "\n"))
	end
	if F.austSpellScales then
		-- Austerity damage spells (Formulas.austSpellScales, rules v3): shown for the assigned
		-- spell and its school, or for a balanced spell with the school equal to Ascension
		local a = s
		if shamanClass and table.find(shamanClass, pl.Class) then
			a = SplitSkill(pl:GetSkill(const.Skills.Learning))
		end
		local spell = pl.AttackSpell == 0 and pl.QuickSpell or pl.AttackSpell
		local school, kind = a, "balanced"
		local boost = 1
		local onSpell = "a balanced spell, school at your Ascension"
		if spell and spell >= 1 and spell <= 132 and austeritySpellPowers and austeritySpellPowers[spell] then
			school = SplitSkill(pl.Skills[12 + math.floor((spell - 1) / 11)])
			kind = austeritySpellClass and austeritySpellClass[spell] or "balanced"
			onSpell = Game.SpellsTxt[spell].Name .. " (" .. kind .. " spell, school " .. school .. ")"
			boost = austerityCheapBoost and austerityCheapBoost(spell, a) or 1
		end
		local dmgMult, manaMult = F.austSpellScales(a, school, kind)
		dmgMult, manaMult = dmgMult*boost, manaMult*boost
		local split = F.austTypeMult(kind, a, school)
		local function x(v)
			return "x" .. (v >= 10 and shortenNumber(round(v), 3) or string.format("%.2f", v))
		end
		return string.format("%s\n\nAt Ascension %s with %s:\n- Damage: %s (split modifier %s, cheap-spell boost %s)\n- Mana cost: %s\n- Cast time: %s (damage and mana take the same factor)\n\nBase spells gain from Ascension above their school, up to 3 to 1. Dice spells gain 0.5%% per point of school above Ascension and lose it below. Balanced spells gain from Ascension up to twice their school. Spells cheaper than Incinerate get a boost on damage and mana alike that grows with Ascension (half the gap closed at 10).\n\n- Healing base: %s\n- Healing scaling: %s\n- Control spells mana cost: %s\n- Heal and control cast time: %s\n%s",
			baseAscStr .. austRankRule(a),
			StrColor(255, 255, 100, round(a * 10) / 10),
			onSpell,
			StrColor(0, 255, 0, x(dmgMult)),
			x(split),
			x(boost),
			StrColor(255, 100, 100, x(manaMult)),
			StrColor(255, 100, 100, "+" .. pct(F.austSlow(a)) .. "%"),
			StrColor(0, 255, 0, "+" .. pct(F.healBaseScale(s)) .. "%"),
			StrColor(0, 255, 0, "+" .. pct(F.healScalingScale(s)) .. "%"),
			"set by your level, not Ascension",
			StrColor(255, 100, 100, "+" .. pct(F.ascensionRecoveryMult(a)) .. "%"),
			focusLine)
	end
	return string.format("%s\n\nCurrent bonuses at skill %s:\n- Damage base: %s\n- Damage scaling: %s\n\n- Healing base: %s\n- Healing scaling: %s\n\n- Mana cost: %s\n- Control spells mana cost: %s\n- Cast time: %s\n%s",
		baseAscStr,
		StrColor(255, 255, 100, round(s * 10) / 10),
		StrColor(0, 255, 0, "+" .. pct(F.spellAddAscension(s)) .. "%"),
		StrColor(0, 255, 0, "+" .. pct(F.spellDiceAscension(s)) .. "%"),
		StrColor(0, 255, 0, "+" .. pct(F.healBaseScale(s)) .. "%"),
		StrColor(0, 255, 0, "+" .. pct(F.healScalingScale(s)) .. "%"),
		manaStr(spellCostMult),
		(vars and vars.AusterityMode) and "set by your level, not Ascension" or manaStr(ccCostMult),
		StrColor(255, 100, 100, "+" .. pct(F.ascensionRecoveryMult(s)) .. "%"),
		focusLine)
end, "ascension bonuses")

SkillTooltip.set(const.Skills.Spear, 5, function(pl)
	local s = SplitSkill(pl:GetSkill(const.Skills.Spear))
	local mult = meleeMult(pl)
	local damageIncrease = round((3 + s * 0.03) * mult * 10) / 10
	local it = pl:GetActiveItem(1)
	if it then
		if GetWeaponSkillFor(pl, it) == const.Skills.Spear and IsTwoHandedWeapon(it) then
			damageIncrease = damageIncrease * 1.5
		end
	end
	return string.format("%s\n\t070Each spear attack makes the target take %s%% more physical damage, stacking until it dies\nIncreased by 50%% with Halberds", baseSpearTooltip, damageIncrease)
end, "spear GM damage taken stacks")

-- was zzMAW-Skills.lua armor events.Action (RunNextTick on the skill screen)

local armorBase = {
	[8] = "Shield skill provides great defense against both physical and magical attacks.\n\nShield Skill boosts the AC and Resistances gained from your Shield  by a percent amount.",
	[9] = "Leather armor is the lightest armor a character can wear.  While leather provides less protection than chain or plate armor, it also slows your character down the least.\n\nLeather Armor Skill boosts the AC and Resistances gained by ALL armors when equipping a Leather Armor by a percent amount. The Res percent also applies to flat Resistance enchantments on items and artifacts.",
	[10] = "Chain armor is the medium armor type.  It provides more protection than leather and less than plate, but it also slows your character down more than leather.\n\nChain Armor Skill boosts the AC and Resistances gained by ALL armors when equipping a Chain Armor by a percent amount. The Res percent also applies to flat Resistance enchantments on items and artifacts.",
	[11] = "Plate armor is the heaviest armor type.  It provides the most protection, but it slows your character down more than leather or chain.\n\nPlate Armor Skill boosts the AC and Resistances gained by ALL armors when equipping a Plate Armor by a percent amount. The Res percent also applies to flat Resistance enchantments on items and artifacts.",
}

local function armorPart1(pl, id)
	itemStats(pl:GetIndex())
	local txt = armorBase[id]
	local it = pl:GetActiveItem(3)
	if it and it:T().Skill == id then
		txt = txt .. "\n\nCurrent AC from items: " .. StrColor(255, 255, 100, armorAC) .. "\n"
		txt = txt .. "Bonus AC: " .. StrColor(255, 255, 100, itemArmorClassBonus1) .. "\n"
		txt = txt .. "Bonus Resistances: " .. StrColor(255, 255, 100, itemResistanceBonus1) .. "\n"
		txt = txt .. "Bonus Enchant Resistances: " .. StrColor(255, 255, 100, "+" .. round(armorEnchantResistanceMult*100) .. "%") .. "\n"
	end
	local it = pl:GetActiveItem(0)
	if it and id == 8 and it:T().Skill == 8 then
		txt = txt .. "\n\nBonus AC: " .. StrColor(255, 255, 100, itemArmorClassBonus2) .. "\n"
		txt = txt .. "Bonus Resistances: " .. StrColor(255, 255, 100, itemResistanceBonus2) .. "\n"
	end
	txt = txt .. "\n------------------------------------------------------------\n         \t075AC| Res\t000"
	return txt
end

for id = 8, 11 do
	SkillTooltip.set(id, 1, armorPart1, "armor AC/Res from items")
end

-- was zzMAW-Skills.lua "COVER SKILL" events.Tick (desc parts only; the
-- Game.GlobalTxt[143] category-header juggling stays in the legacy Tick)

-- per-player toggle state tail (cover / mana shield); inits the vars table
-- with everyone enabled, as the legacy Tick did
local function toggleState(name)
	if not vars[name] then
		vars[name] = {}
		for i = 0, 4 do
			vars[name][i] = true
		end
	end
	if vars[name][Game.CurrentPlayer] then
		return StrColor(0, 255, 0, "\nCurrently enabled\n")
	end
	return StrColor(255, 0, 0, "\nCurrently disabled\n")
end

--mana shield setting tail: off, or the share absorbed and the most the mastery allows
local function manaShieldState(pl)
	toggleState("manaShield") --inits the vars table
	local _, m = SplitSkill(Skillz.get(pl, 51))
	local share = manaShieldShare(Game.CurrentPlayer, m)
	if share <= 0 then
		return StrColor(255, 0, 0, "\nCurrently disabled\n")
	end
	local lethal = (vars.AusterityMode and m >= 4) and ", plus all of a lethal hit" or ""
	return StrColor(0, 255, 0, "\nCurrently absorbs " .. round(share*100) .. "%" .. lethal
		.. " (max " .. round(manaShieldMaxShare(m)*100) .. "%)\n")
end

--Austerity goblins duck behind the others (MawGoblinDuckChance, zzMAW-Skills.lua)
local function goblinDuckText(pl)
	if not (vars and vars.AusterityMode) or Game.CharacterPortraits[pl.Face].Race ~= const.Race.Goblin then
		return ""
	end
	return StrColor(178, 255, 255, "\n\nGoblin: when you are the one attacked, your cover chance is added to the others' rolls to take the blow for you: to everyone who covers. With your own Cover switched off and nobody else covering, everyone else gets it. Your mastery decides which attacks you can duck; at most 75% each.")
end

SkillTooltip.set(50, 1, function(pl)
	local s = SplitSkill(Skillz.get(pl, 50))
	local chance = math.min(10 + s, 10 + skillCap[50])
	local solo = ""
	if Party.Count <= 1 then
		local cut = round((1 - MawCore.Formulas.soloCoverDamageTaken)*100)
		solo = StrColor(178, 255, 255, "\n\nThere is only you and those who would harm you. With no one else to shield, every guard you raise is your own: a successful Cover turns the blow aside, taking "
			.. cut .. "% off its damage -- and Retaliation answers it all the same.")
	end
	return "Cover Skill is a defensive prowess enabling a character to shield allies by intercepting incoming damage. This ability strategically positions the user as the primary target of enemy onslaughts, thereby protecting teammates who are more susceptible to damage.\n\nIf available, Expert, Master and Grandmaster is learned at skill "
		.. (vars.insanityMode and "8-20-30" or "6-12-20")
		.. ".\n\nGrants 10 plus 1% chance per skill point to Cover, up to 40%, however, something might happen once at max level....\n\nCurrent cover chance: " .. chance .. "%"
		.. solo .. goblinDuckText(pl) .. "\n\nPress P to enable/disable\n"
		.. toggleState("covering")
end, "cover chance + toggle state")

SkillTooltip.set(51, 1, function(pl)
	local s = SplitSkill(Skillz.get(pl, 51))
	local efficiency = round(manaShieldManaEfficiency(false, s)/(MawLowPartyDivisor and MawLowPartyDivisor() or 1) * 100) / 100
	return "Mana shield consume mana to reduce damage when an hit would take you below a certain threshold.\n\nIf available, Expert, Master and Grandmaster is learned at skill "
		.. (vars.insanityMode and "8-20-32" or "6-12-20")
		.. (vars.AusterityMode
			and (".\n\nEach point of mana absorbs 1 damage plus 0.1 per skill rank, with no cap"
				.. ".\nGrandmaster absorbs 75% of each hit, and all of a hit that would take you to 0 HP or below."
				.. "\nIn a party of one it absorbs half as much per mana; in a party of two, 1/1.5 as much.\n")
			or (".\n\nMastery increase its mana efficience, which stops growing past skill " .. skillCap[51] .. ".\n"))
		.. "Current Damage reduction per Mana: " .. StrColor(178, 255, 255, efficiency)
		.. (vars.AusterityMode
			and ("\n\nPress M to cycle the share absorbed in 25% steps, from off up to the most your mastery allows"
				.. manaShieldState(pl))
			or ("\n\nPress M to enable/disable" .. toggleState("manaShield")))
end, "mana shield efficiency + toggle state")

SkillTooltip.set(53, 1, function(pl)
	local powerMult, DPS2, DPS3, vitMult = calcPowerVitality(pl)
	local power, vit = MawCore.Formulas.retaliationCoefficients(powerMult, vitMult)
	local retS = SplitSkill(Skillz.get(pl, 53))
	local ladder = skillMasteryLadder[53].normal
	return "After mastering the art of covering, you have become capable delivering deadly counter attacks to those who dare try harm your allies. Retaliation has a 1% per skill point chance to activate after a successful Cover -- on an ally, or on yourself when you travel alone.\n\nExpert, Master and Grandmaster are learned automatically at skill " .. ladder[1] .. ", " .. ladder[2] .. " and " .. ladder[3] .. ".\n\nDamage done depends on 2 coefficients, multiplied then by skill level:\n\nMelee Power coefficient: " .. StrColor(255, 0, 0, power) .. "\nVitality coefficient: " .. StrColor(255, 0, 0, vit) .. "\n\nTotal Damage: " .. StrColor(255, 0, 0, retS * vit * power) .. "\n\nBalancing power and vitality leads to the highest damage.\n"
end, "retaliation coefficients")

-- was zzMAW-Skills.lua mace events.Action (RunNextTick on the skill screen)

SkillTooltip.set(6, 5, function(pl)
	local s, m = SplitSkill(pl:GetSkill(const.Skills.Mace))
	if m < 3 then
		return maceGMtxt
	end
	local refLvl = MawReferenceLevel()
	local chance = round(s / estimateSkill(refLvl) * 1500 * meleeMult(pl) / math.min(1 + refLvl / 150, 3)) / 100
	local txt = "\n\n"
	if m == 3 then
		txt = txt .. "Chance to Stun vs level " .. refLvl .. ": " .. chance .. "%"
	elseif m >= 4 then
		txt = txt .. "Chance to Paralyze vs level " .. refLvl .. ": " .. chance .. "%"
	end
	return maceGMtxt .. StrColor(0, 0, 0, txt)
end, "mace stun/paralyze chance")

-- was zzMAW-Skills.lua armsmaster events.LoadMap (requirement varies with
-- madness/insanity mode, so per save, not per player)

SkillTooltip.set(35, 1, function(pl)
	local requirement = GetArmsmasterSupremeRequirement()
	return Skillz.getDesc(35, 1) .. "\nKnights can learn up to a Supreme level, which is learned automatically at skill level " .. requirement .. ".\n"
end, "armsmaster supreme requirement")


------------------------------------------------------------------------
-- Class school tooltips (12-20) + dragon fangs/scales (32/33), as data:
-- classSpecs[n].slots[skillId][part] = string, or function(pl) when the
-- text carries numbers. Dispatch order, the neutral fallbacks and why
-- registration waits for GameInitialized2: SKILL_TOOLTIPS.md.
------------------------------------------------------------------------

local function registerClassBuilders()
	local ST=MawCore.SkillTooltip
	local EV="Effects vary per spell"
	local ASC_AUSTERITY="\n\nEvery 7 levels in your magic schools add 1 level of Ascension to your healing and control spells. Damage spells use your Ascension skill (Novice at most) like any caster's, paying its mana cost; their mana cost also grows with your total school levels. Your magic schools cost full skill points (no shared discount).\n"
	local ASC_OTHER="\n\nEvery 7 Skill level adds 1 level into ascension.\n"
	local function shamanAsc()
		return vars and vars.AusterityMode and ASC_AUSTERITY or ASC_OTHER
	end
	local function shamanRef(pl)
		return round(Formulas.shamanSchoolReference(pl.LevelBase))
	end

	--what the old reset branches forced, where that differs from the store:
	--EV mastery rows for 16-19, plus the part-1 school texts from
	--MawSchoolDescBase (captured by zzClasses.lua at its legacy position,
	--before the later "\n"-append init handlers -- capture timing is part
	--of the displayed text)
	local neutralText={
		[16]={[2]=EV,[3]=EV,[4]=EV},
		[17]={[2]=EV,[3]=EV,[4]=EV},
		[18]={[2]=EV,[3]=EV,[4]=EV},
		[19]={[2]=EV,[3]=EV,[4]=EV,[5]=EV},
		[20]={[1]=MawSchoolDescBase[20]},
	}
	for id=12,15 do
		neutralText[id]={[1]=MawSchoolDescBase[id]}
	end

	local classSpecs={

	--was shamanSkills(true)
	{match=function(pl) return table.find(shamanClass, pl.Class) end, slots={
		[12]={[1]=function(pl)
			if not (vars and vars.AusterityMode) then
				local m1=SplitSkill(pl.Skills[const.Skills.Fire])
				return MawSchoolDescBase[12] .. shamanAsc() .. "Melee attacks deal an extra " .. m1/10 .. "% of monster Hit points as fire damage."
			end
			local A=Formulas.shamanAusterity
			local s=SplitSkill(pl.Skills[const.Skills.Fire])
			local coeff=s>0 and s^A.fireRankExp/A.fireDiv or 0
			local example=round(Formulas.shamanFireDamage(s, getMonsterHealth(nil, math.max(pl.LevelBase, 1))))
			return MawSchoolDescBase[12] .. shamanAsc() .. "Melee attacks deal extra fire damage equal to " .. string.format("%.3g", coeff)
				.. " x the monster's current Hit Points^0.75 (Fire^1.25 x HP^0.75 / " .. A.fireDiv .. "). Against a full-health monster of your level that is about "
				.. example .. ", before its fire resistance."
		end},
		[13]={[1]=function(pl)
			local m2=SplitSkill(pl.Skills[const.Skills.Air])
			local airReduction=Formulas.reductionPercent((Formulas.shamanAirDiv(m2)-1)*100)
			return MawSchoolDescBase[13] .. shamanAsc() .. "Reduce all damage taken by " .. airReduction .. "%\n"
		end},
		[14]={[1]=function(pl)
			if not (vars and vars.AusterityMode) then
				return MawSchoolDescBase[14] .. shamanAsc() .. "Reduce all damage taken by " .. shamanWaterFlat(pl) .. "(calculated after resistances)\n"
			end
			return MawSchoolDescBase[14] .. shamanAsc() .. "Reduce all damage taken by " .. shamanWaterFlat(pl) .. " (calculated after resistances and before Air, never below " .. round((1-Formulas.flatClassCap())*100) .. "% of the hit). That is "
				.. Formulas.shamanAusterity.waterPct*100 .. "% of an average hit at your level at rank " .. shamanRef(pl) .. ", growing with your rank^1.25."
				.. " Halved in a party of one, divided by 1.5 in a party of two.\n"
		end},
		[15]={[1]=function(pl)
			if not (vars and vars.AusterityMode) then
				return MawSchoolDescBase[15] .. shamanAsc() .. "Increases melee damage 2-3-4-5 (at N-E-M-GM) per Earth Magic Level\n"
			end
			local A=Formulas.shamanAusterity
			local s=SplitSkill(pl.Skills[const.Skills.Earth])
			return MawSchoolDescBase[15] .. shamanAsc() .. "Increases weapon damage by " .. round(Formulas.shamanEarthFlat(s))
				.. " (Earth^" .. A.earthExp .. " / " .. A.earthDiv .. "), added like Armsmaster damage.\n"
		end},
		[16]={[1]=function(pl)
			local m5=SplitSkill(pl.Skills[const.Skills.Spirit])
			return MawSchoolDescBase[16] .. shamanAsc() .. "Increases melee damage by " .. round(Formulas.shamanSpiritMult(m5)*1000)/10 .. "%\n"
		end},
		[17]={[1]=function(pl)
			local m6=SplitSkill(pl.Skills[const.Skills.Mind])
			local spLeech=round(Formulas.mindLeech(m6))
			return MawSchoolDescBase[17] .. shamanAsc() .. "Melee attacks restore " .. spLeech .. " Spell Points\n"
		end},
		[18]={[1]=function(pl)
			local m7, bodyMastery=SplitSkill(pl.Skills[const.Skills.Body])
			local FHP=pl:GetFullHP()
			local leech=Formulas.bodyLeech(FHP, m7, bodyMastery)
			return MawSchoolDescBase[18] .. shamanAsc() .. "Melee attacks restore " .. leech .. " Hit Points\n"
		end},
	}},

	--was dkSkills(true) desc lines
	{match=function(pl) return table.find(dkClass, pl.Class) end, slots={
		[14]={[1]=function(pl)
			return "This skill is only available to death knights and increases damage by "
				.. dkDamageRow() .. " per skill point (at Novice, Expert, Master, Grand Master)"
				.. " and increases attack speed by 1% per skill point.\n"
		end,
			[5]=EV},
		[18]={[1]=function(pl)
			local bloodS=SplitSkill(pl.Skills[const.Skills.Body])
			local blood=Formulas.dkBloodLeech*100
			return "This skill is only available to death knights and reduces physical damage taken.\n"
				.. "Current Reduction: " .. Formulas.reductionPercent(bloodS) .."%\n\n"
				.. "Your attacks also leech " .. blood .. "% of the physical damage you deal ("
				.. blood/2 .. "% with a bow). This stacks with a weapon's vampiric enchant.\n"
		end,
			[5]=EV},
		[20]={[1]=function(pl)
			local unholyS=SplitSkill(pl.Skills[const.Skills.Dark])
			return "This skill is only available to death knights and increases damage by "
				.. dkDamageRow() .. " per skill point (at Novice, Expert, Master, Grand Master)"
				.. " and reduces magical damage taken.\n"
				.. "Current Reduction: " .. Formulas.reductionPercent(unholyS) .."%\n"
		end},
	}},

	--was seraphSkills(true)
	{match=function(pl) return table.find(seraphClass, pl.Class) end, slots={
		[16]={[1]=function(pl)
			local spiritReduction=seraphSpiritFlat(pl)
			return MawSchoolDescBase[16] .. "\n\nSeraph Spirit strengthens the Seraph's resolve, shrugging off light hits and softening heavy blows\n" .. "Damage reduction: " .. StrColor(0,255,0,spiritReduction) .. " (applied after resistances)\n"
		end},
		[17]={[1]=function(pl)
			local mindS, mindM=SplitSkill(pl.Skills[const.Skills.Mind])
			return MawSchoolDescBase[17] .. "\n\nSeraphim damage upon attack increases depending on Mind magic, scaling with might(weapon speed and weapon damage multiplier applies).\n\n" .. "Current damage from Mind: " .. StrColor(255,0,0,round(mindS*(mindM+2))) .. "\n"
		end,
			[2]="Increases damage by 3 per Skill point",
			[3]="Increases damage by 4 per Skill point",
			[4]="Increases damage by 5 per Skill point",
			[5]="n/a"},
		[18]={[1]=function(pl)
			local bodyS, bodyM=SplitSkill(pl.Skills[const.Skills.Body])
			local healMult=1+pl:GetPersonality()/1000
			local bodyHeal=round(bodyS^1.3*bodyM*meleeMult(pl)*healMult*2)
			return MawSchoolDescBase[18] .. "\n\nSeraphim healing upon attack increases depending on Body magic, scaling with personality(weapon speed multiplier applies).\n\n" .. "Current heal from Body: " .. StrColor(0,255,0,bodyHeal) .. "\n"
		end,
			[2]="Melee attacks heal on hit",
			[3]="Double healing effect",
			[4]="Triple healing effect",
			[5]="n/a"},
		[19]={[1]=MawSchoolDescBase[19]
				.. StrColor(255,255,30,"\n\nLight Magic quickens the Seraphim's strikes, increasing attack speed.\n\nIts radiance lightens the blade so much that even a two-handed sword can be wielded in one hand, freeing the off hand for a shield.\n"),
			[2]="Increased Attack speed by 0.5% per Skill",
			[3]="Increased Attack speed by 1% per Skill",
			[4]="Increased Attack speed by 1.5% per Skill",
			[5]="Increased Attack speed by 2% per Skill"},
	}},

	--was elementalistSkills(true) desc loop
	{match=function(pl) return table.find(elementalistClass, pl.Class) end, slots=(function()
		local function progressionText(pl, id)
			vars.elementalistSpells=vars.elementalistSpells or {}
			vars.elementalistSpells[pl:GetIndex()]=vars.elementalistSpells[pl:GetIndex()] or {}
			for i=12,15 do
				vars.elementalistSpells[pl:GetIndex()][i]=vars.elementalistSpells[pl:GetIndex()][i] or 0
			end
			local list = vars.elementalistSpells[pl:GetIndex()]
			local enableDisableText = StrColor(0,255,0, "Enabled")
			if vars.disableRotation and vars.disableRotation[pl:GetIndex()] then
				enableDisableText = StrColor(255,0,0, "Disabled")
			end
			local rotationText = StrColor(0,0,0,"Elementalist offensive spells, when casted randomly, grant elementalist stacks, which increase spell damage, speed and cost.\nPress R to enable/disable random rotation.\nCurrently ") .. enableDisableText .. "\n\n"
			local progression=list[id]
			local currentTier=0
			for j=1,#spellRequirements do
				if progression>=spellRequirements[j] then
					currentTier=j
				end
			end
			if currentTier<11 then
				local low=spellRequirements[currentTier]
				local high=spellRequirements[currentTier+1]
				local percentageProgression=math.floor((progression-low)/(high-low)*10000)/100
				return EV .. " \n\n" .. rotationText .. "Elementalists learn new spells with practice instead of books.\n\nProgress toward learning " .. Game.SpellsTxt[(id-12)*11+currentTier+1].Name .. ": " .. percentageProgression .."%"
			else
				return EV .. " \n\n" .. rotationText .. "Elementalists learn new spells with practice instead of books.\n\nAll the available spells of this school have been learned."
			end
		end
		local slots={}
		for id=12,15 do
			slots[id]={[5]=progressionText}
		end
		return slots
	end)()},

	--was assassinSkills(true) desc lines
	{match=function(pl) return table.find(assassinClass, pl.Class) end, slots={
		[12]={[1]="Combat is the skill that allows you to endure prolonged fights by enhancing your energy recovery.\n\nEach attack has a base 10% chance, plus 1% per skill point, to restore 15 energy.\n\n",
			[2]="Melee attack costs 45 energy",[3]="Melee attack costs 40 energy",[4]="Melee attack costs 35 energy",[5]="Melee attack costs 30 energy"},
		[13]={[1]="Subtlety manipulates the boundary between life and death, granting you energy upon killing enemies and increasing your speed.\n\nEnergy consuming attack grants 1 stack, which increase your attack speed by 0.5% per skill point in Subtlety. Stacks up to 5 times.\n\n",
			[2]="Killing a monster restores 10 energy",[3]="Killing a monster restores 15 energy",[4]="Killing a monster restores 20 energy",[5]="Killing a monster restores 25 energy"},
		[14]={[1]="Poisoning is the art of mastering toxins through self-experimentation, transforming suffering into vitality. Higher skill levels increase your energy regeneration.\n\nEach attack deals bonus water damage equal to 0.1% of the target's HP per skill point.\n\n",
			[2]="You regenerate " .. Formulas.assassinEnergyPerSec(1) .. " energy per second",[3]="You regenerate " .. Formulas.assassinEnergyPerSec(2) .. " energy per second",[4]="You regenerate " .. Formulas.assassinEnergyPerSec(3) .. " energy per second",[5]="You regenerate " .. Formulas.assassinEnergyPerSec(4) .. " energy per second"},
		[15]={[1]="Assassination focuses on eliminating isolated targets before they react. Attacks that spend energy or spells, have your damage increased by " .. table.concat(assassinationDamageSkill, "-") .. " per skill point, reduced by 20% for each target's nearby enemy (up to 4 enemies).\nSuch attacks also grant 1 combo point, allowing the assassin to cast offensive spells.\nBow has 50% chance and energy cost.\n\nHigher levels also grant more starting energy, ideal for high burst damage in short engagements.\n\n",
			[2]="Increases your maximum energy by 10",[3]="Increases your maximum energy by 20",[4]="Increases your maximum energy by 30",[5]="Increases your maximum energy by 40"},
	}},

	}

	local function slotText(slots, pl, id, part)
		local slot=slots[id]
		local v=slot and slot[part]
		if type(v)=="function" then
			v=v(pl, id)
		end
		return v
	end

	local function classText(pl, id, part)
		--Austerity melee school: its host school reads as Melee for this player
		local melee=MawCore.MeleeSchool and MawCore.MeleeSchool.tooltip(pl, id, part)
		if melee then
			return melee
		end
		for i=1,#classSpecs do
			if classSpecs[i].match(pl) then
				local v=slotText(classSpecs[i].slots, pl, id, part)
				if v then
					return v
				end
				break
			end
		end
		return neutralText[id] and neutralText[id][part]
	end

	--register exactly the slots the tables above declare
	local covered={}
	local function cover(slots)
		for id, parts in pairs(slots) do
			covered[id]=covered[id] or {}
			for part in pairs(parts) do
				covered[id][part]=true
			end
		end
	end
	for i=1,#classSpecs do
		cover(classSpecs[i].slots)
	end
	cover(neutralText)
	cover({	--melee school hosts (MeleeSchool.lua)
		[const.Skills.Water]={true,true,true,true,true},
		[const.Skills.Spirit]={true,true,true,true,true},
		[const.Skills.Dark]={true,true,true,true,true},
	})
	for id, parts in pairs(covered) do
		for part in pairs(parts) do
			ST.set(id, part, classText, "class school text")
		end
	end

	--was dragonSkill desc + engine-array writes: dragons swap Unarmed/Dodging
	--for Fangs/Scales by RACE, independent of the class system above (their
	--slots don't overlap it)
	local dragonSlots={
		[33]={[1]=function(pl)
			if vars.AusterityMode then
				local C=MawCore.Classes
				return "Dragons can use their fangs to deal atrocious damage to enemies. Damage is " .. C.AUSTERITY_DRAGON_ADD .. " + level^" .. C.AUSTERITY_DRAGON_EXP .. "/" .. C.AUSTERITY_DRAGON_DIV .. " (" .. math.floor(C.dragonBase(pl)) .. " now). Fang skill increases this amount by a percentage based on mastery and skill level.\n\nWhenever this skill is below dragon skill it will push monsters away\n+ Fangs and + Scales from rings, amulet and gauntlets count " .. DRAGON_ITEM_SKILL_MULT_AUSTERITY .. " times.\n" .. "\n------------------------------------------------------------\n            Attack| Dmg|"
			end
			local cap=vars.madnessMode and 900 or 600
			return "Dragons can use their fangs to deal atrocious damage to enemies. Damage is 10 + 2 per level (up to level " .. cap .. "). Fang skill increases this amount by a percentage based on mastery and skill level.\n\nWhenever this skill is below dragon skill it will push monsters away\nEach point in the skill increases damage by 3% and recovery time by 1.5%.\n" .. "\n------------------------------------------------------------\n            Attack| Dmg|"
		end,
			[2]=fangsNormal,[3]=fangsExpert,[4]=fangsMaster,[5]=fangsGM},
		[32]={[1]=function(pl)
			local cap=vars.madnessMode and 900 or 600
			return "Dragons scales are hard enough to work as natural armor, gaining naturally 40 + 1 AC per level (up to level " .. cap .. ").\nScales further enhance their toughness and resistance to magical damage, increasing the thoughness by a percentage.\n\n------------------------------------------------------------\n          AC%| Res%"
		end,
			[2]=scalesNormal,[3]=scalesExpert,[4]=scalesMaster,[5]=scalesGM},
	}
	local dodgeSlots={
		[32]={[5]=function(pl)
			local s=SplitSkill(pl:GetSkill(const.Skills.Dodging))
			return Skillz.getDesc(32, 5) .. ": " .. math.floor((1-1/(1+s/128))*1000)/10 .. "%"
		end},
	}
	local function dragonText(pl, id, part)
		if Game.CharacterPortraits[pl.Face].Race~=const.Race.Dragon then
			return slotText(dodgeSlots, pl, id, part)
		end
		return slotText(dragonSlots, pl, id, part)
	end
	for id, parts in pairs(dragonSlots) do
		for part in pairs(parts) do
			ST.set(id, part, dragonText, id==33 and "dragon fangs" or "dragon scales")
		end
	end
end

function SkillTooltip.start()
	function events.GameInitialized2()
		registerClassBuilders()
	end
end