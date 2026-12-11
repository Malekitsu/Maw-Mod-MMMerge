local soloButton

local function creatingAlone()
	return Game.CharSelection.PartySize()==1
end

function events.GameInitialized2()
	soloButton=CustomUI.CreateButton{
		IconUp		= "TmblrOff",
		IconDown	= "TmblrOn",
		Screen		= 21,
		Layer		= 0,
		X		=	268,
		Y		=	439,
		Condition	= creatingAlone,
		Action	=	function()
						if Game.SoloMode then
							Game.SoloMode=false
							soloButton.IUpSrc="TmblrOff"
							soloButton.IDwSrc="TmblrOn"
						else
							Game.SoloMode=true
							soloButton.IUpSrc="TmblrOn"
							soloButton.IDwSrc="TmblrOff"
						end
					end
	}
	CustomUI.CreateText{
		Text = " Solo",
		X = 221,
		Y = 447,
		Width = 45,
		Height = 16,
		Screen = 21,
		Condition = creatingAlone,
	}
end

function events.BeforeNewGameAutosave()
	vars.soloMode=Game.SoloMode and Party.High==0 or nil
end

mem.autohook(0x4B35BD, function(d)
	if vars.soloMode then
		d.eax=round(d.eax*MawCore.Formulas.soloSkillPointMult)
	end
end, 6)

function events.GetAttackDelay(t)
	if vars and vars.soloMode then
		t.Result=t.Result*MawCore.Formulas.soloRecoveryMult
	end
end
