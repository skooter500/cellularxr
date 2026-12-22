# CellularXR

3D cellular automata in mixed reality, made in [Godot](https://godotengine.org/). A cube of living cells floats in your room. You can pick it up, turn it, put your head inside it and change its rules while it runs.

[![Watch the CellularXR video on YouTube](https://img.youtube.com/vi/f4P2kSBYDQg/maxresdefault.jpg)](https://www.youtube.com/watch?v=f4P2kSBYDQg)

*Click the image to watch the video on YouTube.*

## How it works

Conway's Game of Life runs on a flat grid, where each cell has 8 neighbours. CellularXR uses a 3D grid, where each cell can have up to 26. In every generation, each cell counts its live neighbours and then survives, starts to die or is born.

Rules are written as `survive/birth/states/neighbourhood`. For example, `4/4/5/M` (the "445" preset) means:

| Part | Meaning |
|---|---|
| `4` | A live cell survives if it has 4 live neighbours |
| `4` | An empty cell comes alive if it has 4 live neighbours |
| `5` | Cells have 5 states, so they fade out over several generations instead of vanishing |
| `M` | Moore neighbourhood: all 26 surrounding cells count |

## Controls

All the controls float in the space around you, and you work them with your hands.

- **The cube:** grab it to move and turn it.
- **Survive and Birth grids:** switch neighbour counts on and off to make your own rules.
- **Buttons:** play, step, reseed, add noise, randomise, change preset, change grid size, and more.
- **Sliders:** speed, states, radius, density, palette, edges, spin, persist, glow and volume.

## Presets

Presets seen in the video include 445, Amoeba, Architecture, Builder 1 and 2, Clouds 1 and 2, Construction, Coral, Crystal Growth 1 and 2, Diamond Growth, Expanding Shell, Pyroclastic and Slow Decay.

## Author

Bryan Duggan ([YouTube](https://www.youtube.com/@skooter500), [GitHub](https://github.com/skooter500))
