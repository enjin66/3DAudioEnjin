--!strict
-- One pooled headphone voice: input -> behind shelf -> per ear (low-pass -> delay -> fader) -> stereo mixer -> bus,
-- plus a mono reverb send. Chains are built once and re-pointed at whichever sound holds them.
--
-- AudioEcho.DelayTime cannot go below 1 ms, so both ears always carry BASE_DELAY_S and the far ear adds the ITD.
-- The per-ear low-pass does three jobs: head shadow on the far ear, wall muffling and air absorption (the lowest
-- cutoff wins).

local Model = require(script.Parent.Model)

local Chain = {}
Chain.__index = Chain

local BASE_DELAY_S = 0.001
Chain.BASE_DELAY_S = BASE_DELAY_S
Chain.NODES = 9 -- shelf, 2 low-pass, 2 delays, 2 faders, mixer, reverb send
Chain.WIRES = 12

local function wire(source: Instance, target: Instance, targetName: string?): Wire
	local w = Instance.new("Wire")
	w.SourceInstance = source
	w.TargetInstance = target
	if targetName then
		w.TargetName = targetName
	end
	w.Parent = target
	return w
end
Chain.wire = wire

local function node(className: string, name: string, parent: Instance, props: { [string]: any }): any
	local i = Instance.new(className)
	i.Name = name
	for k, v in props do
		(i :: any)[k] = v
	end
	i.Parent = parent
	return i
end
Chain.node = node

export type Chain = typeof(setmetatable(
	{} :: {
		folder: Folder,
		input: Wire,
		sendIn: Wire,
		shelf: AudioFilter,
		lpL: AudioFilter,
		lpR: AudioFilter,
		delayL: AudioEcho,
		delayR: AudioEcho,
		faderL: AudioFader,
		faderR: AudioFader,
		send: AudioFader,
		owner: any?,
		-- smoothed state (nil gL = snap on the next update)
		gL: number?,
		gR: number?,
		logCutL: number,
		logCutR: number,
		shelfDb: number,
		itdL: number,
		itdR: number,
		last: { [string]: number },
	},
	Chain
))

function Chain.new(index: number, parent: Instance, bus: Instance, reverbBus: Instance, shelfHz: number, rampS: number): Chain
	local folder = Instance.new("Folder")
	folder.Name = string.format("Chain%02d", index)
	folder.Parent = parent
	local shelf = node("AudioFilter", "BehindShelf", folder, { FilterType = Enum.AudioFilterType.HighShelf, Frequency = shelfHz, Gain = 0 })
	local function ear(side: string): (AudioFilter, AudioEcho, AudioFader)
		local lp = node("AudioFilter", "LowPass" .. side, folder, { FilterType = Enum.AudioFilterType.Lowpass12dB, Frequency = 20000 })
		local delay = node("AudioEcho", "Delay" .. side, folder, {
			DelayTime = BASE_DELAY_S,
			Feedback = 0, -- one delayed copy, no repeats
			DryLevel = -80, -- the minimum: dry path muted
			WetLevel = 0,
			RampTime = rampS,
		})
		local fader = node("AudioFader", "Gain" .. side, folder, { Volume = 0 })
		wire(shelf, lp)
		wire(lp, delay)
		wire(delay, fader)
		return lp, delay, fader
	end
	local lpL, delayL, faderL = ear("L")
	local lpR, delayR, faderR = ear("R")
	local mixer = node("AudioChannelMixer", "StereoMix", folder, { Layout = Enum.AudioChannelLayout.Stereo })
	wire(faderL, mixer, "Left")
	wire(faderR, mixer, "Right")
	wire(mixer, bus)
	local send = node("AudioFader", "ReverbSend", folder, { Volume = 0 })
	wire(send, reverbBus)

	local input = Instance.new("Wire")
	input.Name = "Input"
	input.TargetInstance = shelf
	input.Parent = shelf
	-- the send taps the chain input before the shelf; it is re-pointed together with `input`
	local sendIn = Instance.new("Wire")
	sendIn.Name = "SendInput"
	sendIn.TargetInstance = send
	sendIn.Parent = send

	local self = setmetatable({
		folder = folder,
		input = input,
		sendIn = sendIn,
		shelf = shelf,
		lpL = lpL,
		lpR = lpR,
		delayL = delayL,
		delayR = delayR,
		faderL = faderL,
		faderR = faderR,
		send = send,
		owner = nil,
		gL = nil,
		gR = nil,
		logCutL = Model.LOG_MAX_HZ,
		logCutR = Model.LOG_MAX_HZ,
		shelfDb = 0,
		itdL = 0,
		itdR = 0,
		last = {},
	}, Chain)
	return (self :: any) :: Chain
end

-- Point the chain at a new sound. Its faders are at 0 here (a chain is only free once silent),
-- so re-pointing the wires cannot click; the next update snaps the cue state.
function Chain.assign(self: Chain, owner: any, source: Instance)
	self.owner = owner
	self.input.SourceInstance = source
	self.sendIn.SourceInstance = source
	self.gL = nil
end

function Chain.release(self: Chain)
	self.owner = nil
	self.input.SourceInstance = nil :: any
	self.sendIn.SourceInstance = nil :: any
	self.faderL.Volume = 0
	self.faderR.Volume = 0
	self.send.Volume = 0
	table.clear(self.last)
end

local function set(self: Chain, inst: any, prop: string, key: string, value: number, eps: number)
	local prev = self.last[key]
	if prev == nil or math.abs(prev - value) > eps then
		inst[prop] = value
		self.last[key] = value
	end
end

-- t: cue targets; scale: distance x volume x path mix (linear); occDb / occLogCut: wall muffling;
-- send: reverb send level (linear); k: smoothing factor this frame (occlusion arrives already smoothed).
function Chain.update(self: Chain, t: Model.Targets, scale: number, occDb: number, occLogCut: number, send: number, k: number, shelfHz: number, rampS: number)
	local gL, gR = t.gL, t.gR
	if self.gL == nil then
		self.gL, self.gR = gL, gR
		self.logCutL, self.logCutR, self.shelfDb = t.logCutL, t.logCutR, t.shelfDb
		self.itdL, self.itdR = t.itdL, t.itdR
	else
		self.gL = (self.gL :: number) + (gL - (self.gL :: number)) * k
		self.gR = (self.gR :: number) + (gR - (self.gR :: number)) * k
		self.logCutL += (t.logCutL - self.logCutL) * k
		self.logCutR += (t.logCutR - self.logCutR) * k
		self.shelfDb += (t.shelfDb - self.shelfDb) * k
		self.itdL += (t.itdL - self.itdL) * k
		self.itdR += (t.itdR - self.itdR) * k
	end
	local occGain = Model.dbToLin(-occDb)
	set(self, self.faderL, "Volume", "gL", (self.gL :: number) * scale * occGain, 1e-5)
	set(self, self.faderR, "Volume", "gR", (self.gR :: number) * scale * occGain, 1e-5)
	set(self, self.lpL, "Frequency", "cL", math.exp(math.min(self.logCutL, occLogCut)), 0.5)
	set(self, self.lpR, "Frequency", "cR", math.exp(math.min(self.logCutR, occLogCut)), 0.5)
	set(self, self.shelf, "Gain", "sh", self.shelfDb, 0.01)
	set(self, self.shelf, "Frequency", "shHz", shelfHz, 0.5)
	set(self, self.delayL, "RampTime", "rL", rampS, 1e-4)
	set(self, self.delayR, "RampTime", "rR", rampS, 1e-4)
	set(self, self.delayL, "DelayTime", "dL", BASE_DELAY_S + self.itdL, 2e-7)
	set(self, self.delayR, "DelayTime", "dR", BASE_DELAY_S + self.itdR, 2e-7)
	set(self, self.send, "Volume", "send", send, 1e-5)
end

function Chain.destroy(self: Chain)
	self.folder:Destroy()
end

return Chain
