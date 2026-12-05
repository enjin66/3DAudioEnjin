--!strict
-- Wall detection for headphone voices: casts from the listener to the source, then back from the source,
-- to find each wall's entry and exit (its thickness) and its material density; then, if the line is blocked,
-- looks for a short way around the first wall (a doorway edge or a wall's end).
-- A ray that starts inside a part does not hit that part, so casting on from just past each hit finds the next wall.

local Workspace = game:GetService("Workspace")

local Model = require(script.Parent.Model)

local Occlusion = {}

local STEP = 0.02 -- studs past a hit before casting again

export type Hit = { inst: BasePart, dist: number, density: number }

-- Casts along from -> to, collecting up to maxHits hits; returns the hits and how many casts were spent.
-- skip(inst) excludes a hit (the source's own model) without counting it as a wall.
local function castAll(from: Vector3, to: Vector3, params: RaycastParams, maxHits: number, skip: (Instance) -> boolean): ({ Hit }, number)
	local hits: { Hit } = {}
	local delta = to - from
	local total = delta.Magnitude
	if total < 1e-3 then
		return hits, 0
	end
	local dir = delta / total
	local travelled = 0
	local casts = 0
	while #hits < maxHits and travelled < total and casts < maxHits * 2 do
		local origin = from + dir * travelled
		local result = Workspace:Raycast(origin, dir * (total - travelled), params)
		casts += 1
		if not result then
			break
		end
		local d = travelled + (result.Position - origin).Magnitude
		local inst = result.Instance
		if not skip(inst) then
			-- custom physical properties win; otherwise the hit material's density (this also covers Terrain)
			local custom = inst.CustomPhysicalProperties
			local density = if custom then custom.Density else PhysicalProperties.new(result.Material).Density
			table.insert(hits, { inst = inst :: BasePart, dist = d, density = density })
		end
		travelled = d + STEP
	end
	return hits, casts
end

-- Returns the walls between listener and source (thickness in studs, density in g/cm^3) and the casts spent.
function Occlusion.walls(listener: Vector3, source: Vector3, params: RaycastParams, maxWalls: number, skip: (Instance) -> boolean): ({ Model.Wall }, number)
	local fwd, c1 = castAll(listener, source, params, maxWalls, skip)
	if #fwd == 0 then
		return {}, c1
	end
	local back, c2 = castAll(source, listener, params, maxWalls, skip)
	local total = (source - listener).Magnitude
	local walls: { Model.Wall } = {}
	for _, h in fwd do
		-- the exit of this wall is where the backward ray entered the same part
		local thickness = 1
		for _, b in back do
			if b.inst == h.inst then
				thickness = math.max(0.05, (total - b.dist) - h.dist)
				break
			end
		end
		table.insert(walls, { thickness = thickness, density = h.density, dist = h.dist })
	end
	return walls, c1 + c2
end

-- Diffraction, cheaply: is there a clear bent path listener -> Q -> source, with Q in the middle of the first wall,
-- moved `radius` studs to the left, right or up? An open path means a doorway edge or a wall end is close to the
-- straight line. Stops at the first open path. Returns whether one was found and the casts spent (usually 1 or 2
-- per probe, 3 probes; more only when a cast hits the source's own model).
function Occlusion.aroundWall(listener: Vector3, source: Vector3, wallMid: number, radius: number, params: RaycastParams, skip: (Instance) -> boolean): (boolean, number)
	local delta = source - listener
	if delta.Magnitude < 1e-3 then
		return false, 0
	end
	local dir = delta.Unit
	local right = dir:Cross(Vector3.yAxis)
	right = if right.Magnitude > 1e-3 then right.Unit else Vector3.xAxis
	local up = right:Cross(dir).Unit
	local mid = listener + dir * wallMid
	local casts = 0
	for _, offset in { right, -right, up } do
		local q = mid + offset * radius
		local h1, c1 = castAll(listener, q, params, 1, skip)
		casts += c1
		if #h1 == 0 then
			local h2, c2 = castAll(q, source, params, 1, skip)
			casts += c2
			if #h2 == 0 then
				return true, casts
			end
		end
	end
	return false, casts
end

return Occlusion
