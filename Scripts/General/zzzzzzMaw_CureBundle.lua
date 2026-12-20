-- zzzzzzMaw_CureBundle.lua -- Austerity: casting any of the five condition cures
-- (Cure Insanity, Cure Poison, Remove Fear, Cure Paralysis, Cure Weakness) also casts
-- the other four on the same character, at no extra mana or recovery, wherever the
-- caster's Mind or Body mastery is high enough for that spell. Each cure keeps its own
-- time limit: the condition must be younger than 3 minutes (Novice), 1 hour (Expert) or
-- 1 day (Master) per rank in the school; no limit at Grandmaster. Cure Weakness goes
-- last, because curing insanity leaves the character weak. Other modes are unchanged.

local C = const.Condition
local S = const.Skills

local BUNDLE = {
	{spell = 64, name = "Insanity", school = S.Mind, need = 3, conds = {C.Insane}, weakens = true},	-- Cure Insanity, Master
	{spell = 72, name = "Poison", school = S.Body, need = 2, conds = {C.Poison1, C.Poison2, C.Poison3}},	-- Cure Poison, Expert
	{spell = 57, name = "Fear", school = S.Mind, need = 1, conds = {C.Afraid}},	-- Remove Fear, Novice
	{spell = 61, name = "Paralysis", school = S.Mind, need = 2, conds = {C.Paralyzed}},	-- Cure Paralysis, Expert
	{spell = 67, name = "Weakness", school = S.Body, need = 1, conds = {C.Weak}},	-- Cure Weakness, Novice: keep last
}
local IN_BUNDLE = {}
for _, b in ipairs(BUNDLE) do
	IN_BUNDLE[b.spell] = true
end

-- how long a condition may have lasted, per rank, by mastery (the spells' own rules)
local PER_RANK = {const.Minute*3, const.Hour, const.Day}

local function inTime(started, rank, mastery)
	if mastery >= 4 then
		return true
	end
	return Game.Time - started < PER_RANK[mastery]*rank
end

-- the party member the cure is aimed at: the queue slot being cast holds its party index
local function targetOf(t)
	for i = 0, 9 do
		local slot = 0x51d820 + i*0x14
		if mem.u2[slot] == t.SpellId and mem.u2[slot + 2] == t.PlayerIndex then
			local idx = mem.i2[slot + 4]
			if idx >= 0 and idx <= Party.High then
				return Party[idx]
			end
			return nil
		end
	end
end

-- every cure the caster can cast, in BUNDLE order; returns the names of what it cured
function MawCureBundle(caster, target)
	local cured = {}
	for _, b in ipairs(BUNDLE) do
		local rank, mastery = SplitSkill(caster:GetSkill(b.school))
		if mastery >= b.need then
			local done = false
			for _, c in ipairs(b.conds) do
				local started = target.Conditions[c]
				if started ~= 0 and inTime(started, rank, mastery) then
					target.Conditions[c] = 0
					done = true
				end
			end
			if done then
				cured[#cured + 1] = b
				if b.weakens and target.Conditions[C.Weak] == 0 then
					target.Conditions[C.Weak] = Game.Time
				end
			end
		end
	end
	return cured
end

function events.PlayerCastSpell(t)
	if not vars.AusterityMode or t.RemoteData or t.Handled or t.CurseInterrupt or not IN_BUNDLE[t.SpellId] then
		return
	end
	if not t.IsSpellScroll and t.Player.SP < (t.SPCost or 0) then
		return	-- the cast itself fails
	end
	local target = targetOf(t)
	if not target then
		return
	end
	local caster, spell = t.Player, t.SpellId
	-- after the cast itself has been resolved (Cure Insanity's weakness included)
	RunNextTick(function()
		local cured = MawCureBundle(caster, target)
		local also = {}
		for _, b in ipairs(cured) do
			if b.spell ~= spell then
				also[#also + 1] = b.name
			end
		end
		if #also > 0 then
			Game.ShowStatusText("Also cured: " .. table.concat(also, ", "))
		end
		Game.NeedRedraw = true
	end)
end
