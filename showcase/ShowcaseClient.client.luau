-- 3DAudioEnjin showcase: a Bacon Hair avatar walks a loop on the baseplate. Its footsteps come from its feet and a
-- gunshot from its right hand every few seconds while it walks. The panel on the left switches each source and every
-- module setting. The Bacon lives only on this client (it is cloned from ReplicatedStorage), so each player in a
-- server sees and hears their own copy.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local AudioEnjin = require(ReplicatedStorage:WaitForChild("3DAudioEnjin"))

local player = Players.LocalPlayer
local assets = ReplicatedStorage:WaitForChild("3DAudioEnjinShowcase")

-- Free Creator Store sounds, used by id.
local IDS = {
	footsteps = "rbxassetid://74849259058998", -- Footsteps Concrete Walking Loop
	gunshot = "rbxassetid://1905367471", -- Gun Shot
	walkAnim = "rbxassetid://507777826", -- default R15 walk
	idleAnim = "rbxassetid://507766388", -- default R15 idle
}
local SHOT_INTERVAL = 3 -- seconds between gunshots while the Bacon walks

-- the Bacon -------------------------------------------------------------------------------------------
local bacon = (assets:WaitForChild("Bacon") :: Model):Clone()
bacon.Parent = Workspace
local hum = bacon:WaitForChild("Humanoid") :: Humanoid
local hrp = bacon:WaitForChild("HumanoidRootPart") :: BasePart
local feet = hrp:WaitForChild("Feet") :: Attachment -- footsteps come from here
local hand = (bacon:WaitForChild("RightHand") :: BasePart):WaitForChild("Gunshot") :: Attachment -- gunshots from here

local audio = AudioEnjin.new({ occlusionIgnore = { bacon } })

-- showcase state -------------------------------------------------------------------------------------
local state = {
	markers = true,
	stress = {} :: { { handle: any, part: BasePart, phase: number, radius: number, speed: number, center: Vector3 } },
	frameDt = 1 / 60,
	walking = false, -- the Bacon is moving right now (both sources play only then)
	shots = 0,
	laps = 0,
	listener = "camera", -- "camera" or "character"
}

local COL_HP = Color3.fromRGB(60, 210, 110)
local COL_STOCK = Color3.fromRGB(255, 140, 40)
local COL_FADE = Color3.fromRGB(250, 230, 60)
local COL_OFF = Color3.fromRGB(120, 120, 130)

local markerFolder = Instance.new("Folder")
markerFolder.Name = "Markers"
markerFolder.Parent = Workspace

-- A source's marker is a label floating over the Bacon; its colour shows the path. `row` stacks the labels by their
-- own height, so they stay apart at any distance.
local function makeLabel(name: string, adornee: Instance, row: number): TextLabel
	local bb = Instance.new("BillboardGui")
	bb.Name = "Marker_" .. name
	bb.Size = UDim2.fromOffset(200, 24)
	bb.StudsOffsetWorldSpace = Vector3.new(0, 4.6, 0)
	bb.SizeOffset = Vector2.new(0, row)
	bb.MaxDistance = 150
	bb.AlwaysOnTop = true
	bb.Adornee = adornee
	bb.Parent = markerFolder
	local t = Instance.new("TextLabel")
	t.Size = UDim2.fromScale(1, 1)
	t.BackgroundTransparency = 1
	t.TextColor3 = COL_OFF
	t.TextStrokeTransparency = 0.2
	t.TextScaled = true
	t.Font = Enum.Font.GothamBold
	t.Text = name
	t.Parent = bb
	return t
end

-- sources ------------------------------------------------------------------------------------------------
type Source = { name: string, handle: any?, label: TextLabel, on: boolean, sync: (() -> ())? }
local sources: { Source } = {}

local function addSource(name: string, row: number): Source
	local s = { name = name, handle = nil, label = makeLabel(name, hrp, row), on = true, sync = nil }
	table.insert(sources, s)
	return s
end

local steps = addSource("Footsteps", 0)
local gun = addSource("Gunshots", 1)

-- footsteps: a loop from the Bacon's feet, alive only while he walks and the row is On
steps.sync = function()
	local want = steps.on and state.walking
	if want and steps.handle == nil then
		steps.handle = audio:play(IDS.footsteps, feet, { looping = true, priority = "normal" })
	elseif not want and steps.handle ~= nil then
		steps.handle:stop()
		steps.handle = nil
	end
end

-- gunshots: one shot from the right hand every SHOT_INTERVAL seconds while he walks; each shot is its own sound,
-- freed when it ends. Off stops new shots; a shot already sounding is stopped too.
task.spawn(function()
	while bacon.Parent do
		task.wait(SHOT_INTERVAL)
		if state.walking then
			state.shots += 1
			if gun.on then
				gun.handle = audio:play(IDS.gunshot, hand, { priority = "critical" })
			end
		end
	end
end)

-- walk and idle animations ----------------------------------------------------------------------------
local animator = hum:WaitForChild("Animator") :: Animator
local function loadAnim(id: string, priority: Enum.AnimationPriority): AnimationTrack
	local a = Instance.new("Animation")
	a.AnimationId = id
	local t = animator:LoadAnimation(a)
	t.Priority = priority
	t.Looped = true
	return t
end
local walkTrack = loadAnim(IDS.walkAnim, Enum.AnimationPriority.Movement)
local idleTrack = loadAnim(IDS.idleAnim, Enum.AnimationPriority.Idle)
idleTrack:Play()

-- patrol: a circle of waypoints on the baseplate, in front of the spawn ---------------------------------
local LOOP_CENTER = Vector3.new(0, 0, -36)
local LOOP_RADIUS = 24
local LOOP = {}
for i = 1, 16 do
	local a = (i - 1) / 16 * 2 * math.pi
	LOOP[i] = LOOP_CENTER + Vector3.new(math.sin(a) * LOOP_RADIUS, 0, math.cos(a) * LOOP_RADIUS)
end
hum.WalkSpeed = 9

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

bacon:PivotTo(CFrame.new(LOOP[1] + Vector3.new(0, hum.HipHeight + hrp.Size.Y / 2 + 0.2, 0)))

task.spawn(function()
	local i = 1
	while bacon.Parent do
		i = i % #LOOP + 1
		if i == 1 then
			state.laps += 1
		end
		local goal = LOOP[i]
		local t0 = os.clock()
		hum:MoveTo(goal)
		-- give up on a waypoint after 6 s (a player standing in the way), then go on to the next
		while flat(hrp.Position - goal).Magnitude > 2 and os.clock() - t0 < 6 do
			task.wait(0.05)
			hum:MoveTo(goal) -- MoveTo gives up after 8 s; keep it fresh
		end
	end
end)

-- stress test ------------------------------------------------------------------------------------------
local stressFolder = Instance.new("Folder")
stressFolder.Name = "StressMarkers"
stressFolder.Parent = Workspace

local function clearStress()
	for _, v in state.stress do
		v.handle:stop(0)
		v.part:Destroy()
	end
	table.clear(state.stress)
end

-- n moving footstep loops on rings 20 to 74 studs around `center`
local function spawnStress(n: number, center: Vector3)
	clearStress()
	for i = 1, n do
		local p = Instance.new("Part")
		p.Name = "Stress" .. i
		p.Size = Vector3.one * 0.8
		p.Shape = Enum.PartType.Ball
		p.Material = Enum.Material.Neon
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.CastShadow = false
		p.Parent = stressFolder
		local radius = 20 + (i % 7) * 9
		local phase = i * 2.399 -- golden angle spread
		p.Position = center + Vector3.new(math.sin(phase) * radius, 0, -math.cos(phase) * radius)
		local h = audio:play(IDS.footsteps, p, { looping = true, priority = "normal", volume = 0.12 })
		table.insert(state.stress, { handle = h, part = p, phase = phase, radius = radius, speed = 0.15 + (i % 5) * 0.05, center = center })
	end
end

-- footsteps and walk/idle follow the Bacon's real speed
local moving = false
RunService.Heartbeat:Connect(function(dt)
	state.frameDt = dt
	local speed = flat(hrp.AssemblyLinearVelocity).Magnitude
	local nowMoving = speed > 1.5
	if nowMoving ~= moving then
		moving = nowMoving
		if moving then
			walkTrack:Play(0.2)
			idleTrack:Stop(0.2)
		else
			walkTrack:Stop(0.25)
			idleTrack:Play(0.25)
		end
	end
	if moving then
		walkTrack:AdjustSpeed(speed / 12)
	end
	state.walking = moving
	steps.sync()
	for _, v in state.stress do
		v.phase += dt * v.speed
		v.part.Position = v.center + Vector3.new(math.sin(v.phase) * v.radius, 0, -math.cos(v.phase) * v.radius)
	end
end)

-- Source switch (panel "Source" rows). Footsteps follow their sync rule; gunshots stop spawning.
local function setSourceOn(src: Source, on: boolean)
	if src.on == on then
		return
	end
	src.on = on
	if src.sync then
		src.sync()
	elseif not on and src.handle and src.handle:isPlaying() then
		src.handle:stop()
	end
end

-- Listener: the camera (the default) or the player's head, as a top-down or isometric game would use.
local function applyListener()
	local head = player.Character and player.Character:FindFirstChild("Head")
	if state.listener == "character" and head and head:IsA("BasePart") then
		audio:setListener(head)
	else
		audio:setListener(nil)
	end
end
player.CharacterAdded:Connect(function(char)
	char:WaitForChild("Head")
	applyListener()
end)

-- panel -------------------------------------------------------------------------------------------------
local gui = Instance.new("ScreenGui")
gui.Name = "3DAudioEnjinShowcasePanel"
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Parent = player:WaitForChild("PlayerGui")

local COL_BG = Color3.fromRGB(28, 30, 36)
local COL_BTN = Color3.fromRGB(58, 62, 74)
local COL_ON = Color3.fromRGB(40, 140, 90)
local COL_ACT = Color3.fromRGB(70, 100, 170)
local COL_TEXT = Color3.fromRGB(235, 235, 240)

local function corner(i: Instance)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, 6)
	c.Parent = i
end

local function window(name: string, title: string, pos: UDim2, size: UDim2)
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.Position = pos
	frame.Size = size
	frame.BackgroundColor3 = COL_BG
	frame.BackgroundTransparency = 0.08
	frame.Parent = gui
	corner(frame)
	local header = Instance.new("TextButton")
	header.Name = "Header"
	header.Size = UDim2.new(1, 0, 0, 30)
	header.BackgroundColor3 = Color3.fromRGB(45, 48, 58)
	header.TextColor3 = COL_TEXT
	header.Font = Enum.Font.GothamBold
	header.TextSize = 16
	header.Text = title .. "   [ - ]"
	header.Parent = frame
	corner(header)
	local body = Instance.new("ScrollingFrame")
	body.Name = "Body"
	body.Position = UDim2.fromOffset(8, 36)
	body.Size = UDim2.new(1, -16, 1, -44)
	body.BackgroundTransparency = 1
	body.BorderSizePixel = 0
	body.ScrollBarThickness = 6
	body.AutomaticCanvasSize = Enum.AutomaticSize.Y
	body.CanvasSize = UDim2.new()
	body.Parent = frame
	local list = Instance.new("UIListLayout")
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, 4)
	list.Parent = body
	local collapsed = false
	header.MouseButton1Click:Connect(function()
		collapsed = not collapsed
		body.Visible = not collapsed
		frame.Size = if collapsed then UDim2.new(size.X, UDim.new(0, 30)) else size
		header.Text = title .. (if collapsed then "   [ + ]" else "   [ - ]")
	end)
	return frame, body
end

local _, body = window("Panel", "3DAudioEnjin showcase", UDim2.fromOffset(10, 10), UDim2.new(0, 330, 1, -20))

local order = 0
local function nextOrder(): number
	order += 1
	return order
end

local function label(parent: Instance, text: string, size: number?, mono: boolean?): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Size = UDim2.new(1, 0, 0, 0)
	l.AutomaticSize = Enum.AutomaticSize.Y
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.TextYAlignment = Enum.TextYAlignment.Top
	l.TextWrapped = true
	l.TextColor3 = COL_TEXT
	l.Font = if mono then Enum.Font.RobotoMono else Enum.Font.Gotham
	l.TextSize = size or 14
	l.Text = text
	l.LayoutOrder = nextOrder()
	l.Parent = parent
	return l
end

local function section(title: string, cellW: number?)
	local h = label(body, title, 15)
	h.Font = Enum.Font.GothamBold
	h.TextColor3 = Color3.fromRGB(170, 200, 255)
	local row = Instance.new("Frame")
	row.BackgroundTransparency = 1
	row.Size = UDim2.new(1, 0, 0, 0)
	row.AutomaticSize = Enum.AutomaticSize.Y
	row.LayoutOrder = nextOrder()
	row.Parent = body
	local grid = Instance.new("UIGridLayout")
	grid.CellSize = UDim2.fromOffset(cellW or 98, 32)
	grid.CellPadding = UDim2.fromOffset(4, 4)
	grid.SortOrder = Enum.SortOrder.LayoutOrder
	grid.Parent = row
	return row
end

local buttons: { [string]: TextButton } = {}
local handlers: { [string]: () -> () } = {}
local function button(row: Instance, id: string, text: string, onClick: () -> ()): TextButton
	local b = Instance.new("TextButton")
	b.Name = id
	b.Text = text
	b.BackgroundColor3 = COL_BTN
	b.TextColor3 = COL_TEXT
	b.Font = Enum.Font.GothamMedium
	b.TextSize = 14
	b.TextWrapped = true
	b.LayoutOrder = nextOrder()
	b.Parent = row
	corner(b)
	b.MouseButton1Click:Connect(onClick)
	buttons[id] = b
	handlers[id] = onClick
	return b
end

local refresh -- forward

local function toggleRow(title: string, idOn: string, idOff: string, set: (boolean) -> ())
	local row = section(title, 147)
	button(row, idOn, "On", function()
		set(true)
		refresh()
	end)
	button(row, idOff, "Off", function()
		set(false)
		refresh()
	end)
end

for _, src in sources do
	toggleRow("Source: " .. src.name, "SrcOn_" .. src.name, "SrcOff_" .. src.name, function(on)
		setSourceOn(src, on)
	end)
end
local baconLabel = label(body, "", 13)

toggleRow("Headphone mode (Off = stock Roblox audio)", "PhonesOn", "PhonesOff", function(on)
	audio:setHeadphoneMode(on)
end)
toggleRow("ITD (far ear hears it up to 0.65 ms later)", "ItdOn", "ItdOff", function(on)
	audio:setItd(on)
end)
toggleRow("Wall muffling (headphone voices; this place has no walls)", "WallsOn", "WallsOff", function(on)
	audio:setOcclusion(on)
end)
toggleRow("Room reverb (headphone voices)", "ReverbOn", "ReverbOff", function(on)
	audio:setReverb(on)
end)

local rowListener = section("Listener (where the ears are)", 147)
button(rowListener, "ListenerCamera", "Camera", function()
	state.listener = "camera"
	applyListener()
	refresh()
end)
button(rowListener, "ListenerCharacter", "Character", function()
	state.listener = "character"
	applyListener()
	refresh()
end)

local rowVoices = section("Headphone voices (pool size)", 147)
button(rowVoices, "VoicesDown", "Voices -", function()
	audio:setVoices(math.max(0, audio:getParams().voices - 1))
	refresh()
end)
button(rowVoices, "VoicesUp", "Voices +", function()
	audio:setVoices(math.min(64, audio:getParams().voices + 1))
	refresh()
end)
local voicesLabel = label(body, "", 13)

local rowMarkers = section("Markers (green = headphone, orange = stock, yellow = crossfading)", 147)
button(rowMarkers, "MarkersShow", "Show", function()
	state.markers = true
	refresh()
end)
button(rowMarkers, "MarkersHide", "Hide", function()
	state.markers = false
	refresh()
end)

local rowStress = section("Stress test (moving footstep loops around you)", 59)
for _, n in { 24, 48, 96, 192 } do
	button(rowStress, "Stress" .. n, tostring(n), function()
		local cam = Workspace.CurrentCamera.CFrame.Position
		spawnStress(n, Vector3.new(cam.X, 3, cam.Z))
		refresh()
	end)
end
button(rowStress, "StressClear", "Clear", function()
	clearStress()
	refresh()
end)
local stressLabel = label(body, "", 13, true)

local rowTune = section("Tuning (headphone mode)", 74)
local function tune(key: string, f: (number) -> number, lo: number, hi: number)
	return function()
		local v = audio:getParams()[key]
		audio:setParams({ [key] = math.clamp(f(v), lo, hi) })
		refresh()
	end
end
button(rowTune, "IldDown", "Side drop -", tune("maxIldDb", function(v) return v - 2 end, 0, 24))
button(rowTune, "IldUp", "Side drop +", tune("maxIldDb", function(v) return v + 2 end, 0, 24))
button(rowTune, "ShadowDown", "Shadow Hz -", tune("shadowMinHz", function(v) return v / 1.25 end, 400, 12000))
button(rowTune, "ShadowUp", "Shadow Hz +", tune("shadowMinHz", function(v) return v * 1.25 end, 400, 12000))
button(rowTune, "BehindMore", "Behind cut +", tune("behindShelfDb", function(v) return v - 2 end, -24, 0))
button(rowTune, "BehindLess", "Behind cut -", tune("behindShelfDb", function(v) return v + 2 end, -24, 0))
button(rowTune, "LevelDown", "Phones level -", tune("trimDb", function(v) return v - 1 end, -18, 12))
button(rowTune, "LevelUp", "Phones level +", tune("trimDb", function(v) return v + 1 end, -18, 12))
local tuneLabel = label(body, "", 13)

local rowReset = section("", 147)
button(rowReset, "ResetAll", "Reset everything", function()
	clearStress()
	setSourceOn(steps, true)
	setSourceOn(gun, true)
	audio:setHeadphoneMode(true)
	audio:setItd(true)
	audio:setOcclusion(true)
	audio:setReverb(true)
	audio:setVoices(AudioEnjin.Defaults.voices)
	state.listener = "camera"
	applyListener()
	local d = AudioEnjin.Defaults
	audio:setParams({ maxIldDb = d.maxIldDb, shadowMinHz = d.shadowMinHz, behindShelfDb = d.behindShelfDb, trimDb = d.trimDb })
	state.markers = true
	refresh()
end)

local hStatus = label(body, "Status", 15)
hStatus.Font = Enum.Font.GothamBold
hStatus.TextColor3 = Color3.fromRGB(170, 200, 255)
local statusLabel = label(body, "Ready. Walk around with WASD and listen to the Bacon. Headphones help.", 13)
statusLabel.Name = "Status"

local function setHighlight(id: string, on: boolean, color: Color3?)
	local b = buttons[id]
	if b then
		b.BackgroundColor3 = if on then (color or COL_ON) else COL_BTN
	end
end

function refresh()
	local p = audio:getParams()
	setHighlight("PhonesOn", p.headphoneMode)
	setHighlight("PhonesOff", not p.headphoneMode)
	setHighlight("ItdOn", p.itd)
	setHighlight("ItdOff", not p.itd)
	setHighlight("WallsOn", p.occlusion)
	setHighlight("WallsOff", not p.occlusion)
	setHighlight("ReverbOn", p.reverb)
	setHighlight("ReverbOff", not p.reverb)
	setHighlight("ListenerCamera", state.listener == "camera")
	setHighlight("ListenerCharacter", state.listener == "character")
	for _, src in sources do
		setHighlight("SrcOn_" .. src.name, src.on)
		setHighlight("SrcOff_" .. src.name, not src.on)
	end
	setHighlight("MarkersShow", state.markers)
	setHighlight("MarkersHide", not state.markers)
	for _, n in { 24, 48, 96, 192 } do
		setHighlight("Stress" .. n, #state.stress == n, COL_ACT)
	end
	tuneLabel.Text = string.format(
		"Side drop (far ear at 90 deg): %.0f dB\nHead shadow low-pass at 90 deg: %.0f Hz\nBehind high-shelf cut: %.0f dB\nHeadphone level trim: %+.0f dB\nITD: %s, max %.0f µs",
		p.maxIldDb, p.shadowMinHz, -p.behindShelfDb, p.trimDb, if p.itd then "On" else "Off", p.maxItdUs
	)
	markerFolder.Parent = if state.markers then Workspace else nil
	stressFolder.Parent = if state.markers then Workspace else nil
end

-- live readouts and marker colours, 5 times a second
local fpsFrames, fpsClock = 0, os.clock()
local fps = 60
RunService.RenderStepped:Connect(function()
	fpsFrames += 1
end)
task.spawn(function()
	while true do
		task.wait(0.2)
		local now = os.clock()
		fps = fpsFrames / (now - fpsClock)
		fpsFrames, fpsClock = 0, now
		local st = audio:getStats()
		local onPhones = {}
		local function colour(handle: any?): Color3
			if handle == nil or not handle:isPlaying() then
				return COL_OFF
			end
			local path = handle:getPath()
			return if path == "headphone" then COL_HP elseif path == "stock" then COL_STOCK else COL_FADE
		end
		for _, s in sources do
			local path = if not s.on then "off" elseif s.handle and s.handle:isPlaying() then s.handle:getPath() else "silent"
			s.label.TextColor3 = if s.on then colour(s.handle) else COL_OFF
			s.label.Text = s.name .. ": " .. path
			if path == "headphone" then
				table.insert(onPhones, s.name)
			end
		end
		if state.markers then
			for _, v in state.stress do
				v.part.Color = colour(v.handle)
			end
		end
		baconLabel.Text = string.format(
			"Bacon: %s, %d shots fired, laps %d", if state.walking then "walking" else "stopped", state.shots, state.laps
		)
		voicesLabel.Text = string.format(
			"Voices: %d. Now: %d headphone, %d stock, %d crossfading (of %d sounds).\nOn headphones: %s",
			audio:getParams().voices, st.headphone, st.stock, st.crossfading, st.sounds,
			if #onPhones > 0 then table.concat(onPhones, ", ") else "none of the Bacon's sources"
		)
		stressLabel.Text = string.format(
			"Stress voices: %d\nModule script time: %.3f ms/frame (avg %.3f)\nFrame: %.2f ms, %.0f fps; raycasts last frame: %d",
			#state.stress, st.frameMs, st.avgFrameMs, state.frameDt * 1000, fps, st.raycasts
		)
	end
end)

refresh()

-- For automated checks: runs a panel button's own handler, or reads the showcase state back.
local api = Instance.new("BindableFunction")
api.Name = "ShowcaseApi"
api.Parent = player
api.OnInvoke = function(cmd: string, ...)
	if cmd == "press" then
		local id = ...
		local h = handlers[id]
		if not h then
			error("no button " .. tostring(id))
		end
		h()
		return true
	elseif cmd == "stats" then
		return audio:getStats()
	elseif cmd == "params" then
		local p = audio:getParams()
		p.occlusionIgnore = nil
		return p
	elseif cmd == "scene" then
		local out = { walking = state.walking, shots = state.shots, laps = state.laps, baconPos = hrp.Position, listener = state.listener }
		for _, src in sources do
			out[src.name] = {
				on = src.on,
				playing = src.handle ~= nil and src.handle:isPlaying(),
				path = src.handle and src.handle:isPlaying() and src.handle:getPath() or nil,
			}
		end
		return out
	end
	error("unknown cmd " .. tostring(cmd))
end
