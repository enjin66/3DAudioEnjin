--!nonstrict
-- 3DAudioEnjin: headphone-mode 3D audio for Roblox, on the engine's Audio API (AudioPlayer, Wire, AudioEmitter ...).
--
-- Every sound has a stock path (AudioEmitter -> AudioListener, with the engine's Acoustic Simulation) and, while it
-- ranks in the top `voices`, a headphone path from a pool of pre-built chains: per-ear level, a far-ear low-pass
-- (head shadow), a high-shelf cut for sounds behind, a far-ear delay (ITD), raycast wall muffling and a send to a
-- shared reverb. Sounds move between the two paths with a short crossfade. The listener is the camera unless
-- setListener() names a part or attachment. See API.md for the full API.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local Workspace = game:GetService("Workspace")

local Model = require(script.Model)
local Chain = require(script.Chain)
local Occlusion = require(script.Occlusion)

local AudioEnjin = {}
AudioEnjin.__index = AudioEnjin
AudioEnjin.Model = Model
AudioEnjin.VERSION = "0.3.0"

AudioEnjin.Priority = table.freeze({ critical = 100, normal = 50, ambient = 10 })

-- Every config key and its default. AudioEnjin.new(config) accepts any subset; an unknown key is an error.
AudioEnjin.Defaults = table.freeze({
	headphoneMode = true, -- false: every sound uses the stock path
	voices = 12, -- sounds on the headphone path at once
	spareVoices = 3, -- extra chains so a hand-over never waits for one to fade out
	-- headphone cues
	maxIldDb = 10, -- far-ear level drop at 90 degrees
	nearBoostDb = 1.5, -- near-ear lift at 90 degrees
	shadowMinHz = 1800, -- far-ear low-pass cutoff at 90 degrees
	behindShelfDb = -8, -- high-shelf gain for a sound straight behind
	behindShelfHz = 4000,
	behindLevelDb = -2, -- level change for a sound straight behind
	trimDb = 1.7, -- headphone path level against the stock path (measured: mean over 8 directions matches)
	itd = true, -- interaural time difference on the far ear
	maxItdUs = 650, -- ITD at 90 degrees, microseconds
	itdRampS = 0.02, -- how long the engine glides between delay writes
	smoothing = 0.05, -- cue smoothing time constant, seconds
	-- distance
	refDistance = 6, -- studs at full level; per-sound override in play() options
	maxDistance = 300, -- studs where the level reaches 0; per-sound override
	airAbsorptionHz = 2500, -- low-pass cutoff at maxDistance (20 kHz at refDistance); 20000 turns it off. Both paths
	reverbDistancePower = 0.8, -- reverb send = distance gain ^ this (v0.1: 0.5); total falls >= 6 x this dB per doubling
	-- voice pool
	crossfade = 0.08, -- seconds for a hand-over between paths
	rankInterval = 0.1, -- seconds between rankings
	hysteresisDb = 3, -- a sound on the headphone path keeps it unless another beats it by this much
	-- wall muffling (headphone path; the stock path gets the engine's Acoustic Simulation)
	occlusion = true,
	raysPerFrame = 24, -- raycast budget per frame across all headphone voices
	maxWalls = 3, -- walls counted per check
	wallDb = 2, -- level drop per wall (v0.1: 3)
	perStudDb = 1, -- extra drop per stud of wall thickness
	baseDensity = 0.7, -- density (g/cm^3) at which a wall costs wallDb + perStudDb x thickness
	densityPower = 0.25, -- a wall's cost scales with (density / baseDensity) ^ this (v0.1: 0.5)
	maxOcclusionDb = 12,
	occlusionMinHz = 1200, -- low-pass cutoff at maxOcclusionDb
	diffractionRadius = 3, -- studs around the first wall to look for a way past it; 0 turns it off
	diffractionDb = 2.5, -- loss when a way around the wall is found (it replaces the wall's loss when lower)
	occlusionSmoothing = 0.1, -- seconds
	occlusionIgnore = {} :: { Instance }, -- never count these as walls (characters are always ignored)
	-- reverb (headphone path)
	reverb = true,
	-- stock path
	acousticSimulation = true, -- AcousticSimulationEnabled on our emitters and listener
	interactionGroup = "3DAudioEnjin", -- keeps our emitters and listener apart from the game's own
	parent = nil :: Instance?, -- where the module's audio instances live; default SoundService
})

-- Room reverb parameters. setRoom() sets the default room; addReverbZone() overrides it inside a part's box.
-- The default room is the outdoors: quiet, short and dark, so a far sound keeps fading instead of turning into a wash.
AudioEnjin.DefaultRoom = table.freeze({
	sendDb = -22, -- reverb send level for a sound at refDistance
	decayTime = 0.8, -- seconds
	density = 1,
	diffusion = 1,
	earlyDelay = 0.015,
	lateDelay = 0.025,
	highCutHz = 6000,
	decayRatio = 0.5,
})

-- Frames a chain runs silent, wire connected, before its fade-in and after its fade-out. A fader on an idle chain
-- applies its first gain as a hard step, and a wire cut lands before the fader has reached 0; both click.
local WAKE_FRAMES = 2
local ROOM_KEYS = { "sendDb", "decayTime", "density", "diffusion", "earlyDelay", "lateDelay", "highCutHz", "decayRatio" }
local TUNABLE = {
	maxIldDb = true, nearBoostDb = true, shadowMinHz = true, behindShelfDb = true, behindShelfHz = true,
	behindLevelDb = true, trimDb = true, maxItdUs = true, itdRampS = true, smoothing = true, refDistance = true,
	maxDistance = true, crossfade = true, rankInterval = true, hysteresisDb = true, raysPerFrame = true,
	maxWalls = true, wallDb = true, perStudDb = true, baseDensity = true, maxOcclusionDb = true,
	occlusionMinHz = true, occlusionSmoothing = true, airAbsorptionHz = true, reverbDistancePower = true,
	densityPower = true, diffractionRadius = true, diffractionDb = true,
}

local function check(cond: any, msg: string)
	if not cond then
		error("[3DAudioEnjin] " .. msg, 3)
	end
end

local function resolvePriority(p: any): number
	if type(p) == "number" then
		return p
	end
	local n = AudioEnjin.Priority[p]
	check(n ~= nil, `unknown priority {tostring(p)}: use a number or "critical", "normal", "ambient"`)
	return n
end

local function positionOf(src: any): Vector3
	if typeof(src) == "Vector3" then
		return src
	elseif src:IsA("Attachment") then
		return src.WorldPosition
	else
		return src.Position
	end
end

local function checkSource(src: any, what: string)
	check(
		typeof(src) == "Vector3" or (typeof(src) == "Instance" and (src:IsA("BasePart") or src:IsA("Attachment"))),
		`{what} must be a BasePart, an Attachment or a Vector3 (got {typeof(src)})`
	)
end

-- The model that owns a source (an enemy's body); its parts never count as walls between it and the listener.
local function skipRootOf(src: any): Instance?
	if typeof(src) ~= "Instance" then
		return nil
	end
	local part = if src:IsA("Attachment") then src.Parent else src
	if part == nil then
		return nil
	end
	return part:FindFirstAncestorOfClass("Model") or part
end

type Sound = {
	id: number,
	owner: any,
	player: AudioPlayer,
	ownsPlayer: boolean,
	shape: Model.Shape,
	srcA: any,
	srcB: any,
	boxPart: BasePart?,
	priority: number,
	volume: number,
	refDistance: number,
	maxDistance: number,
	gate: AudioFader,
	air: AudioFilter, -- stock path air absorption
	emitter: AudioEmitter,
	anchor: Attachment?,
	skipRoot: Instance?,
	mix: number,
	target: string,
	chain: any?,
	fresh: boolean,
	wake: number, -- frames left before a newly assigned chain starts its fade-in
	settle: number, -- frames a faded-out chain has sat silent; it is released after WAKE_FRAMES
	pendingPlay: boolean,
	fade: number,
	fadeRate: number,
	stopping: boolean,
	dead: boolean,
	-- per-frame state
	core: Vector3,
	surfaceDist: number,
	envelop: number,
	distGain: number,
	airLogCut: number,
	lastAirLog: number,
	audibility: number,
	occDb: number,
	occLogCut: number,
	occTargetDb: number,
	occTargetCut: number,
	lastGate: number,
	endedConn: RBXScriptConnection?,
}

local Handle = {}
Handle.__index = Handle

function AudioEnjin.new(config: { [string]: any }?)
	local cfg = table.clone(AudioEnjin.Defaults) :: any
	for k, v in (config or {}) :: { [string]: any } do
		check(AudioEnjin.Defaults[k] ~= nil or k == "parent", `unknown config key "{k}"`)
		cfg[k] = v
	end
	cfg.occlusionIgnore = table.clone(cfg.occlusionIgnore)
	check(cfg.voices >= 0 and cfg.voices <= 64, "voices must be 0..64")
	check(cfg.refDistance > 0 and cfg.maxDistance > cfg.refDistance, "need 0 < refDistance < maxDistance")
	check(RunService:IsClient(), "3DAudioEnjin runs on the client (a LocalScript)")

	local root = Instance.new("Folder")
	root.Name = "3DAudioEnjin"
	root.Parent = cfg.parent or SoundService
	local chainsFolder = Instance.new("Folder")
	chainsFolder.Name = "Chains"
	chainsFolder.Parent = root
	local soundsFolder = Instance.new("Folder")
	soundsFolder.Name = "Sounds"
	soundsFolder.Parent = root

	local node = Chain.node
	local wire = Chain.wire
	local output = node("AudioDeviceOutput", "Output", root, {})
	local hpBus = node("AudioFader", "HeadphoneBus", root, { Volume = 1 })
	local stockBus = node("AudioFader", "StockBus", root, { Volume = 1 })
	wire(hpBus, output)
	wire(stockBus, output)

	-- parented to the camera in _step, or to the listener anchor after setListener() (AudioListener.PositionType is
	-- documented but not enabled in the engine yet)
	local listener = node("AudioListener", "3DAudioEnjinListener", root, {
		AudioInteractionGroup = cfg.interactionGroup,
		AcousticSimulationEnabled = cfg.acousticSimulation,
	})
	wire(listener, stockBus)

	-- Shared reverb: two reverbs with slightly different delays feed the left and right ears, so the room
	-- sounds wide instead of sitting in the middle of the head.
	local reverbIn = node("AudioFader", "ReverbIn", root, { Volume = 1 })
	local reverbOut = node("AudioFader", "ReverbOut", root, { Volume = if cfg.reverb then 1 else 0 })
	local reverbMix = node("AudioChannelMixer", "ReverbMix", root, { Layout = Enum.AudioChannelLayout.Stereo })
	local function reverbNode(side: string): AudioReverb
		local r = node("AudioReverb", "Reverb" .. side, root, { DryLevel = -80, WetLevel = 0 })
		wire(reverbIn, r)
		wire(r, reverbMix, if side == "L" then "Left" else "Right")
		return r
	end
	local reverbL, reverbR = reverbNode("L"), reverbNode("R")
	wire(reverbMix, reverbOut)
	wire(reverbOut, output)

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude

	local self = setmetatable({
		cfg = cfg,
		root = root,
		chainsFolder = chainsFolder,
		soundsFolder = soundsFolder,
		output = output,
		hpBus = hpBus,
		stockBus = stockBus,
		listener = listener,
		listenerTarget = nil :: (BasePart | Attachment)?, -- nil: the camera
		listenerAnchor = nil :: Attachment?, -- made by the first setListener() call
		reverbIn = reverbIn,
		reverbOut = reverbOut,
		reverbL = reverbL,
		reverbR = reverbR,
		chains = {} :: { any },
		sounds = {} :: { Sound },
		nextId = 0,
		rankClock = math.huge, -- forces a ranking on the first frame
		needRank = false,
		occCursor = 1,
		rayParams = params,
		filterClock = math.huge,
		room = table.clone(AudioEnjin.DefaultRoom),
		roomNow = table.clone(AudioEnjin.DefaultRoom),
		zones = {} :: { { part: BasePart, room: { [string]: number } } },
		reverbMixNow = if cfg.reverb then 1 else 0,
		stats = { frameMs = 0, avgMs = 0, casts = 0 },
		destroyed = false,
		renderName = "3DAudioEnjin_" .. tostring(math.random(1, 1e9)),
	}, AudioEnjin)

	self:_fitPool()
	self:_applyRoom(self.roomNow)
	RunService:BindToRenderStep(self.renderName, Enum.RenderPriority.Camera.Value + 1, function(dt)
		self:_step(dt)
	end)
	return self
end

-- pool -------------------------------------------------------------------------------------------

function AudioEnjin:_poolSize(): number
	local cfg = self.cfg
	return if cfg.voices == 0 then 0 else cfg.voices + cfg.spareVoices
end

function AudioEnjin:_fitPool()
	local want = self:_poolSize()
	while #self.chains < want do
		table.insert(self.chains, Chain.new(#self.chains + 1, self.chainsFolder, self.hpBus, self.reverbIn, self.cfg.behindShelfHz, self.cfg.itdRampS))
	end
	-- chains are never destroyed before destroy(): lowering `voices` just leaves the extra ones idle
end

function AudioEnjin:_freeChain(): any?
	local want = self:_poolSize()
	for i = 1, math.min(want, #self.chains) do
		local c = self.chains[i]
		if c.owner == nil then
			return c
		end
	end
	return nil
end

-- public API -------------------------------------------------------------------------------------

-- Plays a sound. sound: an asset id ("rbxassetid://..." or a number) or an AudioPlayer you own.
-- source: a BasePart, Attachment or Vector3 (a part or attachment is followed as it moves).
-- options: priority, volume, looping, playbackSpeed, refDistance, maxDistance, shape ("point", "sphere", "line",
-- "box"), radius, to (line end), blend.
function AudioEnjin:play(sound: any, source: any, options: { [string]: any }?)
	check(not self.destroyed, "play() after destroy()")
	local o: { [string]: any } = options or {}
	for k in o do
		check(
			k == "priority" or k == "volume" or k == "looping" or k == "playbackSpeed" or k == "refDistance"
				or k == "maxDistance" or k == "shape" or k == "radius" or k == "to" or k == "blend",
			`unknown play() option "{k}"`
		)
	end
	local kind = o.shape or "point"
	check(kind == "point" or kind == "sphere" or kind == "line" or kind == "box", `unknown shape "{tostring(kind)}"`)
	checkSource(source, "source")
	local radius = 0
	local boxPart: BasePart? = nil
	if kind == "sphere" or kind == "line" then
		check(type(o.radius) == "number" and o.radius >= 0, `shape "{kind}" needs options.radius (studs)`)
		radius = o.radius
	end
	if kind == "line" then
		check(o.to ~= nil, `shape "line" needs options.to (the second end: BasePart, Attachment or Vector3)`)
		checkSource(o.to, "options.to")
	end
	if kind == "box" then
		check(typeof(source) == "Instance" and source:IsA("BasePart"), `shape "box" needs a BasePart source (its CFrame and Size are the box)`)
		boxPart = source
	end
	local blend = o.blend
	if blend == nil then
		blend = if kind == "point" then 0 elseif kind == "box" then 4 else math.max(4, radius)
	end

	local player: AudioPlayer
	local ownsPlayer = false
	if typeof(sound) == "Instance" then
		check(sound:IsA("AudioPlayer"), "sound must be an asset id or an AudioPlayer")
		player = sound :: AudioPlayer
	else
		check(type(sound) == "string" or type(sound) == "number", "sound must be an asset id or an AudioPlayer")
		local asset = if type(sound) == "number" then "rbxassetid://" .. tostring(sound) else sound
		player = Instance.new("AudioPlayer")
		player.Name = "Player"
		player.Asset = asset
		player.Looping = o.looping == true
		player.PlaybackSpeed = o.playbackSpeed or 1
		ownsPlayer = true
	end

	self.nextId += 1
	local folder = Instance.new("Folder")
	folder.Name = "Sound" .. self.nextId
	folder.Parent = self.soundsFolder
	if ownsPlayer then
		player.Parent = folder
	end
	local cfg = self.cfg
	local refD = o.refDistance or cfg.refDistance
	local maxD = o.maxDistance or cfg.maxDistance
	check(refD > 0 and maxD > refD, "need 0 < refDistance < maxDistance")

	local gate = Chain.node("AudioFader", "StockGate", folder, { Volume = 0 })
	-- An emitter sounds from its parent's position (AudioEmitter.PositionType is not enabled in the engine yet):
	-- a point on a part or attachment lives under it, everything else under an anchor attachment we move.
	local emitter = Chain.node("AudioEmitter", "3DAudioEnjinEmitter", folder, {
		AudioInteractionGroup = cfg.interactionGroup,
		AcousticSimulationEnabled = cfg.acousticSimulation,
		DistanceAttenuationMode = Enum.DistanceAttenuationMode.Custom, -- the curve below is used only in Custom mode
	})
	emitter:SetDistanceAttenuation(Model.distanceCurve(refD, maxD))
	-- the engine's Acoustic Simulation has no air absorption, so the stock path gets the same low-pass as the chains.
	-- It sits before the gate so it always runs on live audio: placed after the gate, it woke from silence on the
	-- first hand-over to the stock path and clicked (capture: 12 dB worse than any other switch).
	local air = Chain.node("AudioFilter", "AirLowPass", folder, { FilterType = Enum.AudioFilterType.Lowpass12dB, Frequency = 20000 })
	Chain.wire(player, air)
	Chain.wire(air, gate)
	Chain.wire(gate, emitter)

	local anchor: Attachment? = nil
	if kind == "point" and typeof(source) == "Instance" then
		emitter.Parent = source
	else
		local a = Instance.new("Attachment")
		a.Name = "3DAudioEnjinAnchor" .. self.nextId
		a.WorldPosition = positionOf(source)
		a.Parent = Workspace.Terrain
		emitter.Parent = a
		anchor = a
	end

	local s: Sound = {
		id = self.nextId,
		owner = self,
		player = player,
		ownsPlayer = ownsPlayer,
		shape = { kind = kind, radius = radius, blend = blend },
		srcA = source,
		srcB = o.to,
		boxPart = boxPart,
		priority = resolvePriority(o.priority or "normal"),
		volume = o.volume or 1,
		refDistance = refD,
		maxDistance = maxD,
		gate = gate,
		air = air,
		emitter = emitter,
		anchor = anchor,
		skipRoot = skipRootOf(source),
		mix = 0,
		target = "stock",
		chain = nil,
		fresh = true,
		wake = 0,
		settle = 0,
		-- Play() waits for the first frame, after the sound has its path, so no onset is lost on a muted gate
		pendingPlay = not player.IsPlaying,
		fade = 1,
		fadeRate = 0,
		stopping = false,
		dead = false,
		core = positionOf(source),
		surfaceDist = 0,
		envelop = 0,
		distGain = 0,
		airLogCut = Model.LOG_MAX_HZ,
		lastAirLog = -1,
		audibility = 0,
		occDb = 0,
		occLogCut = Model.LOG_MAX_HZ,
		occTargetDb = 0,
		occTargetCut = Model.LOG_MAX_HZ,
		lastGate = -1,
		endedConn = nil,
	}
	;(s :: any).folder = folder
	if ownsPlayer and not player.Looping then
		s.endedConn = player.Ended:Connect(function()
			self:_kill(s)
		end)
	end
	table.insert(self.sounds, s)
	self.needRank = true
	return setmetatable({ _s = s, player = player }, Handle)
end

function AudioEnjin:setHeadphoneMode(on: boolean)
	self.cfg.headphoneMode = on == true
	self.needRank = true
end

function AudioEnjin:getHeadphoneMode(): boolean
	return self.cfg.headphoneMode
end

function AudioEnjin:setItd(on: boolean)
	self.cfg.itd = on == true
end

function AudioEnjin:setOcclusion(on: boolean)
	self.cfg.occlusion = on == true
end

function AudioEnjin:setReverb(on: boolean)
	self.cfg.reverb = on == true
end

function AudioEnjin:setVoices(n: number)
	check(type(n) == "number" and n >= 0 and n <= 64, "voices must be 0..64")
	self.cfg.voices = math.floor(n)
	self:_fitPool()
	self.needRank = true
end

-- Puts the listener (both paths) on a part or attachment instead of the camera; nil puts it back on the camera.
-- The target's LookVector is the front and its RightVector the right ear. Its position and orientation are read
-- every frame; if it leaves the Workspace (a character that respawned), the listener stays where it was last seen.
function AudioEnjin:setListener(target: (BasePart | Attachment)?)
	check(not self.destroyed, "setListener() after destroy()")
	check(
		target == nil or (typeof(target) == "Instance" and (target:IsA("BasePart") or target:IsA("Attachment"))),
		`setListener needs a BasePart, an Attachment or nil (got {typeof(target)})`
	)
	self.listenerTarget = target
	if target == nil then
		return -- _step moves the AudioListener back to the camera
	end
	if self.listenerAnchor == nil then
		-- the AudioListener lives under an attachment we move, so it survives the target being destroyed
		local a = Instance.new("Attachment")
		a.Name = "3DAudioEnjinListenerAnchor"
		a.Parent = Workspace.Terrain
		self.listenerAnchor = a
	end
	self.listener.Parent = self.listenerAnchor
end

-- Changes tuning numbers live (keys as in AudioEnjin.Defaults). Unknown or non-numeric keys are errors.
function AudioEnjin:setParams(changes: { [string]: number })
	for k, v in changes do
		check(TUNABLE[k], `"{k}" is not a tunable number (see AudioEnjin.Defaults)`)
		check(type(v) == "number", `"{k}" must be a number`)
	end
	for k, v in changes do
		self.cfg[k] = v
	end
end

function AudioEnjin:getParams(): { [string]: any }
	return table.clone(self.cfg)
end

local function checkRoom(room: { [string]: number })
	for k, v in room do
		check(AudioEnjin.DefaultRoom[k] ~= nil, `unknown room key "{k}"`)
		check(type(v) == "number", `room "{k}" must be a number`)
	end
end

-- Sets the reverb used outside every zone. Missing keys keep their current value.
function AudioEnjin:setRoom(room: { [string]: number })
	checkRoom(room)
	for k, v in room do
		self.room[k] = v
	end
end

-- Inside part's box (its CFrame and Size), the listener hears `room` (missing keys come from the default room).
-- The smallest containing zone wins. Returns a zone with :destroy().
function AudioEnjin:addReverbZone(part: BasePart, room: { [string]: number })
	check(typeof(part) == "Instance" and part:IsA("BasePart"), "addReverbZone needs a BasePart")
	checkRoom(room)
	local zone = { part = part, room = room }
	table.insert(self.zones, zone)
	return {
		destroy = function()
			local i = table.find(self.zones, zone)
			if i then
				table.remove(self.zones, i)
			end
		end,
	}
end

function AudioEnjin:getStats()
	local hp, stock, fading = 0, 0, 0
	for _, s in self.sounds do
		if s.chain and s.mix >= 1 then
			hp += 1
		elseif s.mix <= 0 then
			stock += 1
		else
			fading += 1
		end
	end
	local used = 0
	for _, c in self.chains do
		if c.owner then
			used += 1
		end
	end
	return {
		sounds = #self.sounds,
		headphone = hp,
		stock = stock,
		crossfading = fading,
		chainsUsed = used,
		chainsBuilt = #self.chains,
		frameMs = self.stats.frameMs,
		avgFrameMs = self.stats.avgMs,
		raycasts = self.stats.casts,
	}
end

-- The module's mix buses, for metering (wire an AudioAnalyzer to them). Do not rewire them.
function AudioEnjin:getBuses()
	return { headphone = self.hpBus, stock = self.stockBus, reverb = self.reverbOut, output = self.output }
end

function AudioEnjin:destroy()
	if self.destroyed then
		return
	end
	self.destroyed = true
	RunService:UnbindFromRenderStep(self.renderName)
	for _, s in table.clone(self.sounds) do
		self:_kill(s)
	end
	self.listener:Destroy() -- it lives under the camera or the listener anchor
	if self.listenerAnchor then
		self.listenerAnchor:Destroy()
	end
	self.root:Destroy()
end

-- handles ----------------------------------------------------------------------------------------

-- Fades the sound out (default 0.05 s) and frees it. An AudioPlayer you passed in is stopped, not destroyed.
function Handle:stop(fadeSeconds: number?)
	local s: Sound = self._s
	if s.dead or s.stopping then
		return
	end
	s.stopping = true
	local f = fadeSeconds or 0.05
	if f <= 0 then
		s.owner:_kill(s)
	else
		s.fadeRate = 1 / f
	end
end

function Handle:setPriority(p: any)
	self._s.priority = resolvePriority(p)
	self._s.owner.needRank = true
end

function Handle:setVolume(v: number)
	check(type(v) == "number" and v >= 0, "volume must be a number >= 0")
	self._s.volume = v
end

-- Moves the sound to a new source (BasePart, Attachment or Vector3). For a line, this is the first end.
function Handle:setSource(source: any)
	checkSource(source, "source")
	local s: Sound = self._s
	check(s.shape.kind ~= "box", "a box sound's source is its part")
	s.srcA = source
	s.skipRoot = skipRootOf(source)
	if s.anchor == nil then
		-- a point that followed an instance: give it an anchor so any source type works from now on
		local a = Instance.new("Attachment")
		a.Name = "3DAudioEnjinAnchor" .. s.id
		a.Parent = Workspace.Terrain
		s.anchor = a
	end
	if s.shape.kind == "point" and typeof(source) == "Instance" then
		s.emitter.Parent = source
	else
		s.emitter.Parent = s.anchor
	end
end

-- "headphone", "stock", "crossfading" or "stopped"
function Handle:getPath(): string
	local s: Sound = self._s
	if s.dead then
		return "stopped"
	elseif s.chain and s.mix >= 1 then
		return "headphone"
	elseif s.mix <= 0 then
		return "stock"
	end
	return "crossfading"
end

function Handle:isPlaying(): boolean
	return not self._s.dead
end

-- Debug readings for this sound.
function Handle:getInfo()
	local s: Sound = self._s
	return {
		path = self:getPath(),
		mix = s.mix,
		priority = s.priority,
		distance = s.surfaceDist,
		envelop = s.envelop,
		audibilityDb = Model.linToDb(s.audibility),
		occlusionDb = s.occDb,
		occlusionHz = math.exp(s.occLogCut),
		airHz = math.exp(s.airLogCut),
	}
end

-- per frame --------------------------------------------------------------------------------------

function AudioEnjin:_kill(s: Sound)
	if s.dead then
		return
	end
	s.dead = true
	if s.chain then
		s.chain:release()
		s.chain = nil
	end
	if s.endedConn then
		s.endedConn:Disconnect()
	end
	s.player:Stop()
	if s.anchor then
		s.anchor:Destroy()
	end
	;(s :: any).folder:Destroy() -- gate, our wires and an owned player
	s.emitter:Destroy()
	local i = table.find(self.sounds, s)
	if i then
		table.remove(self.sounds, i)
	end
end

function AudioEnjin:_geometry(s: Sound, listenerPos: Vector3)
	local a = positionOf(s.srcA)
	local core, surfaceDist, envelop
	if s.shape.kind == "box" then
		local part = s.boxPart :: BasePart
		core, surfaceDist, envelop = Model.closest(s.shape, listenerPos, a, nil, part.CFrame, part.Size)
	elseif s.shape.kind == "line" then
		core, surfaceDist, envelop = Model.closest(s.shape, listenerPos, a, positionOf(s.srcB))
	else
		core, surfaceDist, envelop = Model.closest(s.shape, listenerPos, a)
	end
	s.core, s.surfaceDist, s.envelop = core, surfaceDist, envelop
	s.distGain = Model.distanceGain(surfaceDist, s.refDistance, s.maxDistance)
	s.airLogCut = Model.airCutoff(surfaceDist, s.refDistance, s.maxDistance, self.cfg.airAbsorptionHz)
	local playing = (s.player.IsPlaying or s.pendingPlay) and not s.stopping
	s.audibility = if playing then s.volume * s.player.Volume * s.distGain * Model.dbToLin(-s.occDb) else 0
	if s.anchor then
		local pos = if s.shape.kind == "point" then a else Model.stockEmitterPosition(listenerPos, core, surfaceDist, envelop)
		if (s.anchor.WorldPosition - pos).Magnitude > 0.01 then
			s.anchor.WorldPosition = pos
		end
	end
end

function AudioEnjin:_rank()
	local cfg = self.cfg
	local hyst = Model.dbToLin(cfg.hysteresisDb)
	local list = {}
	for _, s in self.sounds do
		if s.audibility > 1e-4 then
			table.insert(list, s)
		else
			s.target = "stock"
		end
	end
	table.sort(list, function(x, y)
		if x.priority ~= y.priority then
			return x.priority > y.priority
		end
		local sx = x.audibility * (if x.target == "headphone" then hyst else 1)
		local sy = y.audibility * (if y.target == "headphone" then hyst else 1)
		if sx ~= sy then
			return sx > sy
		end
		return x.id < y.id
	end)
	local n = if cfg.headphoneMode then cfg.voices else 0
	for i, s in list do
		s.target = if i <= n then "headphone" else "stock"
	end
end

function AudioEnjin:_occlusionCheck(s: Sound, listenerPos: Vector3): number
	local cfg = self.cfg
	local skipRoot = s.skipRoot
	local function skip(inst)
		return skipRoot ~= nil and (inst == skipRoot or inst:IsDescendantOf(skipRoot))
	end
	local walls, casts = Occlusion.walls(listenerPos, s.core, self.rayParams, cfg.maxWalls, skip)
	local p: Model.OcclusionParams = {
		wallDb = cfg.wallDb,
		perStudDb = cfg.perStudDb,
		baseDensity = cfg.baseDensity,
		densityPower = cfg.densityPower,
		maxDb = cfg.maxOcclusionDb,
		minHz = cfg.occlusionMinHz,
	}
	local db = Model.wallLoss(walls, p)
	if db > cfg.diffractionDb and cfg.diffractionRadius > 0 then
		local first = walls[1]
		local open, c = Occlusion.aroundWall(listenerPos, s.core, (first.dist :: number) + first.thickness / 2, cfg.diffractionRadius, self.rayParams, skip)
		casts += c
		if open then
			db = cfg.diffractionDb
		end
	end
	s.occTargetDb, s.occTargetCut = db, Model.occlusionCutoff(db, p)
	return casts
end

function AudioEnjin:_refreshFilter()
	local list = table.clone(self.cfg.occlusionIgnore)
	for _, p in Players:GetPlayers() do
		if p.Character then
			table.insert(list, p.Character)
		end
	end
	self.rayParams.FilterDescendantsInstances = list
end

function AudioEnjin:_currentRoom(listenerPos: Vector3): { [string]: number }
	local best, bestVol = nil, math.huge
	for _, z in self.zones do
		local part = z.part
		if part.Parent then
			local p = part.CFrame:PointToObjectSpace(listenerPos)
			local h = part.Size * 0.5
			if math.abs(p.X) <= h.X and math.abs(p.Y) <= h.Y and math.abs(p.Z) <= h.Z then
				local vol = part.Size.X * part.Size.Y * part.Size.Z
				if vol < bestVol then
					best, bestVol = z, vol
				end
			end
		end
	end
	if best == nil then
		return self.room
	end
	local merged = table.clone(self.room)
	for k, v in best.room do
		merged[k] = v
	end
	return merged
end

function AudioEnjin:_applyRoom(r: { [string]: number })
	local function apply(rev: AudioReverb, extraDelay: number)
		rev.DecayTime = math.clamp(r.decayTime, 0.1, 20)
		rev.Density = math.clamp(r.density, 0.1, 1)
		rev.Diffusion = math.clamp(r.diffusion, 0.1, 1)
		rev.EarlyDelayTime = math.clamp(r.earlyDelay + extraDelay * 0.5, 0, 0.3)
		rev.LateDelayTime = math.clamp(r.lateDelay + extraDelay, 0, 0.1)
		rev.HighCutFrequency = math.clamp(r.highCutHz, 20, 20000)
		rev.DecayRatio = math.clamp(r.decayRatio, 0.1, 1)
	end
	apply(self.reverbL, 0)
	apply(self.reverbR, 0.007)
end

function AudioEnjin:_step(dt: number)
	local t0 = os.clock()
	local cfg = self.cfg
	local listenerCf: CFrame
	local target = self.listenerTarget
	if target == nil then
		local camera = Workspace.CurrentCamera
		if camera == nil then
			return
		end
		if self.listener.Parent ~= camera then
			self.listener.Parent = camera
		end
		listenerCf = camera.CFrame
	else
		local anchor = self.listenerAnchor :: Attachment
		if target:IsDescendantOf(Workspace) then
			local cf = if target:IsA("Attachment") then target.WorldCFrame else target.CFrame
			if anchor.WorldCFrame ~= cf then
				anchor.WorldCFrame = cf
			end
		end
		listenerCf = anchor.WorldCFrame
	end
	local listenerPos = listenerCf.Position

	self.filterClock += dt
	if self.filterClock >= 1 then
		self.filterClock = 0
		self:_refreshFilter()
	end

	for _, s in table.clone(self.sounds) do
		if s.stopping then
			s.fade = math.max(0, s.fade - s.fadeRate * dt)
			if s.fade <= 0 then
				self:_kill(s)
				continue
			end
		end
		self:_geometry(s, listenerPos)
	end

	self.rankClock += dt
	if self.needRank or self.rankClock >= cfg.rankInterval then
		self.rankClock = 0
		self.needRank = false
		self:_rank()
	end

	-- path moves: take a chain when promoted (a new sound starts straight on its path), fade, release when silent
	local step = if cfg.crossfade > 0 then dt / cfg.crossfade else 1
	local casts = 0
	for _, s in self.sounds do
		if s.target == "headphone" and s.chain == nil then
			local c = self:_freeChain()
			if c then
				c:assign(s, s.player)
				s.chain = c
				if cfg.occlusion then
					casts += self:_occlusionCheck(s, listenerPos)
				else
					s.occTargetDb, s.occTargetCut = 0, Model.LOG_MAX_HZ
				end
				s.occDb, s.occLogCut = s.occTargetDb, s.occTargetCut
				if s.fresh then
					s.mix = 1
				else
					s.wake = WAKE_FRAMES -- the cues snap while it is silent
				end
			end
		end
		s.fresh = false
		local want = if s.target == "headphone" and s.chain then 1 else 0
		if s.wake > 0 then
			s.wake -= 1
		elseif s.mix < want then
			s.mix = math.min(want, s.mix + step)
		elseif s.mix > want then
			s.mix = math.max(want, s.mix - step)
		end
		if s.mix <= 0 and want == 0 and s.chain then
			s.settle += 1
			if s.settle > WAKE_FRAMES then
				s.chain:release()
				s.chain = nil
				s.wake, s.settle = 0, 0
			end
		else
			s.settle = 0
		end
	end

	-- wall checks for headphone voices, round-robin within the frame's raycast budget
	local held = {}
	for _, s in self.sounds do
		if s.chain then
			table.insert(held, s)
		end
	end
	if cfg.occlusion and #held > 0 then
		local tries = 0
		while casts < cfg.raysPerFrame and tries < #held do
			if self.occCursor > #held then
				self.occCursor = 1
			end
			casts += self:_occlusionCheck(held[self.occCursor], listenerPos)
			self.occCursor += 1
			tries += 1
		end
	end
	self.stats.casts = casts

	-- audio parameters
	local k = 1 - math.exp(-dt / cfg.smoothing)
	local kOcc = 1 - math.exp(-dt / cfg.occlusionSmoothing)
	local cue: Model.CueParams = {
		maxIldDb = cfg.maxIldDb,
		nearBoostDb = cfg.nearBoostDb,
		shadowMinHz = cfg.shadowMinHz,
		behindShelfDb = cfg.behindShelfDb,
		behindLevelDb = cfg.behindLevelDb,
		trimDb = cfg.trimDb,
		itd = cfg.itd,
		maxItdUs = cfg.maxItdUs,
	}
	local room = self:_currentRoom(listenerPos)
	local sendBase = Model.dbToLin(room.sendDb)
	for _, s in self.sounds do
		local level = s.volume * s.fade
		-- equal-power crossfade: the two paths are only partly correlated (different filters, 1 ms delay)
		local hpMix = math.sin(s.mix * math.pi / 2)
		local g = level * math.cos(s.mix * math.pi / 2)
		if math.abs(g - s.lastGate) > 1e-5 then
			s.gate.Volume = g
			s.lastGate = g
		end
		if math.abs(s.airLogCut - s.lastAirLog) > 0.005 then
			s.air.Frequency = math.exp(s.airLogCut)
			s.lastAirLog = s.airLogCut
		end
		if s.chain then
			if not cfg.occlusion then
				s.occTargetDb, s.occTargetCut = 0, Model.LOG_MAX_HZ
			end
			s.occDb += (s.occTargetDb - s.occDb) * kOcc
			s.occLogCut += (s.occTargetCut - s.occLogCut) * kOcc
			local rel = listenerCf:PointToObjectSpace(s.core)
			local t = Model.targets(rel, s.envelop, cue)
			local scale = level * hpMix * s.distGain
			local send = sendBase * level * hpMix * Model.reverbSend(s.distGain, cfg.reverbDistancePower) * Model.dbToLin(-0.5 * s.occDb)
			-- one low-pass per ear does head shadow, walls and air: the lowest cutoff wins
			s.chain:update(t, scale, s.occDb, math.min(s.occLogCut, s.airLogCut), send, k, cfg.behindShelfHz, cfg.itdRampS)
		end
		if s.pendingPlay then
			s.pendingPlay = false
			s.player:Play()
		end
	end

	-- room: glide the reverb toward the current zone's settings
	local kRoom = 1 - math.exp(-dt / 0.3)
	local changed = false
	for _, key in ROOM_KEYS do
		local cur, tgt = self.roomNow[key], room[key]
		if math.abs(tgt - cur) > 1e-4 * math.max(1, math.abs(tgt)) then
			self.roomNow[key] = cur + (tgt - cur) * kRoom
			changed = true
		end
	end
	if changed then
		self:_applyRoom(self.roomNow)
	end
	local mixTarget = if cfg.reverb then 1 else 0
	if self.reverbMixNow ~= mixTarget then
		self.reverbMixNow = if math.abs(mixTarget - self.reverbMixNow) < 1e-3 then mixTarget else self.reverbMixNow + (mixTarget - self.reverbMixNow) * kRoom
		self.reverbOut.Volume = self.reverbMixNow
	end

	local ms = (os.clock() - t0) * 1000
	self.stats.frameMs = ms
	self.stats.avgMs += (ms - self.stats.avgMs) * 0.05
end

return AudioEnjin
