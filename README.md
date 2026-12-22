# CellularXR

3D cellular automata in mixed reality, made in [Godot](https://godotengine.org/). A cube of living cells floats in your room. You can pick it up, turn it, stretch it, put your head inside it, draw in it with your fingertip and change its rules while it runs. It makes its own sound too.

There is also a desktop version with a mouse and keyboard interface.

[![Watch the CellularXR video on YouTube](https://img.youtube.com/vi/f4P2kSBYDQg/maxresdefault.jpg)](https://www.youtube.com/watch?v=f4P2kSBYDQg)

*Click the image to watch the video on YouTube.*

## How it works

Conway's Game of Life runs on a flat grid, where each cell has 8 neighbours. CellularXR uses a 3D grid, where each cell has up to 26. In every generation, each cell counts its live neighbours and then survives, starts to die or is born.

Rules are written as `survive/birth/states/neighbourhood`. For example, `4/4/5/M` (the "445" preset) means:

| Part | Meaning |
|---|---|
| `4` | A live cell survives if it has 4 live neighbours |
| `4` | An empty cell comes alive if it has 4 live neighbours |
| `5` | Cells have 5 states, so they fade out over several generations instead of vanishing |
| `M` | Moore neighbourhood: all 26 surrounding cells count. `VN` (von Neumann) counts only the 6 that share a face |

The simulation runs in a compute shader ([`shaders/ca_step.glsl`](shaders/ca_step.glsl)). The cells are drawn by ray marching through the 3D texture that holds them ([`shaders/volume.gdshader`](shaders/volume.gdshader)), so there is no mesh to build.

The sound is generated live and comes from the cube. The rule sets the key and chord, births trigger high notes, and deaths trigger lower, softer ones.

## Running it

You need Godot 4.7. Clone the repo and open `project.godot`. The OpenXR vendors plugin and the hand pose detector are included.

**Desktop:** press Play. The main scene is `main.tscn`.

**Headset:** the project has Android export presets for Meta Quest ("Quest") and Android XR ("Android XR").

1. Set up Godot for [Android export](https://docs.godotengine.org/en/stable/tutorials/export/exporting_for_android.html).
2. Choose **Project > Install Android Build Template**.
3. Connect the headset and export with the preset that matches it. Android builds start in `xr_main.tscn`.

**Font:** the font in the video is Data 70, which is commercial and isn't included. Godot reports that it's missing and uses its default font. To use your own, save a TrueType font as `fonts/Data70K.ttf`.

## XR controls

The XR version uses hand tracking.

| To do this | Do this |
|---|---|
| Press a button | Touch it with your index fingertip |
| Move a slider | Touch its cube and move your finger up or down |
| Move or turn the cube | Pinch inside it and move your hand |
| Resize the cube | Pinch a corner and drag, or pinch with both hands and pull apart |
| Draw or erase cells | Switch the last button from Off to Draw or Erase, then put a fingertip in the cube |
| Make your own rule | Switch the neighbour counts on and off in the Survive and Birth grids |

The sliders are Speed, States, Radius, Density, Palette, Edges, Spin, Persist, Glow and Volume. Radius and Density take effect the next time you reseed.

## Desktop controls

| Input | Action |
|---|---|
| Drag / wheel / middle drag | Orbit / zoom / pan |
| Space | Pause |
| N or right arrow | Step one generation |
| R | Reseed |
| X | Random rule |
| P | Save a screenshot |
| H or Tab | Hide the interface |
| F | Fullscreen |

Everything else is in the panel on the left, including grids of up to 256³ cells.

## Presets

445, Amoeba, Architecture, Builder 1 and 2, Clouds 1 and 2, Construction, Coral, Crystal Growth 1 and 2, Diamond Growth, Expanding Shell, More Structures, Pulse Waves, Pyroclastic, Sample 1, Shells, Slow Decay, Spiky Growth and Stable Structures.

They are all defined in [`ca_rules.gd`](ca_rules.gd), which is the place to add your own.

## Credits

Made by Bryan Duggan ([YouTube](https://www.youtube.com/@skooter500), [GitHub](https://github.com/skooter500)).

Includes the [Godot XR Hand Pose Detector](https://github.com/Malcolmnixon/GodotXRHandPoseDetector) by Malcolm Nixon and the [Godot OpenXR Vendors plugin](https://github.com/GodotVR/godot_openxr_vendors). Their licences are in the `addons` folder.
