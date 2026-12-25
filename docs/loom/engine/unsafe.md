# Unsafe code and memory safety

**Rule: no new unsafe code, in any case.** Nothing in this inventory may grow: a change adds no `Unsafe*`, `withUnsafe*`, `unsafeBitCast`, `unsafeDowncast`, `Unmanaged`, memory rebinding, `loadUnaligned`/`copyMemory`, `@exclusivity(unchecked)` or `nonisolated(unsafe)`, whatever the speed gain or bounds checks. Pull requests that do are rejected or reverted.


Where Loom's Swift code still uses raw pointers or other unsafe APIs, why untrusted input cannot drive any of them out of bounds, which check makes that true, and how it is tested. Read it before you add unsafe code, change an admission check, or embed Loom in a host that runs documents, plugins or media it did not ship. What documents may do (trust levels, grants, runtime limits) is in [security.md](security.md).

## Threat model

Untrusted input is anything the host did not build itself:

- `.loom` source from plugins (compiled at `.user` trust), widgets and received files (`.untrusted`), and run-time overrides;
- data that reaches a running document: state the host sets, `source` publications, async replies, tilemaps, sprite sheets and physics commands;
- media and packages: models (glTF, GLB, model payloads), audio, images, plugin archives, plugin metadata and signatures.

The property this page is about is **memory safety**: untrusted input must not cause an out-of-bounds read or write, a use after free or a type confusion in the host process. Resource limits (time, memory, element counts) are in [security.md](https://github.com/TelegramMessenger/Loom/blob/main/docs/security.md#runtime-limits). A Swift runtime trap (a failed precondition, an integer overflow, an invalid numeric conversion) ends the process. That is a crash, not memory corruption: the admission checks on this page reject most malformed input before it reaches a trap, but availability is not part of the guarantee.

Outside the engine's guarantee: the implementations of host library functions; Metal shader code (custom shaders need app trust, [shaders.md](shaders.md)); system frameworks that parse data themselves (Core Text, ImageIO, AVFoundation, the Security framework, Foundation's JSON and property-list parsers); and the C atomics in `LoomAtomic` and `Loom2DAtomics`, which operate only on engine-owned words.

## Guarantees

1. **External input is source.** Hosts compile `.loom` text; compiled `.loomb` bytes are loaded only when the host built them. The decoder validates every index, jump, size and depth it reads ([security.md](https://github.com/TelegramMessenger/Loom/blob/main/docs/security.md#decoding)).
2. **Document execution is bounds-checked Swift.** The compiler, the `.loomb` decoder, the interpreter, the kernel tier, actions, values, records, the standard library and the data parsers documents reach (JSON, regex, dates, rich text) use checked storage. The only pointer-shaped APIs on these paths are the four helpers listed under [Document execution](#document-execution), and none of them indexes memory with a document value.
3. **No unchecked exclusivity or unchecked builds.** No module uses `@exclusivity(unchecked)`, `-enforce-exclusivity=unchecked`, `unsafeFlags` or `-Ounchecked`.
4. **Raw pointers left in the engine address engine-owned storage.** Every index they use is produced by the engine; every value from a document, a payload or a public API is checked or clamped where it enters (the admission point), not inside the loop.
5. **Untrusted file formats are read by checked Swift or in a sandboxed helper.** Payload decoders use checked byte readers; archives, metadata and signatures are parsed by service modules meant to run in an App Sandbox helper, and the host re-checks their bounded replies.

## Inventory

Lines of Swift in `Sources/` that use an unsafe API or touch a raw base address, counted by `scripts/unsafe-inventory.sh` ([Reproducing the inventory](#reproducing-the-inventory)). A line is one use site; a site with separate Swift 6.2 and 6.4 forms counts twice. The counts are pinned in `docs/unsafe-inventory.json`, and `UnsafeInventoryTests` fails when a module grows, when a new module appears, or when a module shrinks without this table and the JSON being lowered too.

| Module | Lines | What they are |
|---|---:|---|
| `Loom3DPhysics` | 81 | Solver, collision and broad-phase loops over engine buffers ([below](#physics-2d-game-and-3d)) |
| `LoomUI` | 85 | System API interop and pixel loops over bitmaps the engine allocates ([below](#loomui)) |
| `Loom2D` | 64 | Solver, collision and particle loops over engine buffers |
| `LoomCore` | 46 | The field-access cache word, identity tests, layout scratch and `vDSP`, chart min/max, SHA-256 ([below](#document-execution)) |
| `LoomGame` | 43 | Tile collider, blocked-grid and A* loops |
| `Loom3D` | 24 | Metal buffer uploads and writes, frustum planes, the node walk, the glTF writer |
| `LoomTools` | 12 | The live-reload file-event callback context and the developer inspector's Unix socket |
| `LoomAssetServer`, `LoomTiledImport` | 5 + 5 | zlib inflate and CRC32 over `Data` buffers |
| `LoomWireBytes` | 4 | Appending integers and word arrays to `Data` (writes only) |
| `LoomAudio` | 2 | Copying checked sample arrays into `AVAudioPCMBuffer` channels ([below](#parsers-and-helper-processes)) |
| `LoomCMSVerifierServer` | 2 | Passing signature bytes to the Security framework |
| `LoomFuzz`, `LoomBenchSupport`, benches | 4 + 5 + 8 | Test and benchmark harnesses |

No unsafe API is used in `LoomCompiler`, `LoomGLTF`, `LoomModelPayload`, `LoomAudioPayload`, `LoomAssetClient`, `LoomAssetWire`, `LoomPayloadTransport`, `LoomServiceSandbox`, `LoomNavigation`, `LoomDeformables`, `LoomCommandLine` or `loomc`.

## Document execution

The interpreter keeps its operand stack, frames and locals in `ContiguousArray` storage behind `SafeBuffer` and `VMValues` (`Sources/LoomCore/VMStack.swift`). Every access is range-checked, and an out-of-range stack, local or operand read yields `null` instead of touching memory. Calls are limited to depth 32 (96 for tail calls), and every evaluation has a step budget (100,000 steps; 4,000,000 in app documents) after which it returns `null`. The kernel tier compiles expressions to register code over `ContiguousArray` registers; `Kernel.build` returns nil for any expression it does not support, and that expression runs in the interpreter.

Four helpers on these paths use pointer-shaped APIs without indexing by document values:

| Helper | Construct | Why it is safe |
|---|---|---|
| `LoomFieldSite`, the field inline cache (`Record.swift`) | `ManagedBuffer` element pointer, relaxed C atomics | The buffer holds exactly one initialised `UInt64`; the pointer never leaves the closure; the cached field index is used through a checked subscript (`i < values.count`) |
| Record and list identity (`Record.swift`, `LazyEdit.swift`) | `unsafeBitCast` of an array to a word, base-address comparison, `memcmp` of two `Value`s | Bit patterns are compared and never dereferenced; `memcmp` reads exactly `MemoryLayout<Value>.size` bytes of two local copies |
| The keyframe parse memo (`Motion.swift`) | `nonisolated(unsafe)` static | Every read and write holds `memoLock` |
| `sha256` in the standard library | `withUTF8` and a mutable buffer pointer into `CC_SHA256` | The input length comes from the string's own UTF-8 buffer and the digest array has exactly `CC_SHA256_DIGEST_LENGTH` (32) bytes |

The other `LoomCore` sites are outside the interpreter:

- layout scratch from `withUnsafeTemporaryAllocation` in the stack and overlay passes, sized to the child count. Sizes are indexed by child; the stack pass's index buffer holds flexible children from the front and shrinkable ones from the back, and the two counts together never exceed the child count. The shrink order is a checked array sorted once by priority, with a binary search per child, so the pass is O(n log n);
- lazy-row offsets computed with `vDSP` over `CGFloat` storage rebound as `Double` (the same size and alignment), after checking that heights and offsets have the row count and that a reflow range lies inside it;
- chart min/max and decimation loops whose windows are clamped to `0..<count` of the series.

`VMSafetyTests` runs about 230,000 random programs per run through the interpreter, the kernel tier and loop actions, with random jumps, slots, locals, operand counts and frame sizes, and checks that each one finishes or is rejected.

## Physics, 2D, game and 3D

`Loom3DPhysics`, `Loom2D`, `LoomGame` and `Loom3D` keep raw-pointer inner loops: `P2Buffer`/`P3Buffer` storage addressed through `unsafeAddress`, SIMD gather and scatter in the contact solvers (the 2D solver gathers contact rows with `loadUnaligned` from its own buffer), polygon views into the shared geometry rows, fixed collision scratch, tree traversal stacks, tile collider and blocked-grid loops, the A* heap, and the Metal instance and bone buffers. Bounds-checked storage in these loops more than doubles the cost of the 2D solver and adds about 60% to the 3D solver, so the data is checked once where it enters.

Untrusted values reach these loops only through admission points that check or clamp them, and the structures the loops read are built only by the engine:

- **Ids.** Every public call that takes a body, shape or joint id checks it before touching storage: getters with one unsigned compare against the slot count (storage never shrinks and every slot below the count stays initialised), mutating calls with `isValid` (in range and alive), shapes with `isLiveShape`, joints in range and alive. Ids stored inside a world are written by the world from live objects, and destroying a body unlinks its joints, contacts and tree proxies first.
- **Numbers.** Positions, rotations, velocities, impulses, forces, anchors, axes, shape sizes, densities, joint parameters, query shapes and transforms must be finite and within ±10¹² (`p2Valid`, `p3Valid` in `Admission.swift`). World settings are clamped (`P2WorldDef.validated`, `P3WorldDef.validated`, `P3Limits.validated`; workers 1…64). `step` takes `dt` in [10⁻⁷, 1] and 1…16 substeps. A rejected create returns -1 and sets `lastAdmissionError`; the 2D plugin reports it as a document diagnostic.
- **Geometry.** 2D polygons take at most 256 points and are reduced to at most 8 hull vertices, the fixed per-shape storage the narrow phase uses. 3D hulls are verified in `addPoly` (3…64 vertices, at most 128 faces, every face, plane and edge index in range) before any row is appended. Meshes need `indices.count % 3 == 0` and every index inside the vertex list. Heightfields need exactly `rows × columns` samples (at most 2M), and heights that are not finite or exceed ±10¹² become 0. Shape, contact and geometry-row totals are capped (2²², 2²² and 2²⁴) so `Int32` ids cannot overflow.
- **Collision scratch.** Clipping stops at 128 points, inside the 256-entry scratch; SAT reads at most 64 vertices and 128 faces; traversal stacks push only while two more entries fit in 256.
- **Game data.** Tilemaps are used only with 1…4096 tiles per side, at most 1M cells, 16 layers and 32 tilesets, and only layers whose gid count equals `width × height`; regions are clipped to the map. `LoomGridPathfinder` requires `blocked.count == width × height` and range-checks both ends; its raw-pointer overload is `package`. Gid streams are decoded with plain `Data` indexing. Atlas rects are computed with overflow checks and checked against the image before cropping.
- **Rendering.** Mesh uploads check every index against the vertex count and index counts against the buffer length (`MeshData.isValidForUpload`, `ModelPreviewPayload.validate`). Panel textures and drawables are limited to 1…16,384 pixels per side and the trust's texture cap before any conversion to `Int`. Each frame checks instance and bone counts against the actual `MTLBuffer` lengths before writing.
- **No escaping pointers.** Contact-event lists are returned as arrays. `visitTouching` and `visitContactImpulses` re-read the contact count on every iteration, so a callback that destroys bodies cannot make the loop read past the end.

`AdmissionFuzzTests` in `Loom3DPhysicsTests`, `Loom2DTests`, `LoomGameTests` and `Loom3DTests` generate about 1.67 million cases per run: random worlds, limits and geometry with malformed counts; extreme ids and numbers (`Int32.min`, ±0, subnormals, ±10¹²…10³⁸, ±∞, NaN); invalid queries; callbacks that destroy bodies mid-iteration; random tilemaps, Tiled documents, gid streams, sprite sheets, grids and navmeshes; and real documents driven with random state and `p2d.*`/`g3d.*` commands at every trust level.

## LoomUI

`LoomUI` talks to AppKit, Core Animation, Core Text, Core Graphics, vImage, CommonCrypto and Metal. Its unsafe sites fall into these classes:

| Class | Sites | Invariant |
|---|---|---|
| Pixel loops on engine bitmaps | Rounded image corners (`ImagePipeline`), the wallpaper gradient, the modal blank test (`ModalMorph`), colour-picker `vImage` buffers, `RasterSpace` readback | The bitmap is allocated by the engine (`LoomBitmap`, `CGContext`); loops run over the context's own width, height and bytes per row, and document values (corner radii, sizes) only shrink those ranges through `min`/`max` against the bitmap |
| Glyph buffers | `TextSystem` glyph ink, `PickerEmojiRaster` | Temporary buffers are sized by `CTRunGetGlyphCount` of the same run; the ink cache is 256 slots per font indexed by `glyph & 255`, created, read and purged under one lock |
| Text comparison | `TextMorph` prefix and suffix | 256-unit scratch filled by `getCharacters` with ranges inside both strings |
| Parallel rasterisation | `Flatten`, `Layers` | A buffer of exactly the job count, initialised before `concurrentPerform` writes each index once, then copied out and freed |
| Colour formatting | `ColorHex` | `withUnsafeBytes(of:)` reads a local nine-byte tuple (`#` and eight hex digits) as UTF-8; each digit comes from a checked array lookup of a value in 0…15 |
| Objective-C and CF interop | `Glass`, `Spoilers`, `Shaders`, `ImageSource`, `ModalMorph`, `LoomView` | `IMP`s are cast to their declared C signatures; the shader subclass's methods downcast to `LoomLayer` because only `LoomLayer` instances are given that subclass; CF values are cast after their type is known (`CFGetTypeID`, `CTRun` attributes); `sortSubviews` gets a pointer to a local that outlives the call |
| Ownership and locks | `LoomBitmap`, `ThemeImages`, `HostText`, `SwipeActions` | `calloc` backing is released once, by the `CGDataProvider` callback; `os_unfair_lock` storage lives as long as its object; a swipe track index is checked against the track count |
| Signatures required by AppKit | `Tooltips`, `TokenizedInput` | The `userData` pointer parameter is unused |

## Parsers and helper processes

| Input | Where it is parsed | What the host gets |
|---|---|---|
| `.loomb` from the host's compiler | `Document(data:)` in the host process, checked Swift | A validated document |
| JSON, regex, dates and rich text in documents | `LoomJSON` (checked Swift: 64 KiB, 8,192 values and depth 24 by default; duplicate keys refused on request), a bounded regex automaton, fixed-width date fields | Values within the runtime limits |
| Model, audio and GID payloads; asset replies | `ModelPreviewPayload.decode`, `LoomAudioPayload.decode`, `LoomAssetValuePayload.decode`, `LoomAssetArchivePayload`, all on `LoomWireBytes`: checked `Span` loads on macOS 10.14.4 and later, checked `Data` indexing on 10.13 | Typed payloads whose counts, ranges and lengths are verified (`validate(limits:)`) |
| Plugin archives (ZIP, deflate, CRC), legacy plist packages, JSON and plist metadata, legacy store records, localization tables | `LoomAssetService` (`LoomAssetProcessor.answer` in Telegram, `LoomAssetServer` in other hosts), for an isolated helper | Files, or a flat value record |
| CMS signatures | `LoomCMSVerifierServer`, for an isolated helper | Only the signer's signature, algorithm and signed attributes (`LoomCMSSignerRecord`, bounded); the host verifies the signature against its pinned leaf key itself |
| glTF and GLB | `LoomGLTF`: a nesting-depth scan, Foundation JSON, then checked buffer reads; positions must be finite and within ±10⁹ (`ModelPreviewPayload.maxPositionMagnitude`, the bound Loom3D applies when it loads a payload) | A `ModelPreviewPayload` the host validates again |
| Tiled maps in `tilemap(tiled:)` | The compiler: Foundation JSON, at most 8 MiB | Tilemap values, checked as in [Game data](#physics-2d-game-and-3d) |

The service refuses to answer unless it runs in an App Sandbox that cannot open the user's home directory (`LoomServiceSandbox.isActive`). Each operation has an input cap and a reply cap, at most two operations parse at a time, and a watchdog exits the helper when an operation overruns its deadline (2 s for values, 10 s for archives). `LoomAssetClient` refuses calls from the main thread, reserves the reply budget before sending, checks the reply's status, shape and size, every file path (at most 200 bytes, components of `A–Z a–z 0–9 - . _` that do not start with `.`, unique ignoring case), the file count (at most 128), per-file caps (128 KiB per source) and the 16 MiB total, and every value limit, and drops the connection after a malformed reply. Compile third-party source in a sandboxed process too (install the compiler through `LoomCompilation.compile`): the compiler is where Tiled JSON is parsed.

`LoomAudioClip(name:payload:)` accepts a payload built in code as well as one from `LoomAudioPayload.decode`: before it copies samples into the engine's buffers it checks 1 or 2 channels, a positive frame count that fits `AVAudioFrameCount`, a positive sample rate, and exactly `channels × frames` samples (the product checked for overflow), and throws `badFormat` otherwise. Clips loaded by name or from data also go through `decode`, which checks the payload's limits and every sample value.

## What a host still parses in its own process

A host has inputs of its own that never reach the engine's parsers: its own JSON and property lists, network responses, media files outside Loom documents. They are outside this page's guarantee. A host that runs documents, plugins or media it did not ship should, for each such input:

- read structured data that came from outside with `LoomJSON` (checked Swift, bounded) or in a sandboxed helper, rather than with Foundation's parsers in the app process;
- decode images, models and compressed audio for plugins in a sandboxed helper and accept only the bounded payloads the engine validates again (`ModelPreviewPayload.decode`, `LoomAudioPayload.decode`);
- keep a list of what it still parses in its own process, with the size bound of each.

## Testing

| Test | What it covers |
|---|---|
| `loomc fuzz` | Child-process fuzzing of `decoder`, `compiler`, `vm`, `runtime`, `json`, `regex`, `date`, `modelPayload`, `audioPayload` and `gltf`; the input and seed of every crash or hang are saved ([security.md](https://github.com/TelegramMessenger/Loom/blob/main/docs/security.md#fuzzing)) |
| `FuzzTests`; `ModelWireTests`, `GLTFImportTests`, `AudioPayloadTests` | Fixed slices of the decoder, compiler, VM, runtime, JSON, regex and date targets plus saved regressions; mutation fuzzing of the model, glTF and audio decoders |
| `VMSafetyTests` | About 230,000 random programs per run through the interpreter, the kernel tier and loop actions |
| `AdmissionFuzzTests` | About 1.67 million physics, 2D, game and 3D boundary cases per run |
| `LoomAssetTests` | Archive, metadata, CMS record and flat-value round trips; mutation fuzzing of the archive reader, the JSON parser and the reply decoders; duplicate paths and keys; main-thread and missing-connection refusal; watchdog termination |

The test suites in this table and the list-stability fuzzer (`ListStabilityFuzzTests`) pass under AddressSanitizer without diagnostics. `loomc fuzz` runs on a Release build; a ten-minute run generates about 3.8 million cases across the ten targets.

```sh
swift test --sanitize=address --scratch-path .build-asan --filter 'FuzzTests|VMSafetyTests|LoomAssetTests|LoomGLTFTests|AudioPayloadTests'
loomc fuzz --seconds 600 --seed 12345 --out /tmp/loom-fuzz
```

Fuzzing is evidence, not proof: the boundary is the Swift code of the checks on this page.

## Rules for new code

- Keep document execution free of unsafe APIs: the compiler, the decoder, the interpreter, kernels, the runtime, the standard library and anything that indexes with a document value. Use arrays, `ContiguousArray`, `Span` and checked subscripts.
- Use raw pointers only over storage the engine allocates and indexes, with an admission check at every public entry, a fuzz case that targets that entry, and an AddressSanitizer run.
- Never add `@exclusivity(unchecked)`, `-enforce-exclusivity=unchecked`, `unsafeFlags` or `-Ounchecked`.
- Parse a new untrusted format in a sandboxed helper that returns a bounded, flat record, and validate the record again in the host.
- `Span`, `MutableSpan` and `RawSpan` back-deploy to macOS 10.14.4 (`ContiguousArray.span`, `ArraySlice.span`, `Data.span`); `Array.span` and `InlineArray` need macOS 26. Keep a checked fallback for 10.13.
- A span must never need its type metadata. Below macOS 26 that metadata lives in `libswiftCompatibilitySpan.dylib`, whose x86_64 slice needs 10.14.4, so one reference makes a host that supports 10.13 fail to load there. Inlined, specialised span code needs no metadata; a span captured in a closure context or a heap box does. Check new span code with `nm -u <object> | grep SpanV` on Release builds for `x86_64-apple-macosx10.13` and `arm64-apple-macosx11.0`; it must print nothing.

## Reproducing the inventory

```sh
scripts/unsafe-inventory.sh
swift test --filter UnsafeInventoryTests
```

The script counts every line that matches `Unsafe*Pointer`, `withUnsafe`, `unsafeBitCast`, `unsafeDowncast`, `Unmanaged`, memory rebinding, `unsafeAddress`, `unsafelyUnwrapped`, `.allocate(`, `ManagedBuffer`, `nonisolated(unsafe)`, `@exclusivity(unchecked)`, `loadUnaligned`, `storeBytes`, `copyMemory`, `withContiguous(Mutable)StorageIfAvailable` and `.baseAddress`, then checks that no module uses unchecked exclusivity, `unsafeFlags` or `-Ounchecked`.

## Telegram packages

Telegram's own packages follow the same rule: no unsafe Swift. Where a system API only hands out memory through a pointer, a small C or Objective-C helper does the pointer work. A helper is allowed only when Swift has no safe way to reach that memory (IOSurface, CVPixelBuffer and CGBitmapContext storage, `mmap`, C callback contexts, signal handlers, and C APIs that take or return raw buffers). It must take explicit lengths, check every range against the owning allocation, and stay small. Logic that Swift can run over `Data` or arrays stays in Swift, unless a Release measurement shows a cost on a hot path. Bytes handed to Swift are wrapped with `-[NSData initWithBytesNoCopy:]` only after they are written: Swift `Data(bytesNoCopy:)` copies 14 bytes or fewer into inline storage and frees the buffer at once.

Lines these helpers add (`.c`, `.m`, `.mm` and `.cpp`, headers excluded), as of the unsafe-removal landing on beta 283821:

| Module | Lines | What they reach |
|---|---:|---|
| `BoundedMemoryNative` (`packages/BoundedInflate`) | 355 | Board words and the crash marker on an IOSurface, IOSurface byte ranges, heap bytes handed to `NSData` without a copy, drawing into owned bytes, row copies out of `CGDataProvider` data, file reads, SHA-256, callback-context tokens |
| `MediaDecodeTransport`, `MediaDecodeFFmpeg` | 353 | The IOSurface audio ring, plane offsets, CVPixelBuffer row copies and data providers, the NV12 thumbnail resample, the WebM vImage conversion, FFmpeg input sinks, decoded audio |
| `DocumentNative` | 61 | A digest over `CFData`, one mask byte from a CVPixelBuffer, the sqlite blob bind, the UTType check, Objective-C exceptions |
| `PlatformImageMac` (`packages/PlatformMac`), `ImageDecodeTransportNative` | 139 | vImage conversion of a CGBitmapContext in place, CGPDF name and string out-parameters, the dictionary apply callback, the home-directory probe, read-only IOSurface bytes |
| `AudioDecodeNative` (`packages/PlatformMac`), `TLottie` (`packages/TelegramXPC`) | 112 | AudioFile read callbacks over `CFData` and `AudioBufferList` planes, Lottie frames rendered into a checked IOSurface range |
| `SpeechNative` (`packages/OnDeviceSpeech`) | 88 | Mapping speech model files for the duration of the load |
| `DigestRounds` (`packages/BoundedInflate`) | 116 | No memory: the SHA-256 instructions of the processor on Linux and Windows, which take and return four-word vectors by value |

The NV12 thumbnail resample (`MDPixelBufferResampleYUV`) is logic, not memory access, but it stays in C because the safe Swift version over plane copies was 1.9 times slower in Release (1080p 5.6 to 10.8 ms, 12.3 ms at `-Osize`) with byte-identical output. It checks plane geometry, strides against the surface limit and the output size, and every size product for overflow.

`DigestRounds` is there because Swift has no way to use the SHA-256 instructions of a processor. It gets no pointer and no length: `SHA256Digest` reads each block of 64 bytes from its `Span`, passes the sixteen words by value and gets the new state by value. A processor without the instructions runs the Swift rounds.

Unsafe Swift left in those packages' `Sources`: LoomNative 21, NeuralActivityViews 15, LottiePlayer 12, AIAssistantUI 4, MediaPlayerCore 8, LiveCaptions 4, PerfLab 3, SceneEffects 3, TelegramXPC 3, TelegramMedia 2, MediaRecorder 1, OnDeviceSpeech 1. Each site has no pointer-free API (zlib streams, socket address structs, vImage and CVPixelBuffer memory, `DrawingContext` bytes, AudioUnit callbacks, AppKit signatures, the public Lottie `renderFrame(into:)` APIs), or the safe version was slower on a per-frame path: the audio renderer's frame fill (+23%) and overflow copy (+65%), the video chunk read (+17.5% per 512 KB chunk) and the NeuralActivity raster (+2 to 4%, mosaic +17 to 20%).

The feature packages that were left out of that landing keep: CallVideoLayer 7 (the per-frame libyuv I420 to NV12 write into `CVPixelBuffer` planes, checked by `i420PlanesCover`), ChatUI 5 (the bench's `thread_selfcounts`, which the SDK doesn't declare; the history lab's private `CGEventSetWindowLocation`; reading converted samples out of an `AVAudioPCMBuffer`), PeerInfoUI 2 (the expanded photo's vImage blur over its bitmap context) and ChatInputPanel 1 (`AVAudioPCMBuffer` samples). `AVAudioPCMBuffer` channels have a span API only from macOS 27, and `vImage_CGImageFormat` takes a colour space without `Unmanaged` only from macOS 10.15. Run delegates come from Loom's text spacer, which keeps their extents in a table and passes only an index.
