-- zzzzzzMaw_SightGate.lua -- Austerity: Spirit Lash, Immolation and Whirlwind only hurt monsters
-- that can see the party. Other modes unchanged. Delete this file to undo it.
--
-- Two checks, both needed:
-- 1. The engine's own sight check: mm8.exe 0x40788f, fastcall(pid1, pid2), nonzero when the
--    line between the two is clear. Monster AI calls it with (monster, party) to notice the
--    party (0x401940) and between monsters to pick targets (0x4013a8). It doesn't care which
--    way the monster faces, so fleeing or turned monsters still count.
-- 2. Doors. Indoors the engine's check walks from room to room through the portals and never
--    looks at doors, so a closed door or sliding wall doesn't block it. So the line from the
--    party to the monster is also tested against every door facet where it is right now
--    (an open door has slid out of the way, a closed one is in it).
--
-- The stage sits just ahead of "friendly-fire-zero", so the whole hit is zeroed (spellstrike's
-- weapon part and the other additions included) and a zeroed hit doesn't leech.

local SIGHT = 0x40788f
local PARTY_PID = 4		-- (character 0 << 3) | 4
local PARTY_EYE = 96	-- party eye height above Party.Z

local GATED_SPELLS = {
	[const.Spells.Immolation] = true,
	[const.Spells.SpiritLash] = true,
}

local function seesParty(monIndex)
	return mem.call(SIGHT, 2, monIndex*8 + 3, PARTY_PID) ~= 0
end

-- does the segment a-b pass through facet f (its current vertexes)?
local function crossesFacet(f, ax, ay, az, bx, by, bz)
	local n = f.VertexesCount
	if n < 3 or f.Untouchable then
		return false
	end
	local verts, ids = Map.Vertexes, f.VertexIds
	local nx, ny, nz = f.NormalFX, f.NormalFY, f.NormalFZ
	local v0 = verts[ids[0]]
	local d = -(nx*v0.X + ny*v0.Y + nz*v0.Z)	-- plane through the facet as it stands now
	local da = nx*ax + ny*ay + nz*az + d
	local db = nx*bx + ny*by + nz*bz + d
	if (da > 0) == (db > 0) or da == db then
		return false
	end
	local s = da/(da - db)
	local px, py, pz = ax + (bx - ax)*s, ay + (by - ay)*s, az + (bz - az)*s
	-- inside the polygon: drop the normal's largest axis and count edge crossings
	local anx, any, anz = math.abs(nx), math.abs(ny), math.abs(nz)
	local function uv(x, y, z)
		if anx >= any and anx >= anz then
			return y, z
		elseif any >= anz then
			return x, z
		end
		return x, y
	end
	local pu, pv = uv(px, py, pz)
	local last = verts[ids[n - 1]]
	local u1, v1 = uv(last.X, last.Y, last.Z)
	local inside = false
	for i = 0, n - 1 do
		local vtx = verts[ids[i]]
		local u2, v2 = uv(vtx.X, vtx.Y, vtx.Z)
		if (v1 > pv) ~= (v2 > pv) and pu < (u2 - u1)*(pv - v1)/(v2 - v1) + u1 then
			inside = not inside
		end
		u1, v1 = u2, v2
	end
	return inside
end

local function blockedByDoor(mon)
	if not Map.IsIndoor() then
		return false
	end
	local ax, ay, az = Party.X, Party.Y, Party.Z + PARTY_EYE
	local bx, by, bz = mon.X, mon.Y, mon.Z + mon.BodyHeight/2
	local facets = Map.Facets
	for _, door in Map.Doors do
		local ids = door.FacetIds
		for j = 0, ids.count - 1 do
			if crossesFacet(facets[ids[j]], ax, ay, az, bx, by, bz) then
				return true
			end
		end
	end
	return false
end

local function stage_sightGate(t)
	if not (vars and vars.AusterityMode) or not t.Result or t.Result <= 0 then
		return
	end
	local data = t.Hit
	if not (data and data.Player) or not t.MonsterIndex then
		return
	end
	local gated = (data.Object and data.Spell and GATED_SPELLS[data.Spell])
		or (t.MeleeAbilityMulti and data.Object == nil)	-- Whirlwind's engine melee hits
	if gated and (not seesParty(t.MonsterIndex) or blockedByDoor(Map.Monsters[t.MonsterIndex])) then
		t.Result = 0
	end
end

local Damage = MawCore and MawCore.Damage
if Damage and Damage.pipe then
	Damage.pipe:addStage("sight-gate", "before", "friendly-fire-zero")
	Damage.pipe:on("sight-gate", "SightGate", stage_sightGate)
end
