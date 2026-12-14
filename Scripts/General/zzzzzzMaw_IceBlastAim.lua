-- zzzzzzMaw_IceBlastAim.lua -- Ice Blast aims at a monster like the other attack spells and
-- homes in on it while it flies: the monster under the mouse cursor, or else the closest
-- hostile monster in front of the party that can see it.
-- Every mode. Delete this file to undo it.
--
-- The Ice Blast ball ignores its target and flies straight, so every frame its velocity is
-- turned toward where the target is now, at the same speed. It stops steering once the ball
-- shatters, the target dies or after HOMING_TIME; the shards fly as before.
-- Balls are tracked by their slot in Map.Objects (and targets by theirs in Map.Monsters) and
-- looked up again every frame, so a list that empties or shrinks (oute1) just ends the steering.

local ICE = const.Spells.IceBlast
local HOMING_TIME = 5*const.RTSecond	-- 5 real seconds
local balls = {}	-- {obj = slot in Map.Objects, type, mon = slot in Map.Monsters, untilTime}

local function alive(mon)
	local ai = const.AIState
	return mon.HP > 0 and mon.AIState ~= ai.Dead and mon.AIState ~= ai.Invisible
		and mon.AIState ~= ai.Removed
end

-- monster that is or will be hostile to the party: Hostile is only set once it has noticed you,
-- IsAgainst() is its standing attitude (0 = peaceful), the same test zzMaw-Monsters uses
local function hostile(mon)
	return mon.Hostile or mon:IsAgainst() ~= 0
end

-- closest live hostile monster in front of the party (within CONE of where it faces) that the
-- engine's own sight check (mm8.exe 0x40788f, the one monsters use to notice the party) says
-- can see the party. Game.GetMonstersInSight came back empty too often to rely on.
local SIGHT = 0x40788f
local RANGE = 5120
local CONE = math.cos(math.rad(60))
local function hostileInSight()
	local a = Party.Direction*math.pi/1024
	local fx, fy = math.cos(a), math.sin(a)
	local best, target = math.huge, nil
	for i = 0, Map.Monsters.High do
		local mon = Map.Monsters[i]
		if alive(mon) and hostile(mon) then
			local dx, dy = mon.X - Party.X, mon.Y - Party.Y
			local flat = math.sqrt(dx*dx + dy*dy)
			local d = getDistanceToMonster(mon)
			if d < best and d < RANGE and (flat < 1 or (dx*fx + dy*fy)/flat >= CONE)
					and mem.call(SIGHT, 2, i*8 + 3, 4) ~= 0 then
				best, target = d, mon
			end
		end
	end
	return target
end

local function aimAt(obj, mon)
	local dx, dy = mon.X - obj.X, mon.Y - obj.Y
	local dz = mon.Z + mon.BodyHeight/2 - obj.Z
	local flat = math.sqrt(dx*dx + dy*dy)
	local len = math.sqrt(flat*flat + dz*dz)
	local vx, vy, vz = obj.VelocityX, obj.VelocityY, obj.VelocityZ
	local speed = math.sqrt(vx*vx + vy*vy + vz*vz)
	if len < 1 or speed < 1 then
		return
	end
	obj.VelocityX = math.floor(dx/len*speed + 0.5)
	obj.VelocityY = math.floor(dy/len*speed + 0.5)
	obj.VelocityZ = math.floor(dz/len*speed + 0.5)
	obj.Direction = math.floor(math.atan2(dy, dx)*1024/math.pi + 0.5) % 2048
	-- LookAngle is left alone on purpose: when the ball shatters, mm8.exe (0x46b645) plays its
	-- sound with LookAngle + 4 as a slot index into the sound table, so a steep tilt reads
	-- outside the entry and crashes in mss32.dll. Missiles are sprites, so it draws the same.
end

-- the ball's slot in Map.Objects (map objects have no GetIndex; same sum as MapMonster's)
local function objectIndex(obj)
	local a = Map.Objects
	local i = (obj["?ptr"] - a["?ptr"])/obj["?size"]
	if i % 1 == 0 and i >= 0 and i <= a.High then
		return i
	end
end

function events.PlayerCastSpell(t)
	if t.SpellId ~= ICE or t.Handled then
		return
	end
	local mouse = Mouse:GetTarget()
	local mon = mouse.Kind == 3 and mouse.Index <= Map.Monsters.High and Map.Monsters[mouse.Index] or nil
	BeginGrabObjects()
	RunNextTick(function()
		local obj
		for _, o in ipairs({GrabObjects()}) do
			if o.Spell == ICE then
				obj = o
				break
			end
		end
		if not obj then
			return
		end
		local target = (mon and alive(mon)) and mon or hostileInSight()
		local slot = objectIndex(obj)
		if target and slot then
			obj.Target = 3 + target:GetIndex()*8
			aimAt(obj, target)
			balls[#balls + 1] = {obj = slot, type = obj.Type, mon = target:GetIndex(),
				untilTime = Game.Time + HOMING_TIME}
		end
	end)
end

-- the ball and its target, looked up again; nil once either slot is gone
local function lookup(b)
	if b.obj > Map.Objects.High or b.mon > Map.Monsters.High then
		return
	end
	local obj, mon = Map.Objects[b.obj], Map.Monsters[b.mon]
	if obj.Removed or obj.Type ~= b.type or obj.Spell ~= ICE or not alive(mon) then
		return
	end
	return obj, mon
end

function events.Tick()
	if #balls == 0 then
		return
	end
	local keep = {}
	for _, b in ipairs(balls) do
		if Game.Time < b.untilTime then
			local obj, mon = lookup(b)
			if obj then
				aimAt(obj, mon)
				keep[#keep + 1] = b
			end
		end
	end
	balls = keep
end

function events.LeaveMap()
	balls = {}
end

function events.LoadMap()
	balls = {}
end
