# 3DAudioEnjin

https://github.com/user-attachments/assets/682345e2-092b-4887-85f8-8c78065aef34

Put on headphones and unmute the player (GitHub starts it muted). Full-quality copy: [3DAudioEnjin_demo_30s.mp4](https://github.com/enjin66/3DAudioEnjin/releases/download/v0.3.0/3DAudioEnjin_demo_30s.mp4)

A Roblox ModuleScript for approximate 3D headphone audio, built on Roblox's newer Audio API (`AudioPlayer`, `AudioEmitter`, `AudioListener`). It runs in a LocalScript on each player's device and only changes what that player hears. It does not work with the legacy `Sound` object.

## Put on headphones

Open `3DAudioEnjin_Showcase.rbxl` in Roblox Studio, put on headphones, and press Play. It is a default baseplate with a settings panel and an R15 avatar walking a loop making footsteps and gunshots, each toggleable on its own. Walk around the avatar and flip headphone mode, ITD, wall occlusion, and reverb to hear what changes.

## Why it exists

Roblox's built-in `AudioEmitter` pans by level alone. Put a sound to your right and your far ear drops to silence (measured in Studio: -25 dB right, -120 dB left). Real hearing does not work that way. Your head blocks highs and delays sound reaching the far ear without muting it. Without those cues, sounds feel stuck inside one ear and front and back sound the same.

## What it does

### Headphone cues

Headphone mode is on by default. Each active voice runs through a chain built from Roblox Audio API objects: a smoothly ramped per-ear time delay (interaural time difference, up to 650 microseconds), a head-shadow low-pass on the far ear, a high-shelf cut for sounds behind you, and per-ear faders into a stereo mix. At 12 studs to your right, Studio measurements read -29.5 dB on the right and -42.1 dB on the left. The far ear is quieter and duller, not silent.

### Voice pool and stock fallback

By default, 12 headphone chains run at once, plus spares. The highest-priority and loudest sounds get the headphone chains; the rest play through a normal `AudioEmitter` and `AudioListener` path with a matching custom distance curve. Priorities take names (`"critical"`, `"normal"`, `"ambient"`) or numbers.

Switching a sound between paths uses an 80 ms equal-power crossfade. Recorded Studio output measured the worst switch click at about -60 dB under the signal, similar to Roblox's own stock switching. Because the stock path stays wired, you can call `setHeadphoneMode(false)` at runtime for players on speakers or anyone who prefers stock panning. The two paths are level-matched (0.0 dB mean difference, within about 2 dB per direction).

### Distance, walls, and reverb

Sounds keep full level out to 6 studs, then fall off at 1/distance and fade to silence at 300 studs (both configurable). Measured total level drops 5 to 7 dB per doubling of distance out to 250 studs. Air absorption dulls distant highs, reaching about -14 dB at 6 to 12 kHz by 250 studs.

Wall occlusion casts rays between the listener and each headphone voice, muffling and quieting per wall by thickness and material density, capped at 12 dB. It ignores characters as walls. Three extra probe rays around the first wall look for an open path (a doorway or wall edge) and soften the loss, so walking past a doorway fades instead of snapping. The largest frame-to-frame jump at a doorway measured about 3 dB, similar to Roblox's own. This is an approximation, not real sound propagation.

One shared reverb bus starts on an outdoor default room. Place parts as zones with `addReverbZone(part, room)`; whichever zone the listener stands in sets the reverb. Far sounds send relatively more to the reverb, while the direct sound stays louder out to max distance.

### Sources and listener

Sources can be a `Vector3`, a `BasePart`, an `Attachment`, or an extended shape (`sphere`, `line` between two points, or `box`) so a river or a wall of fans sounds like it has size. The listener follows the camera by default; `setListener(partOrAttachment)` puts the ears on a character for top-down or isometric cameras.

## Install and quick start

Copy the `3DAudioEnjin` ModuleScript (from `src/` or from `3DAudioEnjin_Showcase.rbxl`) into `ReplicatedStorage` and require it from a `LocalScript`. No Wally package or Creator Store asset yet.

```lua
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AudioEnjin = require(ReplicatedStorage:WaitForChild("3DAudioEnjin"))

local audio = AudioEnjin.new()

local footsteps = audio:play("rbxassetid://1234567890", character.HumanoidRootPart, {
	looping = true,
	priority = "normal",
})

-- Fade out over 50 ms (default) and free the handle
footsteps:stop()
```

## Where it runs

3DAudioEnjin runs on the client. Each player's copy builds its own audio graph and mixes sound for that player alone. Nothing goes back to the server, and the module creates no RemoteEvents. As with any Roblox sound, a player running an exploit can change their own mix, for example by turning off wall muffling or raising volumes, but they can't change what anyone else hears. If your game asks the server to play a sound for everyone, such as a gunshot, check that request on the server the way you would check any other client request.

## Main calls

Full method list, handle methods, config keys, and room settings are in [API.md](API.md).

| Call | What it does |
|---|---|
| `AudioEnjin.new(config?)` | Builds the audio graph and starts the per-frame update. |
| `audio:play(sound, source, options?)` | Plays an asset id or `AudioPlayer` at a position, instance, or shape. Returns a handle. |
| `handle:stop(fadeSeconds?)` | Fades the sound out (50 ms default) and frees it. |
| `audio:setHeadphoneMode(on)` | Toggles headphone chains on or off at runtime. |
| `audio:setListener(partOrAttachment)` | Moves the listener from the camera to a part or attachment. Pass `nil` to go back to the camera. |
| `audio:addReverbZone(part, room)` | Sets the shared reverb while the listener is inside `part`. |
| `audio:setItd(on)` / `setOcclusion(on)` / `setReverb(on)` | Toggles effects at runtime. |
| `audio:setVoices(n)` | Sets the headphone voice cap at runtime. |
| `audio:setParams(changes)` | Changes tuning parameters live. |
| `audio:getStats()` | Returns voice counts, raycasts per frame, and script time. |
| `audio:destroy()` | Stops everything and removes the graph. |

## Performance

Measured in Roblox Studio with two to three sounds playing, the module took 0.05 to 0.16 ms per frame (the high end with walls in the way). Occlusion shares a default budget of 24 raycasts per frame across headphone voices. The pool builds its chains up front and reuses them, so path switches do not create instances during play.

## Limits and what is untested

- Requires Roblox's newer Audio API. Legacy `Sound` objects are not supported.
- Headphone cues are an approximate head-shadow and delay model, not a measured HRTF. There is no elevation cue.
- Wall occlusion is a raycast approximation, not acoustic propagation.
- Left/right reverb decorrelation has not been measured.
- Not tested yet on mobile, consoles, live servers with many players, or low frame rates. At 30 fps, the 80 ms crossfade lasts only 2 to 3 frames.

## Tests

`tests/` has model checks and a build check, both run with Lune and no Studio. See [tests/README.md](tests/README.md).

## Licence

MIT licence, see [LICENSE](LICENSE).
