# Store assets

The screenshots come from the headset captures in `videos/`. Git ignores that folder because the raw footage is about 2 GB. The key art is made from clean renders of the desktop app (`main.tscn`). Godot ignores this folder (`.gdignore`), so nothing here goes into the app build.

| File | Use |
|---|---|
| `icon_512.png` | Store icon for Google Play and Meta, 512×512 |
| `screenshots/play/01–06.jpg` | Google Play screenshots, 1920×1080 |
| `screenshots/meta/01–06.jpg` | Meta Horizon screenshots, 2560×1440 |
| `art/play_feature_1024x500.png` | Google Play feature graphic |
| `art/meta_cover_landscape_2560x1440.png` | Meta cover art, landscape |
| `art/meta_cover_square_1440x1440.png` | Meta cover art, square |
| `art/meta_cover_portrait_1008x1440.png` | Meta cover art, portrait |
| `art/meta_hero_3000x900.png` | Meta hero image: three shapes in a row, without text |
| `make_icon.py` | Draws the icon. Run `python3 make_icon.py <out_dir> 13 2`, where 13 is the seed and 2 sets the grid to 5×5×5 |

The screenshots in both folders are the same 6 frames, each a single shape against a plain wall:
1. Rainbow cube
2. Faceted crystal
3. Purple sphere
4. Faceted crystal, from another angle
5. Green blob
6. Yellow-green sphere

They come from the XREAL capture, cropped to remove the preset label at the bottom.

The key art uses the Crystal Growth 1 preset; the hero image adds Diamond Growth and Expanding Shell. To render more shapes like these, run the desktop app with the test hooks below. `CA_DIST` is the camera distance, and each shape needs its own:

```
CA_NO_UI=1 CA_NO_BOX=1 CA_DIST=13 CA_PRESET=9 CA_SHOT_FRAME=360 CA_SCREENSHOT=/tmp/shot.png \
  godot --path . --resolution 1920x1080 res://main.tscn
```

The Meta screenshots are scaled up from 1080p.

The Meta sizes are the ones the dashboard asked for when this was written. If an upload is refused, check the current sizes in the dashboard.
