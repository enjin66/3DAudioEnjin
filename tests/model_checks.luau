-- Unit checks for the pure math in src/3DAudioEnjin/Model.luau (no Studio needed).
-- Run from the repository root: lune run tests/model_checks.luau
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")

local env = setmetatable({ Vector3 = roblox.Vector3, CFrame = roblox.CFrame }, { __index = _G })
local Model = luau.load(fs.readFile("src/3DAudioEnjin/Model.luau"), { debugName = "Model", environment = env })()
local Vector3, CFrame = roblox.Vector3, roblox.CFrame

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	print(string.format("%s  %s%s", if ok then "ok  " else "FAIL", name, if detail then "  (" .. detail .. ")" else ""))
	if not ok then
		failures += 1
	end
end
local function near(a: number, b: number, tol: number): boolean
	return math.abs(a - b) <= tol
end

-- distance curve
check("distance: full level inside refDistance", Model.distanceGain(3, 6, 300) == 1)
check("distance: 1/d at 12 studs (ref 6)", near(Model.distanceGain(12, 6, 300), 0.5, 1e-9))
check("distance: zero at maxDistance", Model.distanceGain(300, 6, 300) == 0)
local mono = true
local prev = 1
for d = 6, 300, 0.5 do
	local g = Model.distanceGain(d, 6, 300)
	if g > prev + 1e-12 then
		mono = false
	end
	prev = g
end
check("distance: never rises with distance", mono)
-- the emitter curve (linear between points) stays within 0.5 dB of the formula
local curve = Model.distanceCurve(6, 300)
local keys = {}
for k in curve do
	table.insert(keys, k)
end
table.sort(keys)
local worst, worstAt = 0, 0
for d = 6, 290, 0.25 do
	local lo, hi = keys[1], keys[#keys]
	for _, k in keys do
		if k <= d then
			lo = k
		end
		if k >= d then
			hi = k
			break
		end
	end
	local v = if hi == lo then curve[lo] else curve[lo] + (curve[hi] - curve[lo]) * (d - lo) / (hi - lo)
	local exact = Model.distanceGain(d, 6, 300)
	if exact > 1e-3 then
		local err = math.abs(Model.linToDb(v) - Model.linToDb(exact))
		if err > worst then worst = err; worstAt = d end
	end
end
check("distance: emitter curve within 0.5 dB of the formula (to -60 dB)", worst < 0.5, string.format("worst %.3f dB at %.1f studs (%.1f dB), %d points", worst, worstAt, Model.linToDb(Model.distanceGain(worstAt, 6, 300)), #keys))

-- shapes
local point = { kind = "point", radius = 0, blend = 0 }
local _, d0, e0 = Model.closest(point, Vector3.new(0, 0, 10), Vector3.zero)
check("point: distance and no envelop", near(d0, 10, 1e-9) and e0 == 0)

local sphere = { kind = "sphere", radius = 3, blend = 4 }
local _, ds, es = Model.closest(sphere, Vector3.new(0, 0, 10), Vector3.zero)
check("sphere: distance to the surface", near(ds, 7, 1e-9) and es == 0)
local _, dIn, eIn = Model.closest(sphere, Vector3.new(1, 0, 0), Vector3.zero)
check("sphere: inside = distance 0, full envelop", dIn == 0 and eIn == 1)

local line = { kind = "line", radius = 5, blend = 5 }
local a, b = Vector3.new(-80, 0, 0), Vector3.new(80, 0, 0)
local core, dl = Model.closest(line, Vector3.new(10, 0, 20), a, b)
check("line: closest point is the projection", near(core.X, 10, 1e-9) and near(dl, 15, 1e-9))
local coreEnd = Model.closest(line, Vector3.new(200, 0, 0), a, b)
check("line: clamps to the end", near(coreEnd.X, 80, 1e-9))
-- walking across the line: envelop rises and falls smoothly, no step bigger than the walk allows
local maxStep, prevE = 0, nil
for z = -20, 20, 0.1 do
	local _, _, e = Model.closest(line, Vector3.new(0, 0, z), a, b)
	if prevE then
		maxStep = math.max(maxStep, math.abs(e - prevE))
	end
	prevE = e
end
check("line: envelop changes smoothly across the river (0.1 stud steps)", maxStep < 0.05, string.format("largest step %.4f", maxStep))

local box = { kind = "box", radius = 0, blend = 4 }
local cf = CFrame.new(0, 0, 0)
local _, dBox, eBox = Model.closest(box, Vector3.new(0, 0, 12), Vector3.zero, nil, cf, Vector3.new(4, 4, 4))
check("box: distance to the face", near(dBox, 10, 1e-9) and eBox == 0)
local _, dBoxIn, eBoxIn = Model.closest(box, Vector3.new(1, 1, 1), Vector3.zero, nil, cf, Vector3.new(4, 4, 4))
check("box: inside = full envelop", dBoxIn == 0 and eBoxIn == 1)

-- stock emitter position for an enveloping source sits straight overhead at the minimum distance
local pos = Model.stockEmitterPosition(Vector3.new(0, 5, 0), Vector3.new(0, 5, 0), 0, 1)
check("stock emitter: overhead when enveloped", near(pos.X, 0, 1e-9) and pos.Y > 5 and near(pos.Z, 0, 1e-9))

-- headphone cues (default cue values, trim 0)
local p = { maxIldDb = 10, nearBoostDb = 1.5, shadowMinHz = 1800, behindShelfDb = -8, behindLevelDb = -2, trimDb = 0, itd = true, maxItdUs = 650 }
local front = Model.targets(Vector3.new(0, 0, -10), 0, p)
check("cues: front is centred", near(front.gL, front.gR, 1e-9) and front.itdL == 0 and front.itdR == 0)
local right = Model.targets(Vector3.new(10, 0, 0), 0, p)
check("cues: right = far left ear 11.5 dB down", near(Model.linToDb(right.gR) - Model.linToDb(right.gL), 11.5, 1e-6))
check("cues: right = left ear late by maxItdUs", near(right.itdL, 650e-6, 1e-9) and right.itdR == 0)
check("cues: right = left ear shadowed at shadowMinHz", near(math.exp(right.logCutL), 1800, 1e-6))
local left = Model.targets(Vector3.new(-10, 0, 0), 0, p)
check("cues: left mirrors right", near(left.gL, right.gR, 1e-9) and near(left.itdR, right.itdL, 1e-12))
local behind = Model.targets(Vector3.new(0, 0, 10), 0, p)
check("cues: behind = shelf cut and level drop", near(behind.shelfDb, -8, 1e-9) and near(Model.linToDb(behind.gL), -2, 1e-6))
local enveloped = Model.targets(Vector3.new(10, 0, 0), 1, p)
check("cues: full envelop = neutral", near(enveloped.gL, enveloped.gR, 1e-9) and enveloped.itdL == 0 and enveloped.shelfDb == 0)

-- occlusion
-- v0.1 wall numbers
local occP = { wallDb = 3, perStudDb = 1.5, baseDensity = 0.7, densityPower = 0.5, maxDb = 24, minHz = 500 }
local none = { Model.occlusion({}, occP) }
check("occlusion: no walls = no loss", none[1] == 0 and near(math.exp(none[2]), 20000, 1e-6))
local one = Model.occlusion({ { thickness = 1, density = 0.7 } }, occP)
local two = Model.occlusion({ { thickness = 1, density = 0.7 }, { thickness = 1, density = 0.7 } }, occP)
local dense = Model.occlusion({ { thickness = 1, density = 2.8 } }, occP)
check("occlusion: one plastic wall = wallDb + perStudDb", near(one, 4.5, 1e-9))
check("occlusion: more walls and denser walls cost more", two > one and dense > one)
local capped = Model.occlusion({ { thickness = 8, density = 7 }, { thickness = 8, density = 7 }, { thickness = 8, density = 7 } }, occP)
check("occlusion: capped at maxDb", capped == 24)
local concrete = { { thickness = 1, density = 2.4 } }
local oldDb, oldCut = Model.occlusion(concrete, occP)
check("occlusion v0.1: 1-stud concrete wall = 8.3 dB, 2.3 kHz (as measured: 8.6 dB, 2212 Hz)", near(oldDb, 8.33, 0.05) and near(math.exp(oldCut), 2300, 60),
	string.format("%.2f dB, %.0f Hz", oldDb, math.exp(oldCut)))
-- new defaults
local newP = { wallDb = 2, perStudDb = 1, baseDensity = 0.7, densityPower = 0.25, maxDb = 12, minHz = 1200 }
local newDb, newCut = Model.occlusion(concrete, newP)
check("occlusion new: 1-stud concrete wall about 4.1 dB, about 3.9 kHz", near(newDb, 4.08, 0.05) and near(math.exp(newCut), 3870, 150),
	string.format("%.2f dB, %.0f Hz", newDb, math.exp(newCut)))
local thick = { { thickness = 2, density = 2.4 }, { thickness = 2, density = 2.4 }, { thickness = 2, density = 2.4 } }
local capDb, capCut = Model.occlusion(thick, newP)
check("occlusion new: three thick walls stop at the 12 dB cap and the 1200 Hz floor", capDb == 12 and near(math.exp(capCut), 1200, 1e-6))
check("occlusion: cutoff falls as the loss grows", Model.occlusionCutoff(3, newP) > Model.occlusionCutoff(6, newP) and Model.occlusionCutoff(0, newP) == Model.LOG_MAX_HZ)

-- air absorption
check("air: 20 kHz at refDistance", near(math.exp(Model.airCutoff(6, 6, 300, 2500)), 20000, 1e-6))
check("air: minHz at maxDistance", near(math.exp(Model.airCutoff(300, 6, 300, 2500)), 2500, 1e-6))
check("air: off at 20000", Model.airCutoff(200, 6, 300, 20000) == Model.LOG_MAX_HZ)
check("air: log-linear in Hz, linear in distance", near(math.exp(Model.airCutoff(153, 6, 300, 2500)), math.sqrt(20000 * 2500), 1e-6))
local airMono, prevCut = true, math.huge
for d = 0, 320, 1 do
	local c = Model.airCutoff(d, 6, 300, 2500)
	if c > prevCut + 1e-12 then
		airMono = false
	end
	prevCut = c
end
check("air: cutoff never rises with distance", airMono)
local airTable = {}
for _, d in { 48, 96, 150, 200, 250 } do
	table.insert(airTable, string.format("%d: %.1f kHz", d, math.exp(Model.airCutoff(d, 6, 300, 2500)) / 1000))
end
print("      air cutoffs (default 2500 Hz): " .. table.concat(airTable, ", "))

-- reverb send against distance: total = direct + reverb, reverb = rRef x gain ^ power (rRef: reverb at refDistance)
local function totalDb(d: number, rRefDb: number, power: number): number
	local g = Model.distanceGain(d, 6, 300)
	local r = Model.dbToLin(rRefDb) * Model.reverbSend(g, power)
	return 10 * math.log10(g * g + r * r)
end
local function worstSlope(rRefDb: number, power: number): (number, number)
	local worst, at = math.huge, 0
	for d = 6, 200, 1 do
		local slope = (totalDb(d, rRefDb, power) - totalDb(d * 1.05, rRefDb, power)) / math.log(1.05, 2)
		if slope < worst then
			worst, at = slope, d
		end
	end
	return worst, at
end
check("reverb send: falls 6 x power dB per doubling", near(Model.linToDb(Model.reverbSend(0.5, 0.8)), -6.02 * 0.8, 0.01))
-- v0.1: sqrt send; in the old default room the reverb sat about 12.5 dB under the direct sound at 6 studs (fitted to
-- the distance check's 48-250 stud points; the 6-stud point itself is too close to the direct level to read well)
local oldWorst, oldAt = worstSlope(-12.5, 0.5)
check("reverb v0.1 reproduces the plateau (total slope under 4.5 dB per doubling before 200 studs)", oldWorst < 4.5, string.format("%.1f dB at %d studs", oldWorst, oldAt))
local okAll, worstAll = true, math.huge
for rRef = -30, 0, 2 do
	local w = worstSlope(rRef, 0.8)
	worstAll = math.min(worstAll, w)
	okAll = okAll and w >= 4.5
end
check("reverb power 0.8: total falls >= 4.5 dB per doubling to 200 studs, any room up to reverb = direct", okAll, string.format("worst %.2f dB", worstAll))

print(if failures == 0 then "all model checks passed" else failures .. " model check(s) failed")
if failures > 0 then
	error("model checks failed")
end
