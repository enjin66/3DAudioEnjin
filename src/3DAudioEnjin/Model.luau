--!strict
-- Pure math for 3DAudioEnjin: distance curve, extended-source shapes and the headphone cue targets.
-- Nothing here touches instances, so tests can call it directly.

local Model = {}

local LOG_MAX = math.log(20000)
Model.LOG_MAX_HZ = LOG_MAX

function Model.dbToLin(db: number): number
	return 10 ^ (db / 20)
end

function Model.linToDb(x: number): number
	return 20 * math.log10(math.max(x, 1e-9))
end

-- Distance curve shared by both paths: full level inside refDistance, then inverse distance (1/d),
-- tapered by a squared-linear fade so the level reaches exactly 0 at maxDistance (the engine's InverseTapered shape).
function Model.distanceGain(d: number, refDistance: number, maxDistance: number): number
	if d <= refDistance then
		return 1
	end
	if d >= maxDistance then
		return 0
	end
	local inverse = refDistance / d
	local taper = ((maxDistance - d) / (maxDistance - refDistance)) ^ 2
	return math.min(inverse, taper)
end

-- The same curve as a table for AudioEmitter:SetDistanceAttenuation (linear interpolation between points,
-- so the points are spaced logarithmically where the curve bends most). At most 400 points are allowed.
function Model.distanceCurve(refDistance: number, maxDistance: number, points: number?): { [number]: number }
	local n = points or 96
	local curve = {}
	curve[0] = 1
	curve[refDistance] = 1
	local logRef, logMax = math.log(refDistance), math.log(maxDistance)
	for i = 1, n do
		local d = math.exp(logRef + (logMax - logRef) * i / n)
		curve[d] = Model.distanceGain(d, refDistance, maxDistance)
	end
	-- the fade to silence near maxDistance is steep in dB, so the last quarter gets evenly spaced points too
	for i = 1, 15 do
		local d = maxDistance * (0.75 + 0.25 * i / 16)
		curve[d] = Model.distanceGain(d, refDistance, maxDistance)
	end
	curve[maxDistance] = 0
	return curve
end

export type Shape = {
	kind: "point" | "sphere" | "line" | "box",
	radius: number, -- sphere radius / line half-width; 0 for point and box
	blend: number, -- studs outside the shape over which the cues fade from enveloping to directional
}

-- Closest point of a shape to the listener, the distance from the listener to the shape's surface (0 inside),
-- and how enveloping the sound is (1 = listener inside or on the surface, 0 = fully directional).
-- a, b: the shape's points (point/sphere centre in a; line from a to b). boxCf/boxSize for "box".
function Model.closest(
	shape: Shape,
	listener: Vector3,
	a: Vector3,
	b: Vector3?,
	boxCf: CFrame?,
	boxSize: Vector3?
): (Vector3, number, number)
	local core: Vector3
	local surfaceDist: number
	if shape.kind == "point" then
		return a, (listener - a).Magnitude, 0
	elseif shape.kind == "sphere" then
		core = a
		surfaceDist = math.max(0, (listener - a).Magnitude - shape.radius)
	elseif shape.kind == "line" then
		local seg = (b :: Vector3) - a
		local len2 = seg:Dot(seg)
		local t = if len2 > 0 then math.clamp((listener - a):Dot(seg) / len2, 0, 1) else 0
		core = a + seg * t
		surfaceDist = math.max(0, (listener - core).Magnitude - shape.radius)
	else -- box
		local cf = boxCf :: CFrame
		local half = (boxSize :: Vector3) * 0.5
		local p = cf:PointToObjectSpace(listener)
		local q = Vector3.new(math.clamp(p.X, -half.X, half.X), math.clamp(p.Y, -half.Y, half.Y), math.clamp(p.Z, -half.Z, half.Z))
		core = cf:PointToWorldSpace(q)
		surfaceDist = (listener - core).Magnitude
	end
	local x = 1 - math.clamp(surfaceDist / math.max(shape.blend, 1e-3), 0, 1)
	local envelop = x * x * (3 - 2 * x) -- smoothstep: no kink at either end
	return core, surfaceDist, envelop
end

-- Where the stock emitter goes for an extended source: at the surface distance, in the core's direction,
-- swung toward straight up as the sound envelops the listener (a source overhead pans to the centre).
function Model.stockEmitterPosition(listener: Vector3, core: Vector3, surfaceDist: number, envelop: number): Vector3
	local toCore = core - listener
	local dir = if toCore.Magnitude > 1e-4 then toCore.Unit else Vector3.yAxis
	local blended = dir:Lerp(Vector3.yAxis, envelop)
	if blended.Magnitude < 1e-4 then
		blended = Vector3.yAxis
	end
	return listener + blended.Unit * math.max(surfaceDist, 0.05)
end

-- Woodworth-style ITD shape: 0 straight ahead, 1 at 90 degrees, from |lat| = sin(angle off the median plane).
local WOODWORTH_NORM = math.pi / 2 + 1
function Model.itdShape(a: number): number
	local theta = math.asin(math.min(a, 1))
	return (theta + math.sin(theta)) / WOODWORTH_NORM
end

export type CueParams = {
	maxIldDb: number,
	nearBoostDb: number,
	shadowMinHz: number,
	behindShelfDb: number,
	behindLevelDb: number,
	trimDb: number,
	itd: boolean,
	maxItdUs: number,
}

export type Targets = {
	az: number,
	el: number,
	gL: number, -- linear ear gains before distance, volume, occlusion and path mix
	gR: number,
	logCutL: number, -- head-shadow low-pass cutoffs, natural log of Hz
	logCutR: number,
	shelfDb: number,
	itdL: number, -- seconds of extra delay per ear
	itdR: number,
}

-- Headphone cue targets for a direction in listener space (camera looks down -Z, +X right, +Y up).
-- envelop (0..1) pulls every directional cue toward neutral.
function Model.targets(rel: Vector3, envelop: number, p: CueParams): Targets
	local h = math.sqrt(rel.X * rel.X + rel.Z * rel.Z)
	local az = if h > 1e-6 then math.atan2(rel.X, -rel.Z) else 0
	local el = math.atan2(rel.Y, math.max(h, 1e-6))
	local cosEl = math.cos(el)
	local directional = 1 - envelop
	local lat = math.sin(az) * cosEl * directional -- -1 hard left .. +1 hard right
	local a = math.abs(lat)
	local behind = math.max(0, -math.cos(az)) * cosEl * directional

	local farDb = -p.maxIldDb * a
	local nearDb = p.nearBoostDb * a
	local common = p.trimDb + p.behindLevelDb * behind
	local dbL = common + (if lat > 0 then farDb else nearDb)
	local dbR = common + (if lat > 0 then nearDb else farDb)
	local logFar = LOG_MAX + (math.log(p.shadowMinHz) - LOG_MAX) * a
	local itd = if p.itd then p.maxItdUs * 1e-6 * Model.itdShape(a) else 0
	return {
		az = az,
		el = el,
		gL = Model.dbToLin(dbL),
		gR = Model.dbToLin(dbR),
		logCutL = if lat > 0 then logFar else LOG_MAX,
		logCutR = if lat > 0 then LOG_MAX else logFar,
		shelfDb = p.behindShelfDb * behind,
		itdL = if lat > 0 then itd else 0,
		itdR = if lat > 0 then 0 else itd,
	}
end

-- Air absorption: a low-pass whose cutoff falls with distance, log-linear in Hz and linear in distance (air takes a
-- fixed number of dB per stud at each frequency), from 20 kHz at refDistance to minHz at maxDistance.
-- minHz >= 20000 turns it off. Returns the cutoff as a natural log of Hz.
function Model.airCutoff(d: number, refDistance: number, maxDistance: number, minHz: number): number
	if minHz >= 20000 then
		return LOG_MAX
	end
	local t = math.clamp((d - refDistance) / (maxDistance - refDistance), 0, 1)
	return LOG_MAX + (math.log(minHz) - LOG_MAX) * t
end

-- Reverb send for a sound whose direct level is distGain: distGain ^ power. Total level (direct + reverb) then falls
-- at least 6 x power dB per doubling of distance in any room, and the reverb gains 6 x (1 - power) dB per doubling on
-- the direct sound (the direct-to-reverb distance cue). v0.1 used 0.5.
function Model.reverbSend(distGain: number, power: number): number
	return distGain ^ power
end

export type Wall = { thickness: number, density: number, dist: number? } -- dist: entry, studs from the listener

export type OcclusionParams = {
	wallDb: number,
	perStudDb: number,
	baseDensity: number,
	densityPower: number,
	maxDb: number,
	minHz: number,
}

-- Level drop (dB, >= 0, capped at maxDb) for the walls between listener and source. Each wall costs wallDb plus
-- perStudDb per stud of thickness (up to 8), scaled by (density / baseDensity) ^ densityPower.
function Model.wallLoss(walls: { Wall }, p: OcclusionParams): number
	local total = 0
	for _, w in walls do
		local densityScale = math.clamp((w.density / p.baseDensity) ^ p.densityPower, 0.3, 3)
		total += (p.wallDb + p.perStudDb * math.min(w.thickness, 8)) * densityScale
	end
	return math.min(total, p.maxDb)
end

-- Low-pass cutoff (log Hz) for an occlusion loss in dB: 20 kHz at 0 dB down to minHz at maxDb.
function Model.occlusionCutoff(db: number, p: OcclusionParams): number
	local amount = math.clamp(db / p.maxDb, 0, 1)
	return LOG_MAX + (math.log(p.minHz) - LOG_MAX) * math.sqrt(amount)
end

-- Level drop and cutoff for a set of walls (no diffraction).
function Model.occlusion(walls: { Wall }, p: OcclusionParams): (number, number)
	local db = Model.wallLoss(walls, p)
	return db, Model.occlusionCutoff(db, p)
end

return Model
