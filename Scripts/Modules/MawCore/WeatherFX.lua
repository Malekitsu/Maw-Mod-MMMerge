local Engine = MawCore.Engine

local WeatherFX = {}
MawCore.WeatherFX = WeatherFX

local ffi = require("ffi")
local random, floor, ceil, min, max, sqrt, sin, cos, pi = math.random, math.floor, math.ceil, math.min, math.max, math.sqrt, math.sin, math.cos, math.pi

WeatherFX.Presets = {
	Rain = {
		Shape = "Streak", Color = {180, 192, 215}, Alpha = 1.5,
		Radius = 3000, Density = 1000, FarFade = 0.4, Top = 4096, Bottom = 0, TopFade = 150,
		Fall = 1100, SpeedSpread = 0.15, Wind = 150,
		Streak = 0.045, Width = 1.6, MinWidth = 0.9, MaxLength = 50,
		NearStart = 40, NearEnd = 140, DetailDistance = 900,
	},
	Snow = {
		Shape = "Flake", Color = {235, 240, 255}, Alpha = 1.3,
		Radius = 3000, Density = 800, FarFade = 0.4, Top = 4096, Bottom = 0, TopFade = 150,
		Fall = 120, SpeedSpread = 0.4, Wind = 45, Sway = 30,
		Size = 6, MinSize = 1.6, MaxSize = 10,
		NearStart = 15, NearEnd = 60,
	},
}
WeatherFX.NightBrightness = 0.35
WeatherFX.RectMargin = 32
WeatherFX.VisibleShare = 0.25

local VERTICES_PER_PARTICLE = {Streak = 12, Flake = 18}
local RING = 6
local ringX, ringY = {}, {}
for j = 1, RING + 1 do
	ringX[j], ringY[j] = cos((j - 1)*2*pi/RING), sin((j - 1)*2*pi/RING)
end

local FLAKE_ATLAS = 64
local FLAKE_CELL = FLAKE_ATLAS/2
local HALF_TEXEL = 0.5/FLAKE_ATLAS
local flakeTexture, flakeTextureFailed

local preset, presetName
local intensity = 1
local count = 0
local opacity = 0
local active, needSeed = false, false
local px, py, pz, pspeed, pphase, pvary
local windX, windY = 0, 0
local lastClock
local swayTime = 0
local vertices
local vertexCapacity = 0
local view = {}
local camX, camY, camZ, sinYaw, cosYaw, sinPitch, cosPitch, viewMul, centerX, centerY, depthScale
local frames, frameSeconds, frameTriangles = 0, 0, 0

local function loadView()
	Engine.readOutdoorView(view)
	camX, camY, camZ = view.camX, view.camY, view.camZ
	sinYaw, cosYaw, sinPitch, cosPitch = view.sinYaw, view.cosYaw, view.sinPitch, view.cosPitch
	viewMul, centerX, centerY, depthScale = view.viewMul, view.centerX, view.centerY, view.depthScale
end

local function project(x, y, z)
	local dx, dy, dz = x - camX, y - camY, z - camZ
	local h = dx*cosYaw + dy*sinYaw
	local depth = h*cosPitch + dz*sinPitch
	local scale = viewMul/depth
	return centerX - (dy*cosYaw - dx*sinYaw)*scale, centerY - (dz*cosPitch - h*sinPitch)*scale, depth
end

local function vertex(k, x, y, depth, color)
	local v = vertices[k]
	v.x, v.y, v.z, v.rhw, v.color = x, y, 1 - 1/(depth*depthScale), 1/depth, color
end

local function daylight()
	local night = WeatherFX.NightBrightness
	local h = Game.Hour + Game.Minute/60
	if h >= 7 and h < 19 then
		return 1
	elseif h >= 22 or h < 4 then
		return night
	elseif h < 7 then
		return night + (1 - night)*(h - 4)/3
	end
	return 1 - (1 - night)*(h - 19)/3
end

local function particleCount(p)
	local side = p.Radius/500
	return floor(p.Density*side*side*intensity + 0.5)
end

local function allocate(p)
	local n = particleCount(p)
	if n ~= count then
		count = n
		px, py, pz = ffi.new("double[?]", n), ffi.new("double[?]", n), ffi.new("double[?]", n)
		pspeed, pphase, pvary = ffi.new("double[?]", n), ffi.new("double[?]", n), ffi.new("double[?]", n)
		needSeed = true
	end
	local needed = VERTICES_PER_PARTICLE[p.Shape]*ceil(n*WeatherFX.VisibleShare + 1)
	if needed > vertexCapacity then
		vertexCapacity = needed
		vertices = Engine.newTLVertices(needed)
	end
end

local function seed()
	local p = preset
	local radius = p.Radius
	for i = 0, count - 1 do
		px[i] = camX + (random()*2 - 1)*radius
		py[i] = camY + (random()*2 - 1)*radius
		pz[i] = p.Bottom + random()*(p.Top - p.Bottom)
		pspeed[i] = 1 + (random()*2 - 1)*p.SpeedSpread
		pphase[i] = random()*2*pi
		pvary[i] = random()
	end
end

local function streak(k, x1, y1, d1, x2, y2, d2, w, core, rgb, detailed)
	local ex, ey = x2 - x1, y2 - y1
	local len = sqrt(ex*ex + ey*ey)
	local nx, ny = w, 0
	if len > 0.001 then
		nx, ny = -ey/len*w, ex/len*w
	end
	local bx, by, bd = x1 + ex*0.25, y1 + ey*0.25, d1 + (d2 - d1)*0.25
	if not detailed then
		vertex(k, x1, y1, d1, rgb)
		vertex(k + 1, bx - nx, by - ny, bd, core)
		vertex(k + 2, bx + nx, by + ny, bd, core)
		vertex(k + 3, bx - nx, by - ny, bd, core)
		vertex(k + 4, x2, y2, d2, rgb)
		vertex(k + 5, bx + nx, by + ny, bd, core)
		return k + 6
	end
	vertex(k, x1, y1, d1, rgb)
	vertex(k + 1, bx - nx, by - ny, bd, rgb)
	vertex(k + 2, bx, by, bd, core)
	vertex(k + 3, x1, y1, d1, rgb)
	vertex(k + 4, bx, by, bd, core)
	vertex(k + 5, bx + nx, by + ny, bd, rgb)
	vertex(k + 6, bx, by, bd, core)
	vertex(k + 7, bx - nx, by - ny, bd, rgb)
	vertex(k + 8, x2, y2, d2, rgb)
	vertex(k + 9, bx, by, bd, core)
	vertex(k + 10, x2, y2, d2, rgb)
	vertex(k + 11, bx + nx, by + ny, bd, rgb)
	return k + 12
end

local function softFlake(k, x1, y1, d1, r, core, rgb)
	for j = 1, RING do
		vertex(k, x1, y1, d1, core)
		vertex(k + 1, x1 + ringX[j]*r, y1 + ringY[j]*r, d1, rgb)
		vertex(k + 2, x1 + ringX[j + 1]*r, y1 + ringY[j + 1]*r, d1, rgb)
		k = k + 3
	end
	return k
end

local function vertexUV(k, x, y, depth, color, u, v)
	local vx = vertices[k]
	vx.x, vx.y, vx.z, vx.rhw, vx.color, vx.u, vx.v = x, y, 1 - 1/(depth*depthScale), 1/depth, color, u, v
end

local function texturedFlake(k, x1, y1, d1, r, color, cellU, cellV)
	local u0, v0 = cellU + HALF_TEXEL, cellV + HALF_TEXEL
	local u1, v1 = cellU + 0.5 - HALF_TEXEL, cellV + 0.5 - HALF_TEXEL
	vertexUV(k, x1 - r, y1 - r, d1, color, u0, v0)
	vertexUV(k + 1, x1 + r, y1 - r, d1, color, u1, v0)
	vertexUV(k + 2, x1 + r, y1 + r, d1, color, u1, v1)
	vertexUV(k + 3, x1 - r, y1 - r, d1, color, u0, v0)
	vertexUV(k + 4, x1 + r, y1 + r, d1, color, u1, v1)
	vertexUV(k + 5, x1 - r, y1 + r, d1, color, u0, v1)
	return k + 6
end

local function gaussian(px, py, cx, cy, weight, spread)
	local dx, dy = px - cx, py - cy
	return weight*math.exp(-(dx*dx + dy*dy)/spread)
end

local DOTS = {
	function(px, py) return gaussian(px, py, 0, 0, 1, 50) end,
	function(px, py) return gaussian(px, py, 1.8, 0.6, 0.7, 26) + gaussian(px, py, -1.4, 1.6, 0.6, 22) + gaussian(px, py, -0.6, -1.8, 0.65, 24) end,
	function(px, py) return gaussian(px, py, 0, 0, 1, 24) end,
	function(px, py) return 1 - sqrt(px*px + py*py)/13 end,
}

local function flakePixel(x, y)
	local cell = (x < FLAKE_CELL and 1 or 2) + (y < FLAKE_CELL and 0 or 2)
	return DOTS[cell](x % FLAKE_CELL - FLAKE_CELL/2 + 0.5, y % FLAKE_CELL - FLAKE_CELL/2 + 0.5)
end

local function frame()
	if not active or not Map.IsOutdoor() then
		return
	end
	local now = os.clock()
	local p = preset
	allocate(p)
	loadView()
	if needSeed then
		seed()
		needSeed = false
	end
	local dt = lastClock and min(max(now - lastClock, 0), 0.1) or 0
	lastClock = now
	if Game.Paused2 then
		dt = 0
	end
	swayTime = swayTime + dt

	local radius, bottom, top, topFade = p.Radius, p.Bottom, p.Top, p.TopFade
	local span, height = radius*2, top - bottom
	local fadeStart = radius*(1 - p.FarFade)
	local fadeStart2, fadeLength = fadeStart*fadeStart, radius - fadeStart
	local fogStart, fogEnd = 1e9, 2e9
	local weather = Game.Weather
	if weather.Fog then
		fogStart = weather.FogRange1
		fogEnd = max(weather.FogRange2, fogStart + 1)
	end
	local fall, wx, wy = p.Fall, windX, windY
	local nearStart, nearEnd, detail = p.NearStart, p.NearEnd, p.DetailDistance or 1e9
	local rectMargin = WeatherFX.RectMargin
	local left, top2, right, bottom2 = view.left - rectMargin, view.top - rectMargin, view.right + rectMargin, view.bottom + rectMargin
	local frustumMargin = rectMargin + (p.MaxLength or 0) + (p.MaxSize or 0)
	local latLimit = (max(centerX - view.left, view.right - centerX) + frustumMargin)/viewMul
	local vertLimit = (max(centerY - view.top, view.bottom - centerY) + frustumMargin)/viewMul
	local light = daylight()
	local color = p.Color
	local rgb = floor(color[1]*light)*0x10000 + floor(color[2]*light)*0x100 + floor(color[3]*light)
	local alphaMax = opacity*255*(p.Alpha or 1)
	local isStreak = p.Shape == "Streak"
	local perParticle = VERTICES_PER_PARTICLE[p.Shape]
	local tail, halfWidth, minHalfWidth, maxLength = p.Streak or 0, (p.Width or 0)/2, (p.MinWidth or 0)/2, p.MaxLength or 1e9
	local size, minSize, maxSize = p.Size or 0, p.MinSize or 0, p.MaxSize or 0
	local sway = p.Sway or 0
	local textured = not isStreak and Engine.textureAlive(flakeTexture)
	local tintR, tintG, tintB = color[1]*light, color[2]*light, color[3]*light
	local capacity = vertexCapacity - perParticle
	local k = 0
	for i = 0, count - 1 do
		local s = pspeed[i]
		local x, y, z = px[i] + wx*dt, py[i] + wy*dt, pz[i] - fall*s*dt
		local rx, ry = x - camX, y - camY
		if rx < -radius or rx > radius then
			rx = (rx + radius) % span - radius
			x = camX + rx
		end
		if ry < -radius or ry > radius then
			ry = (ry + radius) % span - radius
			y = camY + ry
		end
		if z < bottom then
			z = top - (bottom - z) % height
			rx, ry = (random()*2 - 1)*radius, (random()*2 - 1)*radius
			x, y = camX + rx, camY + ry
		end
		px[i], py[i], pz[i] = x, y, z
		local dz = z - camZ
		local h = rx*cosYaw + ry*sinYaw
		local depth = h*cosPitch + dz*sinPitch
		if depth > nearStart and depth < fogEnd and k <= capacity then
			local lat = ry*cosYaw - rx*sinYaw
			local vert = dz*cosPitch - h*sinPitch
			if lat < depth*latLimit and lat > -depth*latLimit and vert < depth*vertLimit and vert > -depth*vertLimit then
				local a = alphaMax
				local r2 = rx*rx + ry*ry
				if r2 > fadeStart2 then
					a = a*(radius - sqrt(r2))/fadeLength
				end
				if depth > fogStart then
					a = a*(fogEnd - depth)/(fogEnd - fogStart)
				end
				if z > top - topFade then
					a = a*(top - z)/topFade
				end
				if depth < nearEnd then
					a = a*(depth - nearStart)/(nearEnd - nearStart)
				end
				if a >= 1 then
					local v = pvary[i]
					if isStreak then
						local scale = viewMul/depth
						local x1, y1 = centerX - lat*scale, centerY - vert*scale
						local x2, y2, d2 = project(x - wx*tail, y - wy*tail, z + fall*s*tail)
						if d2 > nearStart then
							local ex, ey = x2 - x1, y2 - y1
							local len = sqrt(ex*ex + ey*ey)
							if len > maxLength then
								local f = maxLength/len
								x2, y2, d2 = x1 + ex*f, y1 + ey*f, depth + (d2 - depth)*f
							end
							if (x1 > left or x2 > left) and (x1 < right or x2 < right)
									and (y1 > top2 or y2 > top2) and (y1 < bottom2 or y2 < bottom2) then
								a = min(a*(0.55 + 0.45*v), 255)
								if a >= 1 then
									local w = max(minHalfWidth, halfWidth*scale)
									k = streak(k, x1, y1, depth, x2, y2, d2, w, floor(a)*0x1000000 + rgb, rgb, depth < detail)
								end
							end
						end
					else
						local phase = pphase[i]
						local x1, y1, d1 = project(x + sway*sin(swayTime*1.3 + phase), y + sway*cos(swayTime*1.1 + phase), z)
						if d1 > nearStart and x1 > left and x1 < right and y1 > top2 and y1 < bottom2 then
							a = min(a*(0.7 + 0.3*v), 255)
							if a >= 1 then
								local r = min(maxSize, max(minSize, size*(0.55 + 0.9*v)*viewMul/d1))
								if textured then
									local f = a/255
									local tint = floor(tintR*f)*0x10000 + floor(tintG*f)*0x100 + floor(tintB*f)
									local cell = floor(phase*2/pi)
									k = texturedFlake(k, x1, y1, d1, r, tint, (cell % 2)*0.5, floor(cell/2)*0.5)
								else
									k = softFlake(k, x1, y1, d1, r, floor(a)*0x1000000 + rgb, rgb)
								end
							end
						end
					end
				end
			end
		end
	end
	if textured then
		local result = Engine.drawAdditiveTLTriangles(vertices, k, flakeTexture)
		if result ~= 0 then
			flakeTexture, flakeTextureFailed = nil, true
			print(("WeatherFX: the snow texture could not be drawn (0x%08X), plain flakes from now on"):format(result % 2^32))
		end
	else
		Engine.drawBlendedTLTriangles(vertices, k)
	end
	frames = frames + 1
	frameSeconds = frameSeconds + (os.clock() - now)
	frameTriangles = frameTriangles + k/3
end

function WeatherFX.show(name, startOpacity, level)
	local p = WeatherFX.Presets[name]
	if not p then
		return
	end
	preset, presetName = p, name
	intensity = min(max(level or 1, 0), 1)
	if p.Shape == "Flake" and not flakeTextureFailed and not Engine.textureAlive(flakeTexture) then
		flakeTexture = Engine.createGrayTexture(FLAKE_ATLAS, FLAKE_ATLAS, flakePixel)
		if not flakeTexture then
			flakeTextureFailed = true
			print("WeatherFX: the snow texture could not be created, plain flakes from now on")
		end
	end
	if startOpacity or not active then
		opacity = min(max(startOpacity or 0, 0), 1)
	end
	local angle, strength = random()*2*pi, p.Wind*(0.5 + random()*0.5)
	windX, windY = cos(angle)*strength, sin(angle)*strength
	needSeed, lastClock = true, nil
	frames, frameSeconds, frameTriangles = 0, 0, 0
	if not active then
		active = true
		events.PostRender = frame
	end
end

function WeatherFX.setOpacity(value)
	if active then
		opacity = min(max(value, 0), 1)
	end
end

function WeatherFX.hide()
	if active then
		active = false
		events.remove("PostRender", frame)
	end
end

function WeatherFX.active()
	return active
end

function WeatherFX.project(x, y, z)
	loadView()
	return project(x, y, z)
end

function WeatherFX.describe()
	if not active then
		return "weather fx: off"
	end
	local n = max(frames, 1)
	local look = preset.Shape == "Flake" and (Engine.textureAlive(flakeTexture) and ", textured flakes" or ", plain flakes") or ""
	return ("weather fx: %s%s, opacity %.2f, intensity %.2f, radius %d, %d particles, %d frames, %.2f ms and %d triangles per frame"):format(
		presetName, look, opacity, intensity, preset.Radius, count, frames, frameSeconds/n*1000, floor(frameTriangles/n))
end
