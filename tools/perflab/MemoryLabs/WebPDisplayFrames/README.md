# WebP display frame memory

The host opens a sandboxed Release image service, prepares the production remote WebP decoder and renders eight sticker tracks through the WebP renderer and frame queue. It checks the displayed BGRA and durations against direct decoder references, weakly counts live source images, and measures the heap before opening, with the frames visible and after closing.

```sh
lab=tools/perflab/MemoryLabs/WebPDisplayFrames/lab.py
scratch=$(mktemp -d)
python3 -B "$lab" build "$scratch/build"
python3 -B "$lab" fixtures "$scratch/fixtures"
host="$scratch/build/WebPDisplay.app/Contents/MacOS/WebPDisplay"
"$host" reference "$scratch/fixtures" monochrome animated
/usr/bin/time -l "$host" playback "$scratch/fixtures" monochrome animated
/usr/bin/time -l "$host" display "$scratch/fixtures" monochrome animated
```

Use `identity` for unfiltered output and `still` for the original static sticker. Prepare the references separately for each combination. `WEBP_DISPLAY_HOLD=1` waits for a newline at every measurement so `vmmap` or `leaks` can inspect the printed client and service PIDs.

`playback` draws each frame into a reference bitmap for byte comparisons. `display` assigns dequeued images to layers on the main queue, as the player does, and measures that path without rendering comparison bitmaps.
