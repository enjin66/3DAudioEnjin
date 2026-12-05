# Tests

Run from the repository root with [Lune](https://github.com/lune-org/lune). No Studio needed.

```
lune run tests/model_checks.luau   # the pure math: distance curve, shapes, cues, occlusion, air, reverb send
lune run build_showcase.luau
lune run tests/check_build.luau    # the showcase: Baseplate world only, the Bacon's sound attachments, the module tree, the panel rows
```

`check_build.luau` checks the place file only. It finds `setListener` in the module source and the panel's Listener
row, but it cannot run them. To hear the listener move, open the showcase, press Play, click Listener > Character
and turn your character: a sound on your right stays on your right whatever the camera does.
