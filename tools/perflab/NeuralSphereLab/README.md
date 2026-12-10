# Neural sphere lab

A standalone window that shows the assistant's neural sphere (`packages/NeuralActivityViews/Sources/NeuralActivityViews/ChatNeuralActivityView.swift`) next to avatar-based variants, to choose a look before changing the app. It needs no Telegram account or app build.

```sh
tools/perflab/NeuralSphereLab/run.sh                      # live window
tools/perflab/NeuralSphereLab/run.sh --avatar photo.jpg   # add your own image as a row
tools/perflab/NeuralSphereLab/run.sh --snapshot out.png   # render every variant at 1.2 s and 2.6 s to a PNG
```

`run.sh` copies `ChatNeuralActivityView.swift` as of b9478d049b, the last version that drew through Metal, into a scratch package (`NEURAL_SPHERE_LAB_WORK`, default `$TMPDIR/neural-sphere-lab`), so the particles, lightning and timing are the real ones. The app now draws the same frames on the CPU (`ChatNeuralRaster`), matching that Metal output within 3/255. The avatars are synthetic: the assistant icon, an initials avatar and a drawn landscape.

Columns:
- **Today:** the renderer as of b9478d049b (Metal; the app's CPU raster matches it within 3/255), white, as in the activity widget.
- **Planet:** the avatar wrapped on a slowly turning shaded sphere, with the real lightning over it.
- **Particles:** the real particle cloud and lightning, colored by the avatar.
- **Liquid:** the avatar inside the circle with a flowing distortion and a slight bulge, lightning over it.
- **Dissolve:** the planet breaking into avatar-colored particles and back.
- **Ghost:** the real particles colored by the avatar over a faint shaded avatar; bright parts of the avatar stay crisp.
- **Mosaic:** a fine dot grid colored by the avatar that the particles and lightning light up as they pass.
- **Flow:** a fine flat mosaic of the avatar where drifting patches of pieces join the turning sphere's lattice and orbit, then settle back into the flat mosaic.
- **Pieces:** the mosaic pieces are the neural particles. Each real particle owns a home tile and its avatar color; on a staggered rhythm a piece lifts out (its slot goes dark), follows the real neural motion with the lightning, and flies back into its slot.
- **Globe:** even dots on a slowly turning, tilted sphere; the avatar stays in place and shows through as a halftone (bright areas get bigger dots), and the particles light the dots they pass.

The window shows Today, Mosaic, Pieces, Globe and Ghost (`Layout.wanted`); Particles, Flow, Planet, Liquid and Dissolve stay in the code for comparison.

The last row shows each variant at the floating assistant's bubble size.
