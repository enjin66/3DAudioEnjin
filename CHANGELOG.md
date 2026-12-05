# Changelog

## 0.3.0 (unreleased)

Rename, a listener you can move, and a new showcase place.

- Renamed from SpatialAudio to 3DAudioEnjin. The source folder is `src/3DAudioEnjin` and the ModuleScript is named
  `3DAudioEnjin`. A Luau name can't start with a digit, so require it with brackets:
  `local AudioEnjin = require(ReplicatedStorage["3DAudioEnjin"])`. The instances the module creates are renamed too
  (`3DAudioEnjin` folder, `3DAudioEnjinListener`, `3DAudioEnjinEmitter`, `3DAudioEnjinAnchor<n>`), and so is the
  default `interactionGroup` (`"3DAudioEnjin"`). Error messages start with `[3DAudioEnjin]`.
- `setListener(target)`: the listener can sit on a `BasePart` or an `Attachment` instead of the camera, for top-down
  and isometric games. Both paths follow it: the headphone cues read the target's CFrame, and the stock
  `AudioListener` moves to an attachment (`3DAudioEnjinListenerAnchor` under `Workspace.Terrain`) that copies the
  target's CFrame every frame. `nil` puts it back on the camera. If the target leaves the Workspace, the listener
  stays where it was last seen.
- The demo place is replaced by `3DAudioEnjin_Showcase.rbxl`, built by `build_showcase.luau`: Roblox's default
  Baseplate, a Bacon Hair R15 avatar walking a loop with footsteps and gunshots (no gun model), and a panel with
  per-sound On/Off and every setting. The river, fountain, growl and room scenes, the noise and tone test sources,
  the measurement buttons and the capture scripts that drove them are gone. The old numbers in the README came from
  that place.
- `tests/check_build.luau` checks the showcase instead of the demo.

## 0.2.0 (unreleased)

Distance and walls. Far sounds kept the same loudness past about 150 studs, and walls and room reverb were too strong.

- The reverb send now scales with the distance gain to the power `reverbDistancePower` (0.8; 0.1.0 used 0.5).
  The total level falls at least 4.8 dB per doubling in any room; measured 5.0 to 7.3 dB per doubling out to 250
  studs. 0.1.0 fell only 1.8 dB from 150 to 200 studs, because its reverb passed the direct sound at about 140.
- Quieter, shorter, duller default room for outdoors: `sendDb` -22, `decayTime` 0.8, `highCutHz` 6000 (was -16, 1.2,
  7000). Indoor reverb belongs in zones.
- Air absorption, `airAbsorptionHz` (2500): a low-pass whose cutoff falls with distance, on both paths. On the
  headphone path it shares the per-ear low-pass with head shadow and walls (the lowest cutoff wins). The stock path
  gets one extra filter per sound, before its gate.
- Softer walls: `wallDb` 2 (was 3), `perStudDb` 1 (was 1.5), new `densityPower` 0.25 (density mattered as a square
  root before), `maxOcclusionDb` 12 (was 24), `occlusionMinHz` 1200 (was 500).
- A cheap way round walls: when a wall costs more than `diffractionDb` (2.5), 3 probe paths around the first wall
  (`diffractionRadius` 3 studs left, right and up); an open one sets the loss to 2.5 dB. Ray budget `raysPerFrame`
  24 (was 12).
- `getInfo()` reports `airHz`.
- Demo: Distance check button, and "Distance cues" and "Walls" rows that switch between 0.1.0's numbers and the
  new defaults. Wall check adds a walk past the doorway edge and the room reverb. The demo's room zone is
  `sendDb` -13, `decayTime` 1.0 (was -9, 2.4).
- Checks: model checks for the reverb send slope, air cutoff and the new wall numbers; `tests/analyze_distance.py`
  for a capture of the Distance check.

## 0.1.0 (unreleased)

First release.

- `SpatialAudio.new(config)`, `play(sound, source, options)` and handles with `stop`, `setPriority`, `setVolume`,
  `setSource`, `getPath`, `getInfo`.
- Headphone mode as a player setting, on by default: per-ear level, far-ear low-pass, behind shelf, and a time
  difference between the ears (on by default, 650 µs at 90°).
- Voice pool (12 by default) ranked by priority, then loudness at the listener. Sounds outside it use the stock
  emitter and listener with Acoustic Simulation. Equal-power hand-over between the paths, chains reused from a pool.
- Extended sources: sphere, line and box. Inside one the sound surrounds you; it turns directional as you leave.
- Wall muffling on the headphone path from raycasts, with a per-frame ray budget, wall thickness and density.
- Shared room reverb for headphone voices, with zones.
- Demo place built with Lune, with every control and measurement as a panel button.
- Checks: model unit tests, build check, a click capture recorder and analyzer.
