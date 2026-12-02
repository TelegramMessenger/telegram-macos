# Shaders (E-022)

> Mirrored to the engine repo as [docs/shaders.md](https://github.com/TelegramMessenger/Loom/blob/main/docs/shaders.md). Edit it there first, then copy the change here.

`.shader("name", args…)` and `MetalView("name", args…)` run Metal fragment functions compiled ahead of time. Nothing is compiled at run time.

## Writing a shader

Write the function with one of the macros in `packages/Loom/Sources/LoomUI/Shaders/LoomShaderHeader.metal`:

```metal
#include "../../../Loom/Sources/LoomUI/Shaders/LoomShaderHeader.metal"

LOOM_COLOR_EFFECT(premium_glow) {
    half4 tint = loom_color(u.args[0]);
    return color + tint * half(0.3 + 0.2 * sin(u.time * 3)) * color.a;
}
```

| Macro | Body parameters | Returns |
|---|---|---|
| `LOOM_COLOR_EFFECT(name)` | `position`, `color` (the content pixel), `u` | `half4` |
| `LOOM_DISTORTION_EFFECT(name)` | `position`, `u` | `float2`: where to sample the content |
| `LOOM_LAYER_EFFECT(name)` | `position`, `layer` (`layer.sample(p)`), `u` | `half4` |
| `LOOM_FILL(name)` | `position`, `u` | `half4` (for `MetalView`) |

- `position` is in points from the top-left corner.
- `u.size` is the view size in points, `u.time` the seconds since the shader started (only advances with `animated: true`), `u.scale` the backing scale.
- `u.args[i]` is argument `i` as a `float4`: a number is `(v, 0, 0, 0)`, a list `(a, b, c, d)`, a colour token straight RGBA in sRGB. `loom_color(u.args[i])` premultiplies it. `loom_arg(u, i, fallback)` reads a number with a default for 0.
- Return premultiplied colours.

The `.metal` file goes in the feature package's target; SwiftPM and Xcode compile it into the package's `default.metallib`. Register the bundle once before a screen uses it: `LoomShaders.register(bundle: .module)`. Names are looked up in registered libraries first, then as `loom_<name>` in the built-ins.

## Shaders inside Loom files

Screens, overrides and agent documents can carry their own Metal in a top-level `shader name """ … """` block, written with the same macros (the full guide is `loom_docs shaders`).
- The compiler checks that the block defines `LOOM_…(name)`, that each call matches its kind, argument count and colour/number arguments, and that the document has `app` trust. It stores the source in `meta["shaders"]`.
- `loomc`, `LoomScreensPlugin` and `compile-screens.sh` compile the blocks with `xcrun metal`/`metallib` and embed the library in the `.loomb` (`meta["shaderLibrary"]`). Bundled screens compile nothing at run time.
- At load, an override or agent document compiles its source through Metal's out-of-process compiler (`makeLibrary(source:)`), and its views stay plain until the library is ready. `loom_check` (LoomCompileService) and the in-process compiler compile it once with an `MTLDevice` and report the first Metal error at its `.loom` line, using the `#line` directives in the generated program.
- Libraries are per document, keyed by a hash of the program, and pipelines are keyed by library. At most 16 document libraries are kept (LRU).
- Trust: below `app`, shader blocks don't compile or load, and `.shader` only takes the curated built-ins (`LoomShaderCode.curated`), with every numeric argument clamped to ±64.
- Watchdog: each draw reads the command buffer's GPU time. Three frames in a row over budget (2 ms untrusted, 8 ms otherwise) end shading for that function in that library, and the plain view is shown.
- `MetalView` output is clipped to the view's `cornerRadius`.

## How it renders

- One shared `MTLDevice`, command queue and pipeline cache, created on first use.
- An element with a shader always gets its own layer. Its children render into a detached source layer, and its own background, border and contents are held aside in the shader state, and the layer's own `contents`, `backgroundColor` and `borderWidth` getters return nil while it is shaded (Core Animation reads them through the getters, so returning the held values painted the plain view under translucent output); a `CAMetalLayer` shows the result. Shadow, mask, blur, opacity and transforms stay on the element's layer and apply to the output.
- The content is captured with `render(in:)` only when the subtree's layers change (checked at the end of each render pass and when asynchronous text or images arrive). A static shader drops its input texture after drawing; it keeps it once its arguments have changed, so later changes redraw without a capture.
- Drawing is on demand and presented with the Core Animation transaction, so geometry and content change in the same frame.
- Animated shaders tick from one shared display link, only while their window is visible; they pause when occluded, in Low Power Mode and with Reduce Motion. Nothing runs at rest.
- No Metal device or an unknown function: the plain view is shown.
- Native controls (switches, text fields, media) are views above the layer tree and are not shaded.

## Benchmark

`swift run -c release loombench` in `packages/Loom` runs the same wave over the same card in Loom (`.shader("wave", animated: true)`) and SwiftUI (`.layerEffect` in a `TimelineView(.animation)`), one card and six, animated and static, each in a fresh process.
