# 3DAudioEnjin API

Version 0.3.0. Everything here is read from `src/3DAudioEnjin`. Units: studs, seconds, dB, Hz. ITD is in
microseconds (µs).

The module runs on the client only, from a LocalScript. Its name starts with a digit, so require it with brackets:

```lua
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AudioEnjin = require(ReplicatedStorage["3DAudioEnjin"])
```

Every error the module throws starts with `[3DAudioEnjin]` and points at your line, not the module's.

## Contents

- [Module fields](#module-fields)
- [AudioEnjin.new(config)](#audioenjinnewconfig)
- [Config keys](#config-keys)
- [audio:play(sound, source, options)](#audioplaysound-source-options)
- [Handle methods](#handle-methods)
- [Instance methods](#instance-methods)
- [Rooms and reverb zones](#rooms-and-reverb-zones)
- [Priorities and the voice pool](#priorities-and-the-voice-pool)
- [The listener](#the-listener)
- [AudioEnjin.Model](#audioenjinmodel)
- [Instances the module creates](#instances-the-module-creates)
- [Examples](#examples)

## Module fields

| Field | Value |
|---|---|
| `AudioEnjin.VERSION` | `"0.3.0"` |
| `AudioEnjin.Priority` | Frozen table: `critical = 100`, `normal = 50`, `ambient = 10`. |
| `AudioEnjin.Defaults` | Frozen table of every config key and its default. See [Config keys](#config-keys). |
| `AudioEnjin.DefaultRoom` | Frozen table of the default room's reverb settings. See [Rooms](#rooms-and-reverb-zones). |
| `AudioEnjin.Model` | The pure math the module uses. See [AudioEnjin.Model](#audioenjinmodel). |

## AudioEnjin.new(config)

```lua
AudioEnjin.new(config: { [string]: any }?) -> audio
```

Builds the audio graph and starts a per-frame update. `config` takes any subset of the keys in `AudioEnjin.Defaults`.
Keys you leave out take their default. The `occlusionIgnore` list you pass is copied.

The update runs in `RunService:BindToRenderStep` at `Enum.RenderPriority.Camera.Value + 1`, so it reads the camera
after the default camera scripts have moved it.

Create one instance per client. Each instance builds its own graph, listener and pool of chains.

Errors:

- `unknown config key "<key>"`
- `voices must be 0..64`
- `need 0 < refDistance < maxDistance`
- `3DAudioEnjin runs on the client (a LocalScript)`

The types of config values are not checked. A string where a number belongs fails later, inside the update.

## Config keys

Pass these to `new()`. The ones marked "live" can also be changed later with `setParams()`. The others are set at
`new()` or through their own setter.

### General

| Key | Default | Unit | Live | What it does |
|---|---|---|---|---|
| `headphoneMode` | `true` | | `setHeadphoneMode` | Off: every sound uses the stock path. |
| `voices` | 12 | sounds | `setVoices` | Sounds on the headphone path at once. 0 to 64. |
| `spareVoices` | 3 | chains | no | Extra chains so a hand-over never waits for one to finish fading out. The pool is `voices + spareVoices` chains, or 0 when `voices` is 0. |
| `parent` | `nil` | | no | Where the module's audio instances live. `nil` means SoundService. |

### Headphone cues

| Key | Default | Unit | Live | What it does |
|---|---|---|---|---|
| `maxIldDb` | 10 | dB | yes | Far-ear level drop for a sound at 90°. Scales with the sine of the angle. |
| `nearBoostDb` | 1.5 | dB | yes | Near-ear lift at 90°. |
| `shadowMinHz` | 1800 | Hz | yes | Far-ear low-pass cutoff at 90° (head shadow). 20 kHz straight ahead. |
| `behindShelfDb` | -8 | dB | yes | High-shelf gain for a sound straight behind. |
| `behindShelfHz` | 4000 | Hz | yes | Frequency of that shelf. |
| `behindLevelDb` | -2 | dB | yes | Level change for a sound straight behind. |
| `trimDb` | 1.7 | dB | yes | Headphone path level against the stock path. Set by measurement so the mean over 8 directions matches. |
| `itd` | `true` | | `setItd` | Interaural time difference: the far ear hears the sound later. |
| `maxItdUs` | 650 | µs | yes | Time difference at 90°. |
| `itdRampS` | 0.02 | s | yes | How long the engine glides between two delay values. |
| `smoothing` | 0.05 | s | yes | Time constant for smoothing the cues as a sound moves. |

The cues fade toward neutral above and below you (they scale with the cosine of the elevation). There is no
separate elevation cue.

### Distance

| Key | Default | Unit | Live | What it does |
|---|---|---|---|---|
| `refDistance` | 6 | studs | yes | Full level inside this distance. A `play()` option overrides it per sound. |
| `maxDistance` | 300 | studs | yes | The level reaches 0 here. A `play()` option overrides it per sound. |
| `airAbsorptionHz` | 2500 | Hz | yes | Low-pass cutoff at `maxDistance`. It falls from 20 kHz at `refDistance`, log scale in Hz, linear in distance. 20000 or more turns it off. Applies on both paths. |
| `reverbDistancePower` | 0.8 | | yes | Each sound's reverb send is its distance gain to this power. The total level then falls at least 6 × this dB per doubling of distance. |

The distance gain is 1 inside `refDistance`, then the smaller of `refDistance / d` and
`((maxDistance - d) / (maxDistance - refDistance))^2`, and 0 at `maxDistance`. Distance is measured to the surface
of the sound's shape. A change to `refDistance` or `maxDistance` through `setParams` applies to sounds started after
it; each sound keeps the values it started with.

### Voice pool

| Key | Default | Unit | Live | What it does |
|---|---|---|---|---|
| `crossfade` | 0.08 | s | yes | Time for a hand-over between the stock and headphone paths. 0 switches at once. |
| `rankInterval` | 0.1 | s | yes | Time between rankings. A new sound, a priority change, a mode change or a voices change also triggers one. |
| `hysteresisDb` | 3 | dB | yes | A sound on the headphone path keeps its place unless another sound of the same priority beats it by this much. |

### Wall muffling (headphone path only)

| Key | Default | Unit | Live | What it does |
|---|---|---|---|---|
| `occlusion` | `true` | | `setOcclusion` | Raycast wall muffling for headphone voices. The stock path uses the engine's Acoustic Simulation instead. |
| `raysPerFrame` | 24 | casts | yes | Raycast budget per frame, shared by all headphone voices. It is checked before each voice, so one frame can go over by one voice's casts. |
| `maxWalls` | 3 | walls | yes | Walls counted per check. |
| `wallDb` | 2 | dB | yes | Level drop per wall. |
| `perStudDb` | 1 | dB | yes | Extra drop per stud of wall thickness, counting up to 8 studs. |
| `baseDensity` | 0.7 | g/cm³ | yes | Density at which a wall costs exactly `wallDb + perStudDb × thickness`. |
| `densityPower` | 0.25 | | yes | A wall's cost scales with `(density / baseDensity) ^ densityPower`, clamped to 0.3 to 3 times. |
| `maxOcclusionDb` | 12 | dB | yes | Cap on the total drop. |
| `occlusionMinHz` | 1200 | Hz | yes | Low-pass cutoff at the cap. The cutoff moves from 20 kHz toward this with the square root of (drop / cap). |
| `diffractionRadius` | 3 | studs | yes | How far from the straight line to look for a way past the first wall: 3 probe paths, left, right and up. 0 turns it off. |
| `diffractionDb` | 2.5 | dB | yes | The loss when a way past is found. Used only when it is lower than the walls' loss. |
| `occlusionSmoothing` | 0.1 | s | yes | Time constant for smoothing the wall loss and cutoff. |
| `occlusionIgnore` | `{}` | | no | Instances never counted as walls, with their descendants. |

Also never counted as walls: every player's character (the list is refreshed once a second), and the model that
owns a sound's source part or attachment (its nearest ancestor `Model`, or the part itself when it has none). A
wall's density comes from its `CustomPhysicalProperties` when set, otherwise from its material. Thickness comes from
casting from both ends. If the backward cast does not find the same part, the wall counts as 1 stud thick.

The diffraction check is approximate. It finds a doorway edge or the end of a wall close to the straight line. It
does not find a longer path through a building.

### Reverb and stock path

| Key | Default | Unit | Live | What it does |
|---|---|---|---|---|
| `reverb` | `true` | | `setReverb` | The shared reverb for headphone voices. |
| `acousticSimulation` | `true` | | no | `AcousticSimulationEnabled` on the module's emitters and listener. The engine also needs `SoundService.AcousticSimulationEnabled`; the module does not set that. |
| `interactionGroup` | `"3DAudioEnjin"` | | no | `AudioInteractionGroup` on the module's emitters and listener, so they don't hear or reach your game's own. |

## audio:play(sound, source, options)

```lua
audio:play(sound: string | number | AudioPlayer, source: Vector3 | BasePart | Attachment, options: { [string]: any }?) -> Handle
```

Starts a sound and returns a [Handle](#handle-methods).

`sound`:

- An asset id string such as `"rbxassetid://1905367471"`, or a number (`1905367471` becomes
  `"rbxassetid://1905367471"`). The module makes and owns the `AudioPlayer`. A non-looping one frees itself when it
  ends. It is destroyed when the sound stops.
- An `AudioPlayer` you own. The module wires it in and calls `Play()` on it if it isn't playing. `stop()` calls
  `Stop()` on it and never destroys it. `looping` and `playbackSpeed` are ignored; set them on the player yourself.
  A player you pass in does not free itself when it ends: call `stop()`.

The module calls `Play()` on the first frame after `play()`, once the sound has its path, so the start of the sound
isn't lost.

`source`:

| Kind | Behaviour |
|---|---|
| `Vector3` | A fixed point. |
| `BasePart` | Its `Position` is followed every frame. For a `"box"` shape, its `CFrame` and `Size` are the box. |
| `Attachment` | Its `WorldPosition` is followed every frame. |

`options`:

| Option | Default | What it does |
|---|---|---|
| `priority` | `"normal"` | A number, or `"critical"`, `"normal"`, `"ambient"`. See [Priorities](#priorities-and-the-voice-pool). |
| `volume` | 1 | Linear volume, on both paths. |
| `looping` | `false` | For a sound made from an id. |
| `playbackSpeed` | 1 | For a sound made from an id. |
| `refDistance` | config `refDistance` | Distance curve for this sound. |
| `maxDistance` | config `maxDistance` | Distance curve for this sound. Air absorption also reaches `airAbsorptionHz` here, so a short `maxDistance` turns dull quickly. |
| `shape` | `"point"` | `"point"`, `"sphere"`, `"line"` or `"box"`. |
| `radius` | none | Required for `"sphere"` (the radius) and `"line"` (the half-width). A number, 0 or more, in studs. |
| `to` | none | Required for `"line"`: the second end, a `Vector3`, `BasePart` or `Attachment`. `source` is the first end. |
| `blend` | see below | Studs outside the shape over which the sound turns from surrounding you to coming from one direction. |

Shapes:

- `"point"`: a sound at one point.
- `"sphere"`: a ball of `radius` around `source`.
- `"line"`: a capsule from `source` to `to`, `radius` wide on each side. Use it for a river or a road.
- `"box"`: the box of the `source` part. `source` must be a `BasePart`.

Inside a sphere, line or box, the sound surrounds you with no left or right. Over `blend` studs outside it, it turns
directional (a smoothstep). The default `blend` is 0 for a point, 4 for a box, and the larger of 4 and `radius` for
a sphere or line. On the stock path, an extended sound's emitter sits at the surface distance in the direction of
the nearest point, swung toward straight up as the sound surrounds you, so it pans to the centre.

Errors:

- `play() after destroy()`
- `unknown play() option "<key>"`
- `unknown shape "<shape>"`
- `source must be a BasePart, an Attachment or a Vector3 (got <type>)`
- `shape "sphere" needs options.radius (studs)` (also for `"line"`)
- `shape "line" needs options.to (the second end: BasePart, Attachment or Vector3)`
- `options.to must be a BasePart, an Attachment or a Vector3 (got <type>)`
- `shape "box" needs a BasePart source (its CFrame and Size are the box)`
- `sound must be an asset id or an AudioPlayer`
- `need 0 < refDistance < maxDistance`
- `unknown priority <value>: use a number or "critical", "normal", "ambient"`

## Handle methods

`play()` returns a handle. It has one field, `handle.player`, the sound's `AudioPlayer`.

| Method | What it does |
|---|---|
| `handle:stop(fadeSeconds: number?)` | Fades the sound out over `fadeSeconds` (default 0.05) and frees it. 0 or less frees it at once. A second call does nothing. |
| `handle:setPriority(p)` | A number or a priority name, as in `play()`. Triggers a ranking. Errors on an unknown name. |
| `handle:setVolume(v: number)` | Linear volume. Errors with `volume must be a number >= 0`. |
| `handle:setSource(source)` | Moves the sound to a new `Vector3`, `BasePart` or `Attachment`. For a line, this is the first end. Errors on a box sound (`a box sound's source is its part`) and on a bad source type. |
| `handle:getPath() -> string` | `"headphone"`, `"stock"`, `"crossfading"` or `"stopped"`. |
| `handle:isPlaying() -> boolean` | `false` once the sound has stopped or ended. A stop that is still fading counts as playing. |
| `handle:getInfo() -> table` | Debug readings, below. |

`getInfo()` returns:

| Key | Meaning |
|---|---|
| `path` | Same as `getPath()`. |
| `mix` | 0 = stock path, 1 = headphone path, between = crossfading. |
| `priority` | The number. |
| `distance` | Studs from the listener to the shape's surface. |
| `envelop` | 0 = directional, 1 = surrounds you. |
| `audibilityDb` | The loudness used for ranking, in dB. |
| `occlusionDb` | Current wall loss (headphone path). |
| `occlusionHz` | Current wall low-pass cutoff. |
| `airHz` | Current air-absorption cutoff. |

## Instance methods

| Method | What it does |
|---|---|
| `audio:setHeadphoneMode(on: boolean)` | The player setting. Off puts every sound on the stock path, with a crossfade. Anything other than `true` counts as off. |
| `audio:getHeadphoneMode() -> boolean` | The current setting. |
| `audio:setItd(on: boolean)` | Time difference between the ears. |
| `audio:setOcclusion(on: boolean)` | Wall muffling on the headphone path. |
| `audio:setReverb(on: boolean)` | The shared reverb. It glides on or off (0.3 s time constant). |
| `audio:setVoices(n: number)` | Headphone voices, 0 to 64, rounded down. Raising it builds more chains. Lowering it leaves the extra chains idle; they are kept until `destroy()`. Errors with `voices must be 0..64`. |
| `audio:setListener(target: BasePart \| Attachment \| nil)` | Puts the listener on a part or attachment. `nil` puts it back on the camera. See [The listener](#the-listener). |
| `audio:setParams(changes: { [string]: number })` | Changes "live" numeric config keys at run time. Errors with `"<key>" is not a tunable number (see AudioEnjin.Defaults)` or `"<key>" must be a number`. Nothing changes if any key is wrong. |
| `audio:getParams() -> table` | A copy of the current config. The `occlusionIgnore` list inside it is the live one; don't edit it. |
| `audio:setRoom(room)` | The reverb outside every zone. See [Rooms](#rooms-and-reverb-zones). |
| `audio:addReverbZone(part: BasePart, room) -> zone` | A different reverb inside a part's box. See [Rooms](#rooms-and-reverb-zones). |
| `audio:getStats() -> table` | Counts and timings, below. |
| `audio:getBuses() -> table` | The module's mix buses, below. |
| `audio:destroy()` | Stops every sound at once, stops the update and removes every instance the module made. A second call does nothing. |

`getStats()` returns:

| Key | Meaning |
|---|---|
| `sounds` | Sounds alive, including ones fading out. |
| `headphone` | Sounds fully on the headphone path. |
| `stock` | Sounds fully on the stock path. |
| `crossfading` | Sounds between the two. |
| `chainsUsed` | Chains assigned to a sound. |
| `chainsBuilt` | Chains built so far. |
| `frameMs` | The module's update time on the last frame, in ms. |
| `avgFrameMs` | A running average of `frameMs` (each frame moves it 5% of the way). |
| `raycasts` | Raycasts on the last frame. |

`getBuses()` returns `{ headphone, stock, reverb, output }`:

| Key | Instance |
|---|---|
| `headphone` | `AudioFader` that sums the headphone voices. |
| `stock` | `AudioFader` after the module's `AudioListener`. |
| `reverb` | `AudioFader` after the shared reverb. |
| `output` | The `AudioDeviceOutput`. |

Wire an `AudioAnalyzer` from them to meter the mix. Don't rewire them.

## Rooms and reverb zones

The headphone path sends to one shared reverb: two `AudioReverb`s, left and right, the right one with slightly longer
delays (0.0035 s early, 0.007 s late) so the two ears differ. The stock path gets the engine's Acoustic Simulation
reverb instead; these settings don't touch it.

A room is a table with any of these keys. All values are numbers.

| Key | Default | Unit | Applied range |
|---|---|---|---|
| `sendDb` | -22 | dB | Not clamped. The send level for a sound at `refDistance`. |
| `decayTime` | 0.8 | s | 0.1 to 20 |
| `density` | 1 | | 0.1 to 1 |
| `diffusion` | 1 | | 0.1 to 1 |
| `earlyDelay` | 0.015 | s | 0 to 0.3 |
| `lateDelay` | 0.025 | s | 0 to 0.1 |
| `highCutHz` | 6000 | Hz | 20 to 20000 |
| `decayRatio` | 0.5 | | 0.1 to 1 |

The defaults are `AudioEnjin.DefaultRoom`, an outdoor setting: quiet, short and dull, so a far sound keeps fading
instead of turning into a wash. Indoor reverb belongs in zones.

### audio:setRoom(room)

Sets the room used outside every zone. Keys you leave out keep their current value. Errors with
`unknown room key "<key>"` or `room "<key>" must be a number`.

### audio:addReverbZone(part, room) -> zone

Inside `part`'s box (its `CFrame` and `Size`), the listener hears `room`. Keys you leave out come from the room set
by `setRoom`, read every frame. When zones overlap, the one with the smallest box volume wins. A zone whose part has
no `Parent` is skipped. The module keeps your `room` table, so later edits to it take effect.

It returns `zone` with one function, `zone.destroy()`, which removes the zone.

Errors: `addReverbZone needs a BasePart`, and the same room key errors as `setRoom`.

The reverb moves toward the current room's settings with a 0.3 s time constant, so stepping through a doorway glides
rather than jumps. Each voice's send is `sendDb` (as a gain) × its volume × its distance gain to the power
`reverbDistancePower`, lowered by half its wall loss in dB. A voice mid-crossfade sends in proportion to its share
of the headphone path.

## Priorities and the voice pool

Every frame the module works out each sound's audibility at the listener: volume × `AudioPlayer.Volume` × distance
gain × wall loss. A sound that is stopping, or not playing, has audibility 0. Sounds with audibility above 1e-4 are
ranked:

1. Higher priority first. Priority is any number; the names are `critical` 100, `normal` 50, `ambient` 10.
2. Within a priority, the louder sound at the listener first. A sound already on the headphone path counts as
   `hysteresisDb` louder, so two sounds of similar loudness don't keep swapping.
3. Then the older sound first.

The top `voices` sounds get a chain and move to the headphone path; the rest stay on the stock path. With headphone
mode off, every sound is on the stock path. A brand-new sound that gets a chain on its first frame starts straight
on the headphone path. Any other move is an equal-power crossfade over `crossfade` seconds. A chain also runs silent
for 2 frames before its fade-in and after its fade-out, because the engine applies a fader's first change as a hard
step and a wire cut before the fader reaches 0 clicks.

The stock path is an `AudioEmitter` per sound with the same distance curve (`SetDistanceAttenuation`, about 110
points, within 0.5 dB of the formula down to -60 dB), heard by the module's `AudioListener`, with an air-absorption
low-pass before its gate.

## The listener

By default the listener is `Workspace.CurrentCamera`. If there is no camera, the frame is skipped.

```lua
audio:setListener(target: BasePart | Attachment | nil)
```

- With a `BasePart` or `Attachment`, both paths listen from it. The headphone cues use the target's CFrame: its
  `LookVector` is the front and its `RightVector` the right ear. The stock `AudioListener` moves to an attachment the
  module owns (`3DAudioEnjinListenerAnchor`, under `Workspace.Terrain`), which copies the target's CFrame every
  frame (`CFrame` for a part, `WorldCFrame` for an attachment).
- With `nil`, the listener goes back to the camera on the next frame.
- Wall raycasts and reverb zones use the listener's position too.
- If the target leaves the Workspace (for example, a character that respawned), the listener stays where the target
  was last seen. Call `setListener` again with the new part.

Errors: `setListener() after destroy()`, and
`setListener needs a BasePart, an Attachment or nil (got <type>)`.

For a top-down or isometric game, put the listener on the character's head, and set it again on every respawn:

```lua
local player = game:GetService("Players").LocalPlayer
local function onCharacter(char)
	audio:setListener(char:WaitForChild("Head"))
end
if player.Character then
	onCharacter(player.Character)
end
player.CharacterAdded:Connect(onCharacter)
```

## AudioEnjin.Model

Pure functions, no instances. The module uses them; tests and tools can call them directly. Cutoffs are natural logs
of Hz (`Model.LOG_MAX_HZ` is `math.log(20000)`).

| Function | Returns |
|---|---|
| `Model.dbToLin(db)` / `Model.linToDb(x)` | dB to linear gain and back (`linToDb` floors at 1e-9). |
| `Model.distanceGain(d, refDistance, maxDistance)` | The distance gain described under [Distance](#distance). |
| `Model.distanceCurve(refDistance, maxDistance, points?)` | The same curve as a table for `AudioEmitter:SetDistanceAttenuation`: `points` (default 96) log-spaced points plus 15 in the last quarter. |
| `Model.closest(shape, listener, a, b?, boxCf?, boxSize?)` | Nearest point of a shape, distance to its surface, and envelop (0 to 1). `shape` is `{ kind, radius, blend }`. |
| `Model.stockEmitterPosition(listener, core, surfaceDist, envelop)` | Where the stock emitter goes for an extended sound. |
| `Model.itdShape(a)` | ITD scale from 0 (ahead) to 1 (90°), from the sine of the angle. |
| `Model.targets(rel, envelop, params)` | Per-ear gains, cutoffs, shelf and delays for a direction in listener space (-Z ahead, +X right, +Y up). |
| `Model.airCutoff(d, refDistance, maxDistance, minHz)` | Air-absorption cutoff (log Hz). |
| `Model.reverbSend(distGain, power)` | `distGain ^ power`. |
| `Model.wallLoss(walls, params)` | Total wall loss in dB, capped. `walls` is a list of `{ thickness, density }`. |
| `Model.occlusionCutoff(db, params)` | Wall low-pass cutoff (log Hz) for a loss. |
| `Model.occlusion(walls, params)` | Both of the above. |

## Instances the module creates

Under `config.parent` (default SoundService), a folder named `3DAudioEnjin` with the output, buses, reverb, the
`Chains` folder (the pool) and the `Sounds` folder (one folder per sound with its gate, air filter and owned player).
Elsewhere:

- `3DAudioEnjinListener`: the `AudioListener`, under the camera or the listener anchor.
- `3DAudioEnjinEmitter`: one `AudioEmitter` per sound, under the source part or attachment for a point sound.
- `3DAudioEnjinAnchor<n>`: an `Attachment` under `Workspace.Terrain` for a sound at a `Vector3`, an extended shape,
  or a sound moved with `setSource`.
- `3DAudioEnjinListenerAnchor`: an `Attachment` under `Workspace.Terrain`, made by the first `setListener` call.

`destroy()` removes all of them.

## Examples

### Footsteps and a gunshot on a character

```lua
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AudioEnjin = require(ReplicatedStorage["3DAudioEnjin"])

local audio = AudioEnjin.new()

local npc = workspace:WaitForChild("Guard")
local feet = Instance.new("Attachment")
feet.Position = Vector3.new(0, -2.7, 0)
feet.Parent = npc:WaitForChild("HumanoidRootPart")

-- a looping walk sound that follows the feet
local steps = audio:play("rbxassetid://74849259058998", feet, { looping = true })

-- a one-shot from the right hand; it frees itself when it ends
audio:play(1905367471, npc:WaitForChild("RightHand"), { priority = "critical" })

-- when the guard stops walking
steps:stop()
```

### A river, a fountain and a room

```lua
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AudioEnjin = require(ReplicatedStorage["3DAudioEnjin"])

local audio = AudioEnjin.new({ voices = 8 })

-- a river 10 studs wide between two attachments
audio:play(riverSoundId, riverStart, {
	shape = "line", to = riverEnd, radius = 5, looping = true, priority = "ambient", volume = 0.8,
})

-- a fountain you can walk into
audio:play(fountainSoundId, fountainPart, { shape = "sphere", radius = 3.5, looping = true, priority = "ambient" })

-- a small room with its own reverb
local zone = audio:addReverbZone(roomVolumePart, { sendDb = -13, decayTime = 1.0, earlyDelay = 0.02, lateDelay = 0.04 })
-- later: zone.destroy()
```

### A settings toggle and a debug readout

```lua
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AudioEnjin = require(ReplicatedStorage["3DAudioEnjin"])

local audio = AudioEnjin.new()

headphonesToggle.Activated:Connect(function()
	audio:setHeadphoneMode(not audio:getHeadphoneMode())
end)

task.spawn(function()
	while true do
		task.wait(1)
		local s = audio:getStats()
		print(string.format("%d sounds, %d on headphones, %.2f ms per frame", s.sounds, s.headphone, s.avgFrameMs))
	end
end)
```
