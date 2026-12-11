local TOWN_PORTAL_ACTION = 195
local QUEUE_ACTION = 0x42D7A7
local ACTION_QUEUE = 0x51E330

local worlds = {
	{Set = 1, Icon = "SlJadam", X = 208, Y = 31, Layer = 1},
	{Set = 2, Icon = "SlAntag", X = 322, Y = 228, Layer = 0},
	{Set = 3, Icon = "SlEnroth", X = 94, Y = 229, Layer = 0},
}

local screen
local gmCast = false
local passThrough = false
local available = {}
local restoreWatch
local releaseWatch

local function hasPortal(set)
	local entries = TownPortalControls.Sets and TownPortalControls.Sets[set]
	if not entries then
		return false
	end
	for _, entry in ipairs(entries) do
		if entry.QBI and Party.QBits[entry.QBI] then
			return true
		end
	end
	return false
end

local function stopWatch()
	if restoreWatch then
		events.Remove("Tick", restoreWatch)
		restoreWatch = nil
	end
end

local function watchPortalScreen()
	stopWatch()
	local seen, waited = false, 0
	restoreWatch = function()
		if Game.CurrentScreen ~= 0 then
			seen = true
			return
		end
		waited = waited + 1
		if seen or waited > 30 then
			stopWatch()
			TownPortalControls.CheckSwitch()
		end
	end
	events.Tick = restoreWatch
end

local function choose(set)
	Game.CurrentScreen = 0
	if set ~= TownPortalControls.GetCurrentSwitch() then
		TownPortalControls.SwitchTo(set)
		watchPortalScreen()
	end
	passThrough = true
	mem.call(QUEUE_ACTION, 1, ACTION_QUEUE, TOWN_PORTAL_ACTION, 0, 0)
end

local function openAfterRelease()
	if releaseWatch then
		return
	end
	releaseWatch = function()
		if Keys.IsPressed(const.Keys.LBUTTON) then
			return
		end
		events.Remove("Tick", releaseWatch)
		releaseWatch = nil
		mem.call(QUEUE_ACTION, 1, ACTION_QUEUE, TOWN_PORTAL_ACTION, 0, 0)
	end
	events.Tick = releaseWatch
end

function events.GameInitialized2()
	screen = CustomUI.NewScreen(nil, "MawChooseWorld")
	CustomUI.CreateIcon{Icon = "SlBackgr",
		Condition = function()
			if Keys.IsPressed(const.Keys.ESCAPE) then
				Game.CurrentScreen = 0
				Game.NeedRedraw = true
			end
			return true
		end,
		BlockBG = true,
		Screen = screen,
		Layer = 1}
	for _, w in ipairs(worlds) do
		CustomUI.CreateButton{IconUp = w.Icon .. "Dw", IconDown = w.Icon .. "Up", IconMouseOver = w.Icon .. "Up",
			Condition = function()
				return available[w.Set]
			end,
			Action = function()
				choose(w.Set)
			end,
			MouseOverAction = function()
				Game.PlaySound(12100)
			end,
			Layer = w.Layer,
			IsEllipse = true,
			Screen = screen,
			X = w.X, Y = w.Y}
		CustomUI.CreateIcon{Icon = w.Icon .. "Dw",
			Condition = function()
				return not available[w.Set]
			end,
			Layer = w.Layer,
			Screen = screen,
			X = w.X, Y = w.Y}
	end
end

function events.CanCastTownPortal(t)
	gmCast = t.Mastery == 4
end

function events.Action(t)
	if t.Action ~= TOWN_PORTAL_ACTION then
		return
	end
	if passThrough then
		passThrough = false
		return
	end
	if Keys.IsPressed(const.Keys.LBUTTON) then
		t.Handled = true
		openAfterRelease()
		return
	end
	if not gmCast or not screen or not TownPortalControls.SwitchTo then
		return
	end
	gmCast = false
	t.Handled = true
	TownPortalControls.SwitchTo(TownPortalControls.GetCurrentSwitch())
	for _, w in ipairs(worlds) do
		available[w.Set] = hasPortal(w.Set)
	end
	Game.CurrentScreen = screen
	Game.PlaySound(66)
end
