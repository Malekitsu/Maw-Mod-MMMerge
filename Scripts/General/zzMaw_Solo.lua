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
	vars.soloPaidLevel=vars.soloMode and {} or nil
end

local function soloSkillPoints()
	if not vars.soloMode then
		return
	end
	vars.soloPaidLevel=vars.soloPaidLevel or {}
	for i=0,Party.High do
		local pl=Party[i]
		local id=pl:GetIndex()
		local paid=vars.soloPaidLevel[id] or pl.LevelBase
		if pl.LevelBase>paid then
			pl.SkillPoints=pl.SkillPoints+round((MawCore.Formulas.soloSkillPointMult-1)
				*(skillPointsAtLevel(pl.LevelBase)-skillPointsAtLevel(paid)))
		end
		vars.soloPaidLevel[id]=math.max(paid, pl.LevelBase)
	end
end

function events.GameInitialized2()
	MawCore.Scheduler.every("solo/skill-points", 500, soloSkillPoints)
end

function events.GetAttackDelay(t)
	if vars and vars.soloMode then
		t.Result=t.Result*MawCore.Formulas.soloRecoveryMult
	end
end
