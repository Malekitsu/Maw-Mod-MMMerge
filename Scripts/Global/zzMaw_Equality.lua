MawEqualityNPC = 895

local NPC = MawEqualityNPC
local MIN_LEVEL = 50
local CONFIRM = "EqualityConfirm"

local function allHighEnough()
	for i = 0, Party.High do
		if Party[i].LevelBase < MIN_LEVEL then
			return false
		end
	end
	return true
end

local function experienceEach()
	local total = 0
	for i = 0, Party.High do
		total = total + Party[i].Experience
	end
	return math.floor(total/Party.Count)
end

Game.NPC[NPC].Name = "The Recluse"

Greeting{NPC = NPC, Text = "I'm surprised you found me"}

NPCTopic{
	NPC = NPC,
	Name = "MawEquality",
	Branch = "",
	Slot = 0,
	Topic = "Equality",
	Ungive = function()
		if not allHighEnough() then
			Message(string.format("Come back when every one of you has reached level %d.", MIN_LEVEL))
			return
		end
		Message(string.format("I can gather the experience of your whole party and share it equally among you: each of you would have %d experience. Do you accept?", experienceEach()))
		QuestBranch(CONFIRM)
	end,
}

NPCTopic{
	NPC = NPC,
	Name = "MawEquality Yes",
	Branch = CONFIRM,
	Slot = 0,
	Topic = "Yes",
	Ungive = function()
		local each = experienceEach()
		for i = 0, Party.High do
			Party[i].Experience = each
		end
		QuestBranch("")
		Message("It is done. Your experience is now shared equally.")
	end,
}

NPCTopic{
	NPC = NPC,
	Name = "MawEquality No",
	Branch = CONFIRM,
	Slot = 1,
	Topic = "No",
	Ungive = function()
		QuestBranch("")
	end,
}
