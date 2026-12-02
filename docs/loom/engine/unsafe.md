# Unsafe Constructs, OS Availability, and Capability Audit in Loom

> The engine parts of this page are mirrored to the engine repo as [docs/unsafe.md](https://github.com/TelegramMessenger/Loom/blob/main/docs/unsafe.md). Edit them there first, then copy the change here. The Telegram parts (§3, the capability review of the Telegram host and its libraries) live only here.

This document inventories every unsafe construct in `packages/Loom/Sources/`, records real Swift 6.4.2 OS-availability verification against deployment target macOS 10.13, tracks safe replacements and Release benchmark results, summarizes ASan/TSan fuzzing, and audits library capabilities reachable at `.user` and `.untrusted` trust levels.

## 1. Unsafe Inventory (Baseline at `origin/loom`)

Summary counts across `packages/Loom/Sources/` (note `LoomCore/Binary.swift`, the `.loomb` decoder, is already 100% safe, and `LoomCompiler/SVG.swift` only has a helper named `scanUnsafe` that uses no unsafe Swift):

| Construct | LoomCore | LoomUI | Loom2D | Loom3D | Loom3DPhysics | Benches | Total |
|---|---:|---:|---:|---:|---:|---:|---:|
| `@exclusivity(unchecked)` | 132 | 302 | 0* | 0* | 0* | 0 | 434 |
| `-enforce-exclusivity=unchecked` (`Package.swift`) | — | — | target | target | target | — | 3 targets |
| `withUnsafeBufferPointer` / `UnsafeBufferPointer` | 61 | 3 | 8 | 4 | 8 | 0 | 84 |
| `withUnsafeMutableBufferPointer` / `UnsafeMutableBufferPointer` | 9 | 4 | 1 | 0 | 1 | 0 | 15 |
| `withUnsafeTemporaryAllocation` | 5 | 2 | 1 | 0 | 2 | 0 | 10 |
| `UnsafeMutablePointer` / `withUnsafeMutablePointer` | 40 | 8 | 27 | 0 | 27 | 8 | 110 |
| `UnsafePointer` / `withUnsafePointer` | 2 | 5 | 29 | 1 | 38 | 0 | 75 |
| `UnsafeMutableRawPointer` / `UnsafeRawPointer` | 1 | 10 | 11 | 0 | 5 | 0 | 27 |
| `withUnsafeBytes` / `withUnsafeMutableBytes` | 2 | 7 | 4 | 2 | 4 | 0 | 19 |
| `Unmanaged` | 1 | 5 | 0 | 0 | 0 | 1 | 7 |
| `unsafeBitCast` | 6 | 13 | 0 | 0 | 0 | 1 | 20 |
| `unsafeDowncast` | 2 | 3 | 0 | 0 | 0 | 0 | 5 |
| `withMemoryRebound` / `assumingMemoryBound` / `bindMemory` | 6 | 5 | 7 | 1 | 0 | 4 | 23 |
| `unsafeAddress` / `withoutActuallyEscaping` | 0 | 0 | 3 | 0 | 3 | 0 | 6 |
| C atomic headers (`LoomAtomic`, `Loom2DAtomics`) | 1 hdr | — | 1 hdr | — | shared | — | 2 headers |

*\*`Loom2D`, `Loom3D`, and `Loom3DPhysics` disable exclusivity checks globally via `swiftSettings: [.unsafeFlags(["-enforce-exclusivity=unchecked"])]` in `packages/Loom/Package.swift`.*

### Categorised Inventory Table

Reasons:
- **Bounds** = bounds-check removal on hot loops
- **CoW** = copy-on-write / uniqueness-check avoidance or concurrent disjoint writes
- **ARC** = retain/release avoidance
- **Scratch** = stack-allocated temporary scratch buffer
- **Reinterpret** = raw memory reinterpretation / bit-level equality / type punning
- **Exclusivity** = dynamic class-property exclusivity check (`swift_beginAccess`/`swift_endAccess`) removal
- **Interop** = C, CoreGraphics, CoreText, Metal, Accelerate/vImage, CommonCrypto, Objective-C runtime, or Mach/Darwin syscall ABI

#### `LoomCore`

| Site | Construct | Reason | Replacement | OS Requirement |
|---|---|---|---|---|
| `FastTree.swift:355-421` (`run`) | `withUnsafeBufferPointer`, `withUnsafeTemporaryAllocation`, `UnsafePointer` | Bounds, Scratch, ARC | `ContiguousArray` + `Span<ScalarOp>` / `Span<Value>` + `borrowing Value` (`read`); `InlineArray<64, Scalar>` scratch on 26.0+, audited fallback on older OS | `borrowing`: 10.13; `Span`: 10.14.4; `InlineArray`: 26.0 |
| `FastTree.swift:425-544` (`eval`, `read`, `field`) | `withUnsafeBufferPointer`, `UnsafeBufferPointer`, `UnsafePointer` | Bounds, ARC | `borrowing Value` for `read` and `LoomFieldSite.read(local:)`; `Span<Node>`/`Span<Int32>`/`Span<Value>` via `ContiguousArray` behind `#available(macOS 10.14.4, *)`, fallback for 10.13 | `borrowing`: 10.13; `Span`: 10.14.4 |
| `FastTree.swift:574-595` (`call`, `host`) | `UnsafeBufferPointer`, `withUnsafeTemporaryAllocation` | Scratch, Bounds | `Span<Value>` + `InlineArray<8, Value>` for `c <= 8` on 26.0+, audited fallback | `Span`: 10.14.4; `InlineArray`: 26.0 |
| `Expr.swift:129-143` (`Operand.value`) | `UnsafeBufferPointer`, `withUnsafeBufferPointer` | Bounds, ARC | `Span<Value>` + `borrowing Value` in `LoomFieldSite.read(local:)` on 10.14.4+, fallback for 10.13 | `borrowing`: 10.13; `Span`: 10.14.4 |
| `Expr.swift:315,356,388-585,818-986` (`VM`) | `withUnsafeBufferPointer`, `UnsafeBufferPointer` | Bounds, CoW | `Span<Value>` for `locals` and `args` (branching once at entry on `#available(macOS 10.14.4, *)`), fallback for 10.13 | 10.14.4 (fallback 10.13) |
| `LocalScope.swift:1-106` | `ManagedBuffer`, `unsafeDowncast`, `withUnsafeMutablePointer*`, `UnsafeBufferPointer` | ARC, CoW, single alloc | Encapsulate `ManagedBuffer` behind audited API with `#if DEBUG` bounds checks; expose `withSpan` (`Span<Value>`) on 10.14.4+ and keep `withValues` fallback for 10.13 | `Span`: 10.14.4 |
| `Record.swift:39-43` (`LoomShape.lock`) | `UnsafeMutablePointer<os_unfair_lock>` | Interop (lock) | Shared audited `LoomLock` (`OSAllocatedUnfairLock` on 13.0+, single audited `os_unfair_lock` fallback on <13.0) | 13.0 (fallback 10.13) |
| `Record.swift:47` (`recentShapes`) | `@exclusivity(unchecked)` | Exclusivity | Protected by `LoomShape.lock`; drop `@exclusivity(unchecked)` | 10.13 |
| `Record.swift:168-205` (`LoomFieldSite`) | `ManagedBuffer`, `unsafeDowncast`, `UnsafePointer<Value>`, C atomics | Interop (atomic IC), ARC | Replace `read(local p: UnsafePointer<Value>)` with `read(local value: borrowing Value)`; keep audited atomic inline cache (`LoomAtomic`) behind `LoomFieldSite` | `borrowing`: 10.13 |
| `Record.swift:326-349` (`sameStorage`, `==`) | `unsafeBitCast([Value] -> UInt)`, `withUnsafeBufferPointer` | Reinterpret, O(1) identity | Keep behind audited helper or `Span.isIdentical` (`ContiguousArray` / `Array.span` on 26.0+) if ≤ base; benchmark | 26.0 / audited |
| `LazyEdit.swift:23-38` (`identical`, `sameListStorage`) | `withUnsafeBytes` + `memcmp`, `unsafeBitCast`, `withUnsafeBufferPointer` | Reinterpret, O(1) identity | Audit/benchmark safe `Value` fast-identity vs `memcmp` (note padding-byte hazard under sanitizers); isolate in small audited helper if needed | 10.13 / audited |
| `LazyEdit.swift:47-92` (`find`) | `withUnsafeBufferPointer` | Bounds, Reinterpret | `ArraySlice.span` (`old[...].span`, `new[...].span`) behind `#available(macOS 10.14.4, *)`, fallback for 10.13 | 10.14.4 (fallback 10.13) |
| `LazyGrid.swift:127-128` (`fillGrid`) | `withUnsafeBufferPointer`, `withUnsafeMutableBufferPointer` | Bounds, CoW | `Span<CGFloat>` / `MutableSpan<CGFloat>` via `ArraySlice` / `ContiguousArray` behind `#available(macOS 10.14.4, *)`, fallback for 10.13 | 10.14.4 (fallback 10.13) |
| `Limits.swift:71` (`fits`) | `withUnsafeBufferPointer` | Bounds, ARC | `Span<Value>` via `items[...].span` behind `#available(macOS 10.14.4, *)` (or direct `for` loop if ≤ base), fallback for 10.13 | 10.14.4 (fallback 10.13) |
| `ListOps.swift:293,386,495` (`mergeSorted`, `mergeKeyed`, `ops`) | `withUnsafeBufferPointer` on `ArraySlice<T>` | Bounds | `left.span` / `right.span` directly on `ArraySlice<T>` behind `#available(macOS 10.14.4, *)`, fallback for 10.13 | 10.14.4 (fallback 10.13) |
| `ListOps.swift:810-833` (`LoomUnfairLock`) | `UnsafeMutablePointer<os_unfair_lock>` | Interop (lock) | Shared `LoomLock` (`OSAllocatedUnfairLock` on 13.0+, single audited fallback <13.0) | 13.0 (fallback 10.13) |
| `Layout.swift:18-24,965-966` (8 props) | `@exclusivity(unchecked)` | Exclusivity | Drop where static/zero-cost; group hot layout state if needed; verify with Release benches | 10.13 |
| `Layout.swift:338,503,631-639` (`overlay`, `stack`) | `withUnsafeTemporaryAllocation`, `UnsafeMutableBufferPointer` | Scratch | `InlineArray<16, CGSize>` / `InlineArray<16, Int>` + `MutableSpan` on 26.0+ for `count <= 16`, `MutableSpan` on 10.14.4+, fallback for 10.13 | 26.0 / 10.14.4 (fallback 10.13) |
| `Layout.swift:949-954,1114-1136,1154-1178` (`shift`, `refill`, `reflow`) | `withUnsafe[Mutable]BufferPointer`, `withMemoryRebound(to: Double.self)` | Interop (`vDSP`), Bounds | `Span`/`MutableSpan` for scalar loop in `reflow`; isolate `CGFloat`→`Double` `vDSP` bridge in a small audited helper with debug size/alignment assertion (`MemoryLayout<CGFloat>.stride == MemoryLayout<Double>.stride`) | 10.14.4 + audited `vDSP` bridge |
| `Runtime.swift:74-84` (`Element.withEach`) | `withUnsafeBufferPointer`, `assumingMemoryBound(to: Unmanaged<Element>.self)`, `_withUnsafeGuaranteedRef` | ARC, Bounds | `Span<Element>` + `(borrowing Element) -> Void` on 10.14.4+ / 26.0+ (verify 0 retain/release in asm & Release bench), fallback for 10.13 | 10.14.4 / 26.0 (fallback 10.13) |
| `Runtime.swift:21-69,95,405-511,579-1677` (115 props) | `@exclusivity(unchecked)` | Exclusivity | Drop where zero-regression; keep only measured hot properties that cannot be restructured without regressing `Element` ≤ 592 B or bench budgets | 10.13 |
| `Runtime.swift:1686-1731` (`eval`) | `withUnsafeBufferPointer`, `UnsafeBufferPointer`, `unsafelyUnwrapped` | Bounds, ARC | `Span<Value>` + `Span<Expr>` on 10.14.4+, safe optional binding where zero-cost | 10.14.4 (fallback 10.13) |
| `Runtime.swift:529,1970,1974,2012` | `unsafelyUnwrapped` | Nil-check removal | Replace with safe nil-coalescing / `if let` where zero-regression | 10.13 |
| `Style.swift:842-1071` (8 `Rare*Box.v`) | `@exclusivity(unchecked)` | Exclusivity | Measure dropping `@exclusivity(unchecked)`; keep only if Release bench regresses | 10.13 |

#### `LoomUI`

| Site | Construct | Reason | Replacement | OS Requirement |
|---|---|---|---|---|
| `Checkbox.swift` (4), `Counter.swift` (10), `Effects.swift` (2), `FireTimer.swift` (17), `Flatten.swift` (2), `GlassSegments.swift` (14), `LinearProgress.swift` (2), `PieChart.swift` (20), `Progress.swift` (20), `VoiceBlob.swift` (8) | `@exclusivity(unchecked)` (99 props across 10 non-hot widget/effect classes) | Exclusivity | Drop `@exclusivity(unchecked)`; verify zero regression | 10.13 |
| `Layers.swift` (99), `Renderer.swift` (82), `TextSystem.swift` (22) | `@exclusivity(unchecked)` (203 props on hot UI classes) | Exclusivity | Drop cold/non-hot properties and restructure where statically provable; measure hot classes against Release `screen-lab` + `ListBench` | 10.13 |
| `ImageSource.swift:22,33`, `Layers.swift:1251` | `Unmanaged<ImageLayer>`, `unsafeBitCast(to: CGImage.self)` | ARC, CF cast | Plain `static var loading: ImageLayer?` (scoped save/restore with `defer`), safe `CFGetTypeID` + `contents as? CGImage` (or `as! CGImage`) | 10.13 |
| `Flatten.swift:397,419`, `Layers.swift:416` | `UnsafeMutableBufferPointer<T?>.allocate` (3 duplicated sites) | CoW (concurrent disjoint writes) | Consolidate all 3 sites into ONE audited `LoomParallel.map` with `#if DEBUG` bounds checks | 10.13 (audited) |
| `SwipeActions.swift:858` | `withUnsafeMutableBufferPointer` | CoW / Bounds | `ContiguousArray<Track>` + `MutableSpan` on 10.14.4+ (or direct index) | 10.14.4 (fallback 10.13) |
| `TextSystem.swift:88-113` (`LoomGlyphInk.lock`, `tables`) | `UnsafeMutablePointer<os_unfair_lock>`, `UnsafeMutablePointer<Slot>.allocate` | Interop (lock), Bounds | Shared `LoomLock` + `ContiguousArray<Slot>` (eliminates manual `allocate`/`deallocate` and leak risk) + `MutableSpan` on 10.14.4+ | 13.0 / 10.14.4 |
| `TextSystem.swift:117-157` (`LoomGlyphInk.bounds`) | `Unmanaged`, `unsafeBitCast`, `withUnsafeTemporaryAllocation`, `UnsafePointer` | Interop (CoreText CFArray/CFDictionary), Scratch | Safe `InlineArray<64, CGGlyph>` / `InlineArray<64, CGPoint>` on 26.0+ for `n <= 64`, `Span` for glyph loop on 10.14.4+; audit CF bridging cost vs `CFArrayGetValueAtIndex` | 26.0 / 10.14.4 (fallback 10.13) |
| `ThemeImages.swift:9-10` | `UnsafeMutablePointer<os_unfair_lock>` (2 locks) | Interop (lock) | Shared `LoomLock` | 13.0 (fallback 10.13) |
| `OverrideSigning.swift:49-53` | `withUnsafeBytes` (3× `CCHmac*`) | Interop (`CommonCrypto`) | `CryptoKit.HMAC<SHA256>` behind `#available(macOS 10.15, *)`, keeping `CommonCrypto` fallback for 10.13–10.14 | 10.15 (fallback 10.13) |
| `WallpaperGradient.swift:149,153` | `withUnsafeBufferPointer`, `assumingMemoryBound`, `UnsafeMutablePointer<UInt8>`, `UnsafePointer<Float>` | Interop (`CGContext.data`), Bounds | `ContiguousArray<Float>` + `Span<Float>` and bounded `MutableSpan<UInt8>` on 10.14.4+ (plus `distanceSum > 0` guard against `NaN` trap) | 10.14.4 (fallback 10.13) |
| `ImagePipeline.swift:362,380,386,391` | `assumingMemoryBound`, `UnsafeBufferPointer`, `withUnsafeBytes` | Interop (`CGContext.data`), Bounds | Bounded buffer / `Span<UInt32>` / `MutableSpan<UInt32>` on 10.14.4+ behind explicit byte-count check | 10.14.4 (fallback 10.13) |
| `ModalMorph.swift:648` (`isMostlyBlank`) | `data.bindMemory(to: UInt8.self, ...)` | Interop (`CGContext.data`) | Bounded `UnsafeBufferPointer` / `Span<UInt8>` on 10.14.4+ | 10.14.4 (fallback 10.13) |
| `ModalMorph.swift:568-572,586-590` | `dlsym`, `unsafeBitCast`, `Unmanaged<CGImage>` (duplicated twice) | Interop (runtime `CGWindowListCreateImage` lookup) | Deduplicate into one small audited `windowListCreateImage` helper | 10.13 (audited interop) |
| `Bitmap.swift:26,60,68` | `UnsafeMutableRawPointer` (`calloc`/`free` + `CGDataProvider` release callback) | Interop (`CGContext` zero-copy backing) | Keep small audited `LoomBitmap` (required for `CGDataProvider` C release callback) | 10.13 (audited interop) |
| `ColorPicker.swift:425-426` | `withUnsafeBytes`, `UnsafeMutableRawPointer(mutating:)` | Interop (`vImage_Buffer`) | Keep behind audited `vImage` call (check `src.count >= rowBytes * height`) | 10.13 (audited interop) |
| `HostText.swift:271-273` | `UnsafeMutableRawPointer` callback signature | Interop (public API for BGRA bitmap draw) | Keep public ABI; audit callers for bounds | 10.13 (public API) |
| `Lens.swift:329` | `withUnsafeBufferPointer` -> `NSValue(bytes:objCType:)` | Interop (private `CAColorMatrix` ObjC struct) | Keep audited `withUnsafeBytes` / `NSValue` call | 10.13 (audited interop) |
| `RasterSpace.swift:37` | `withUnsafeMutableBytes` -> `CGContext(data:)` | Interop (`CGContext` pixel readback) | Keep audited `CGContext` call | 10.13 (audited interop) |
| `Glass.swift:44`, `ScrollHost.swift:32,33,374`, `Spoilers.swift:25` | `unsafeBitCast(IMP -> @convention(c))` | Interop (private AppKit/CoreAnimation selectors & super IMP) | Keep audited ObjC IMP dispatch wrappers | 10.13 (audited interop) |
| `Shaders.swift:102,692-711` | `withUnsafeBytes` (`DispatchData`), `unsafeBitCast(IMP)`, `unsafeDowncast` | Interop (`MTLDevice` library data, dynamic `CALayer` isa-swizzling) | Replace `unsafeDowncast` with safe `as? LoomLayer`; keep IMP/DispatchData interop | 10.13 (audited interop) |
| `TokenizedInput.swift:420`, `Tooltips.swift:5` | `userData: UnsafeMutableRawPointer?` | Interop (`NSViewToolTipOwner` ObjC protocol signature) | Unavoidable AppKit protocol requirement (parameter unused) | 10.13 (SDK protocol) |

#### `Loom3D`, `Loom2D`, `Loom3DPhysics`, and Benches

| Site | Construct | Reason | Replacement | OS Requirement |
|---|---|---|---|---|
| `Package.swift:25-27` (`Loom2D`, `Loom3D`, `Loom3DPhysics`) | `-enforce-exclusivity=unchecked` | Exclusivity | Test removing flag per target; keep only if Release `loom2dbench`/`loom3dphysbench` regresses | 10.13 |
| `Loom3D/Math3D.swift:78`, `Renderer3D.swift:371,392`, `Scene.swift:587` | `UnsafePointer<F4>`, `planes.withUnsafeBufferPointer` | Bounds, heap alloc avoidance | Value struct `FrustumPlanes` (6 inline `F4` fields) — eliminates heap `[F4]` allocation and all pointers! | 10.13 (faster + safe) |
| `Loom3D/Scene.swift:467` | `nodes.withUnsafeBufferPointer` | Bounds | `ContiguousArray<Node3D>` + `Span` behind `#available(macOS 10.14.4, *)`, fallback for 10.13 | 10.14.4 (fallback 10.13) |
| `Loom3D/Renderer3D.swift:13,14,390`, `Loom2D/Particles.swift:266` | `withUnsafeBytes`, `MTLBuffer.contents().bindMemory` | Interop (Metal GPU buffer upload) | Keep audited Metal buffer helpers with explicit capacity/length checks | 10.13 (audited interop) |
| `Loom2D/Solver.swift:38-50`, `Loom3DPhysics/Solver.swift:49-61` | `withUnsafe[Mutable]Bytes` (`laneValue`, `setLane`) | Bounds on `SIMD4` | Replace with safe `SIMD4` subscript `v[i]` (benchmark `loom2dbench`/`loom3dphysbench`) | 10.13 |
| `Loom2D/Tree.swift:263`, `Loom3DPhysics/Tree.swift:270,295` | `withUnsafeTemporaryAllocation(of: Int32.self, capacity: 256)` | Scratch | `InlineArray<256, Int32>` on `#available(macOS 26.0, *)`, fallback for older OS | 26.0 (fallback 10.13) |
| `Loom3DPhysics/Queries.swift:132-167` | `UnsafeMutablePointer<V3>.allocate(capacity: 8)` | Scratch (heap alloc per query!) | Stack value struct (8 inline `V3`s) / `InlineArray<8, V3>` — eliminates heap alloc and unsafe! | 10.13 / 26.0 |
| `Loom2D/Math.swift`, `Loom3DPhysics/Math.swift` (`P2Buffer`, `P3Buffer`, `P2PairMap`, `P3PairMap`) | `UnsafeMutablePointer`, `unsafeAddress` | CoW, Bounds, multi-worker disjoint writes | Add `#if DEBUG` bounds checks (`precondition(i >= 0 && i < count)`), keep audited container for lock-free parallel physics workers | 10.13 (audited) |
| `Loom2D/Collision.swift`, `Loom2D/Solver.swift` (gather/scatter), `Loom2D/World.swift`, `Loom3DPhysics/Collide.swift`, `Distance.swift`, `Solver.swift`, `World.swift` | Raw `Unsafe[Mutable]Pointer` views into physics buffers & SIMD4 AoS↔SoA gather/scatter | Bounds, Reinterpret (SIMD4 transpose), parallel workers | Keep audited pointer views where required for SIMD4 gather/scatter and multi-worker disjoint buffer slices; replace non-SIMD temporary allocations/proxies where safe & ≤ base | 10.13 (audited) |
| `Loom2D/Workers.swift`, `Loom3DPhysics/Workers.swift` | `UnsafeMutablePointer<Int32>` (`Loom2DAtomics`), `withoutActuallyEscaping` | Interop (C atomics), non-escaping job dispatch across persistent threads | Keep audited worker sync (`Synchronization.Atomic` requires 15.0; C11 atomics work on 10.13+) | 10.13 (audited interop) |
| `loombench/main.swift`, `loom2dbench/main.swift`, `loom3dphysbench/main.swift` | `withUnsafeMutablePointer`, `withMemoryRebound`, `unsafeBitCast` | Interop (`task_info`, `proc_pid_rusage`, `CGWindowListCreateImage`) | Benchmark harness only (not shipped in app); unavoidable Darwin syscall ABI | 10.13 (bench only) |

---

## 2. Verified OS Availability (Swift 6.4.2, Deployment Target macOS 10.13)

Verified by compiling real probe sources with `swiftc -parse-as-library -O` (Apple Swift 6.4.2, `swiftlang-6.4.2.1.9`, MacOSX27.2.sdk) across `x86_64-apple-macosx10.13`, `arm64-apple-macosx10.13`, `x86_64-apple-macosx10.14.4`, `arm64-apple-macosx11.0`, `arm64-apple-macosx15.0`, and `arm64-apple-macosx26.0`, plus `swift build -c release -Xswiftc -target -Xswiftc arm64-apple-macosx10.13` and `nm -u` symbol inspection on the resulting object files:

| Feature / API | Minimum macOS | Back-deploys below macOS 26? | Verified Notes (`nm -u` & compiler diagnostics) |
|---|---:|---|---|
| `~Copyable` structs | **10.13** | Yes (all targets) | Compiles cleanly at `x86_64-apple-macosx10.13` & `arm64-apple-macosx10.13`; no new runtime symbols. |
| Noncopyable generics (`<T: ~Copyable>`) | **10.13** | Yes (all targets) | Compiles cleanly at `x86_64-apple-macosx10.13` & `arm64-apple-macosx10.13`. |
| `borrowing` / `consuming` parameters | **10.13** | Yes (all targets) | Compile-time ownership convention; zero OS requirement. |
| `Span<T>`, `MutableSpan<T>`, `RawSpan`, `MutableRawSpan`, `OutputSpan<T>` | **10.14.4** | **Yes** (`@_alwaysEmitIntoClient`) | Fails at 10.13 (`'Span' is only available in macOS 10.14.4 or newer`); compiles at `x86_64-apple-macosx10.14.4` and `arm64-apple-macosx11.0` with **zero** macOS 15/26 runtime symbols in `nm -u`. |
| `ContiguousArray.span` / `.mutableSpan` | **10.14.4** | **Yes** | Back-deploys to 10.14.4! Always natively contiguous (no ObjC bridging). |
| `ArraySlice.span` / `.mutableSpan` | **10.14.4** | **Yes** | Back-deploys to 10.14.4! Allows `array[...].span` on macOS 10.14.4+. |
| `Data.bytes` (`RawSpan`), `Unsafe[Mutable]BufferPointer.span`/`.mutableSpan` | **10.14.4** | **Yes** | Back-deploys to 10.14.4! |
| `Array.span` / `Array.mutableSpan` | **26.0** | **No** | Fails below 26.0 (`'span' is only available in macOS 26.0 or newer`) due to `NSArray` bridging runtime entry point. Prefer `ContiguousArray` or `ArraySlice` (`array[...].span`) to cover macOS 10.14.4+. |
| `InlineArray<count, Element>` | **26.0** | **No** | Fails below 26.0 (`'InlineArray' is only available in macOS 26.0 or newer`). Use behind `#available(macOS 26.0, *)` with fallback. |
| `CryptoKit.HMAC<SHA256>` / `Accelerate.vDSP` Swift overlay | **10.15** | Yes (since Catalina) | Compiles behind `#available(macOS 10.15, *)` at target 10.13. |
| `os.OSAllocatedUnfairLock` | **13.0** | Yes (since Ventura) | Compiles behind `#available(macOS 13.0, *)` at target 10.13 (`withLockUnchecked` avoids `@Sendable` friction). |
| `Synchronization.Atomic` / `Synchronization.Mutex` | **15.0** | Yes (since Sequoia) | Compiles behind `#available(macOS 15.0, *)` at target 10.13. |

Key engineering takeaway: **`ContiguousArray.span`/`.mutableSpan` and `ArraySlice.span`/`.mutableSpan` back-deploy all the way to macOS 10.14.4** (every Apple Silicon Mac and virtually every Intel Mac), leaving the unsafe fallback active only on macOS 10.13–10.14.3! Meanwhile `~Copyable` and `borrowing`/`consuming` work unconditionally on macOS 10.13+.

Spans must never need their type metadata. Below macOS 26 the metadata of `Span`, `MutableSpan`, `RawSpan` and `OutputSpan` lives in `libswiftCompatibilitySpan.dylib`: one reference to it in any slice of any binary makes Xcode bundle that library, whose x86_64 slice needs macOS 10.14.4, and `buildbox/verify-x86_64-loading.py` fails the build because the app supports 10.13. Inlined, specialized span code needs no metadata. A heap box or a closure context holding a span does: Swift 6.2 boxed `let code = ka.mutableSpan` in the kernel's `dispatch` (a malloc per call plus a capture descriptor naming `MutableSpan<KI>`), while `let code = ka.span` and `var s = sa.mutableSpan` stay in registers. Check new span code with `nm -u <object> | grep SpanV` on a Release build for `x86_64-apple-macosx10.13` and `arm64-apple-macosx11.0`; it must print nothing.

---

## 3. Capability Review & Release Isolation

### Release Isolation Verification

1. **Screen overrides (`Telegram-Mac/packages-integration/hooks/LoomUIInstall.swift`):**
   - `loomScreenOverrides` (lines 54–63): returns `nil` outside `#if DEBUG`. No override directory is watched or loaded in Release.
   - `loomRequiresSignedOverrides` (lines 65–71): returns `true` outside `#if DEBUG` (defense-in-depth).
   - `loomOverrideTrust` (lines 73–79): returns `.user` outside `#if DEBUG` (defense-in-depth).
   - `LoomUIEnvironment` is constructed exclusively with these three values (`LoomUIInstall.swift:506, 513`).
2. **Chat Loom source preview:**
   - `Telegram-Mac/packages-integration/hooks/LoomDebugPreview.swift` is wrapped entirely in `#if DEBUG ... #endif` (lines 1–220).
   - `Telegram-Mac/packages-integration/hooks/ChatMediaUIHooksInstall.swift` (lines 31–36) gates `LoomDebugPreview.canOpen`/`open` inside `#if DEBUG ... #endif`.
   - Debug previews accept only `.loom` source at untrusted trust and compile through XPC. In Release, attachments fall through to macOS QuickLook.
3. **Message widgets and XPC isolation**
   - `HTMLBubbleState` uses the remote Twidget renderer for message widgets. `TwidgetRemoteRendering.inProcess` returns `nil` in Release. If the remote renderer is unavailable, the app shows `TwidgetUnavailableRenderer`.
   - The app connects to `WidgetService.xpc`; it hosts the widget JavaScript engine, validator and renderer. `WidgetEngineService` and `WidgetRenderService` default to `requiresSandbox = true` and check the app sandbox entitlement and `APP_SANDBOX_CONTAINER_ID`.
   - The widget XPC protocol combines widget engine, render, validator and payload interfaces. It exposes no Loom registry or Loom storage broker. The separate `LoomStoreXPC` API binds a namespace when the host exports a session. The Telegram Loom store hook binds storage for screen controllers.
   - The widget host has a separate capability surface. `HTMLWidgetContext` provides locale, chat type when available, and viewer fields when bot queries are enabled. `HTMLWidgetStorage` scopes local and session storage to the account and message or bot profile. The bridge in `HTMLBubbleState` delegates public data subscriptions, bot queries, wallet requests, copy and link actions to the app. The chat host checks the mini-app policy for bot and wallet requests and copy protection for clipboard writes. Opening links requires a live, visible slot and recent input.
   - `packages/WidgetUI` renders bundled Telegram screens at `.app` trust. These include the empty chat and recent peers cards.
4. **Trust enforcement in engine:**
   - Checked at compile time (`LoomCompiler/Codegen.swift:132`), load time (`LoomCore/Library.swift:200`), and resolution/runtime (`LoomCore/Library.swift:208-213`), requiring `trust.allows(function.access)` (`access.rawValue <= trust.rawValue`). Default runtime/view trust is `.untrusted`.

The Release entry points traced here keep external Loom attachments and message widget execution out of the Telegram process. This verification is based on the source and build guards.

### Library Functions Available to an Untrusted Loom Host

An external message widget has no Loom host and cannot invoke these functions. In a Loom host, `.untrusted` can call implemented `.public` capabilities. The registry adds 48 public standard functions to the Telegram declarations:

- `format` and `text` expose ten formatting and parsing functions.
- `time` exposes three clock sources. `motion.reduced` reads the system Reduce Motion preference.
- `p2d` exposes 19 functions and `g3d` exposes 15. Their actions affect the calling document's simulation. Their sources and queries read its world. They require the host to install the corresponding plugin.

Out of 2,448 declared functions in `packages/LoomTelegram/Sources/LoomTelegram/TelegramLibraries.swift`:
- **2,277** are `.app` (unreachable by `.user` or `.untrusted`).
- **88** are `.public` (60 explicit `.public` + 28 relying on `LoomFunction.init`'s default `access: LoomAccess = .public`).
- **83** are `.user`.

All 88 `.public` functions reachable at `.untrusted` trust fall into two groups:

1. **81 pure formatting / validation / layout helpers** (no side effects, no user data access):
   - `ai.routineEvery`, `ai.routineIntervals`, `ai.appendShortcutStep`
   - `calls.countdown`, `agentPicker.singleLine`, `tonFunding.amount`, `vcard.displayText`
   - `inviteDetails.monthlyRevenue`, `starPurchase.inline`, `starReactions.{sliderPosition, amountAt, shortCount, colors, inlineStar, badgeLayout}`, `stars.promoAppSpans`
   - `walletDetails.{table, scramble, scrambleIntro, hero}`, `walletAmount.hero`, `usernames.filter`, `inputURL.decode`, `loginEmail.isValid`
   - `fragmentPrice.{limits, correct, valid}`, `giftOffer.{tonAmount, amountLabel, fiat, amountValue}`, `onchainOffer.filterInput`
   - `monetization.adInfoSpans`, `suggestedPost.{starsLabel, usdEstimate, dateLabel}`, `checkout.{previewSpans, termsSpans, tipRows}`
   - `newPoll.{filterText, formatDeadline}`, `suggestPost.usd`, `messagesPrivacy.{stars, usdAmount, priceInput}`, `chatExport.size`
   - `auctionList.countdown`, `auctionBid.{countdown, starsLabel}`, `assistantSidebar.symbol`, `storyLink.url`
   - `groupEmojiPack.shortName`, `groupStickerSet.mentionLinks`, `restricted.{isBanned, toggle, normalize, interval}`
   - `giftLink.columnWidth`, `marketplace.{textWidth, remainingTime}`, `affiliateLink.{displayLink, linkText}`
   - `starGiftNftValue.{labelWidth, listingSpans}`, `newTodo.pasteTasks`, `translate.languageMenu`, `createBot.suffix`
   - `RequestJoinMemberList.noticeText`, `premiumStatus.duration`, `selectPeers.formatCount`
   - `passport.{isValidEmail, filterLatin, clampDate}`, `starGiftSell.filterTonInput`, `walletTransaction.filterComment`, `walletSend.filterComment`
   - `giftPreview.{filterMessage, appendEmoji, formatTimer}`, `emojies.{duration, skinVariants}`
2. **7 `store.*` functions** (relying on default `.public` access, intentionally `.public` per `docs/loom/engine/storage.md`):
   - `store.get`, `store.keys`, `store.usage` (pure), `store.watch` (source), `store.set`, `store.remove`, `store.clear` (actions).
   - Scoped exclusively to the host-assigned namespace; no-ops returning `nil` if the host does not bind a `LoomStoreLibrary`. Quota- and rate-limited (`LoomStoreLimits`).

**Design finding:** `LoomFunction.init` defaults `access` to `.public`. The 48 standard declarations and 29 Telegram declarations rely on it, including the document-scoped actions and sources above. Requiring an explicit access level would make future capability reviews easier.

### Library Functions Reachable at `.user` Trust

The registry declares 219 eligible functions at this tier (82 `.user`, 89 Telegram `.public`, 48 standard `.public`). Only implementations installed by the host are callable. On supported systems, `LoomView` also allows custom document shader compilation at `.user` and above. `.untrusted` gets only the curated shaders and their bounded arguments.

The host supplies the initial state, theme, localization, image sources and native control factories. A `.user` document can use factories that its host installs, subject to the native-view cap. Hosted text requires `.app`. Below `.app`, drag hover exposes data kinds and the explicit drop delivers the payload.

Non-action `.user` functions (10 total):
- Sources: `account.isPremium`, `device.systemName`, `lockdown.state`, `ui.after`, `vcard.details`, `walletIntro.state`, `walletHero.artwork`
- Pure: `inviteDetails.dateTime`, `giveaway.fullDate`, `giveaway.prizeSubscriptions`

UI-only `.user` actions (38 total, including local dialogs, focus, animation, haptics and VoiceOver):
- Global `ui.*`: `ui.confirm`, `ui.choose`, `ui.confirmOption`, `ui.menu`, `ui.popover`, `ui.pickDate`, `ui.toast`, `ui.done`, `ui.closeModals`, `ui.reveal`, `ui.revealMinimal`, `ui.alert`, `ui.info`, `ui.shake`, `ui.shakeWhole`, `ui.focus`, `ui.unfocus`, `ui.pass`, `ui.success`, `ui.beep`
- Per-screen UI/call chrome: `savedTag.showSuccess`, `starReactions.haptic`, `walletHero.replay`, `giftOffer.confirm`, `suggestedPost.pickDate`, `auctionBid.balanceHaptic`, `altTab.announce`, `terms.styleDecline`, `groupCallScreen.{zoomWindow, setWindowPinned, togglePeersHidden, focusVideo, pinVideo, unpinVideo, dismissTooltip, setShowConferenceKey, confirm, confirmOption}`

#### Flagged `.user` Actions That Act on the User's Behalf Without Confirmation

No `.user` or `.public` function can send messages, initiate payments/transfers, mutate account/privacy settings, log out, or read/write arbitrary filesystem paths (all such actions are `.app`). However, the following `.user` actions perform external or user-visible side effects without an unconditional confirmation prompt:

| Severity | Function | Scope | Behaviour | Flag / Recommendation |
|---|---|---|---|---|
| **High** | `navigate.link` | **Global** (`telegramLoomLibraries`) | Calls `confirmLockdownCategory(.links)` then `NSWorkspace.shared.open(url)` on arbitrary `args[0]` string. | **Unconfirmed arbitrary URL / scheme launch when Lockdown Mode is off** (including non-HTTP schemes like `file://` or app URL schemes). Restrict schemes to `https:`/`http:` and prompt outside Lockdown Mode, or raise to `.app`. |
| **High** | `terms.openLink` | Per-screen (`TermsLoomLibrary`) | Calls `LinkHooks.shared.openExternalLink(args[0].text, false)` (`confirm = false`). | Opens arbitrary URL in browser without confirmation. Pass `confirm = true` or raise to `.app`. |
| **High** | `usernames.fragment` | Per-screen (`UsernameLoomLibrary`) | Calls `LinkHooks.shared.openExternalLink("fragment.com/username/\(name)", false)`. | Opens browser URL without confirmation (`name` comes from document args, unescaped). Raise to `.app` or confirm. |
| **Medium** | `ai.openHarness` | Per-screen (`AIAssistantSettingsLoomLibrary`) | Calls `AIAssistantService.openHarness(connect:)` — launches external Dictator app (optionally on its connect screen) without confirmation. | External app launch without confirmation. Raise to `.app`. |
| **Medium** | `language.openPlatform` | Per-screen (`LocalizationPreviewLoomLibrary`) | Calls `LinkHooks.shared.openExternalLink(info.platformUrl, false)` when `args[0] == info.languageCode`. | Opens browser without confirmation (mitigated: URL fixed by host `info.platformUrl`). |
| **Medium** | `paymentsReceipt.openLink` | Per-screen (`PaymentsReceiptLoomLibrary`) | Calls `LinkHooks.shared.globalLinkExecutor().processURL(link)` for key in host `links` dict. | Executes link without confirmation (mitigated: restricted to host-supplied `links` map). |
| **Medium** | `navigate.faq`, `navigate.support`, `navigate.aiChat`, `navigate.createChannel`, `navigate.premium`, `navigate.passcode`, `navigate.storage`, `navigate.aiAgentAccess`, `navigate.back` | **Global** (`telegramLoomLibraries`) | Navigates the app window (FAQ/support chat, channel creation, Premium sheet, settings screens). `navigate.support` checks Lockdown chat policy; `navigate.faq` opens FAQ without confirmation. | `navigate.createChannel` and `navigate.faq` should be `.app` if `.user` overrides are ever enabled in Release. |
| **Medium** | `quickSwitcher.{openChat, openTopic, switchAccount, addAccount, accountsLimit}`, `altTab.open` | Per-screen (`QuickSwitcherLoomLibrary`, `AltTabSwitcherLoomLibrary`) | Switches active account (`switchToAccount`), starts auth flow, or navigates to arbitrary `PeerId` without confirmation. | Account switching (`quickSwitcher.switchAccount`) and auth start (`quickSwitcher.addAccount`) act on account state; raise to `.app`. |
| **Medium** | `giftLink.{share, openPeer, openMessage}`, `similarChannels.premium`, `storyStealthMode.openPremium` | Per-screen | Opens share sheet, peer info, message (`openMessage` checks Lockdown), or Premium sheet without confirmation (cannot send/pay without user completing the presented sheet). | Low direct risk because user must still confirm in the presented sheet, but raising `giftLink.share` to `.app` tightens least-privilege. |
| **Low** | `vcard.copy` (**Global** via `VCardLoomLibrary.install`), `collectible.copy`, `businessLinks.copy`, `giftLink.copy`, `groupCallInviteLink.copy`, `walletCollectible.copy`, `folderEditor.copyLink`, `starTransaction.copy` | 1 Global + 7 Per-screen | Writes to the system clipboard (`NSPasteboard`) silently without confirmation. | Silent clipboard overwrite; `vcard.copy` is globally installed. Acceptable for explicit user taps, but a `.user` document could invoke it from `on appear`. |

---

## 4. Replacements and Release Benchmarks

- `LoomCore/Runtime.swift`: `Element.withEach` borrows each element from an `ArraySlice.span` on macOS 10.14.4 and later; older systems keep the unmanaged buffer traversal. The OS check runs once per call.
- `LoomUI/SwipeActions.swift`: swipe simulation mutates one `MutableSpan` over a `ContiguousArray<Track>` on macOS 10.14.4 and later; older systems use the buffer path.
- Both measured with `loom-bench` (Release, medians of 5 alternating runs, base -> change, M instructions): members10k open 93.80 -> 93.68, update 80.44 -> 80.69, scroll/step 1.598 -> 1.601; chatrows5000 open 137.63 -> 138.07, update 125.61 -> 125.39, scroll/step 0.854 -> 0.856; grid500 open 16.62 -> 16.22, update 6.059 -> 6.069; packs250 open 21.41 -> 21.11, update 8.884 -> 8.883, scroll/step 0.639 -> 0.639. Every phase is within 1%. An earlier whole-process screen-lab gifts500 run (+0.8%) was within noise.
- `LoomUI/TextSystem.swift`: readers of layout, warm and eviction counts use the same lock as the shaping and cache code that updates them. The fix uses `NSLock` across the deployment range.

The recovered worktree edits for lock wrappers, image and bitmap processing, raster batching, glyph storage, signing and shader casts are saved in the local `tools/screen-lab/.build/unsafe-resume` directory. Their performance is unverified. The other sites in the inventory still need evaluation, including the Loom2D and physics buffers and their target-wide exclusivity settings.

The Release comparison base was `origin/loom` at `4aab0a7a6d`. The fresh `screen-lab` build stopped when Xcode's Metal launcher failed to locate the installed toolchain. A prebuilt lab completed one `chatlistmain 100` run and returned instruction counts and physical footprint. Its provenance was insufficient for the Release comparison. The command environment also rejected `nice` and the linked worktree's Git index lock. No code change passed the commit gate.

The isolated Release frustum test processed 4.8 million box checks per run across four alternating pairs at one-minute load 11.27. Both variants returned the same visibility count. The first safe implementation used six inline plane fields and increased instructions, so it was dropped. A SIMD prototype stayed in scratch because the load exceeded the cutoff during its measurement windows.

| Frustum implementation | Million instructions, median | Physical footprint (KiB) | Peak RSS (KiB) |
|---|---:|---:|---:|
| Baseline | 433.681 | 1920.445 | 5808 |
| Six inline fields | 488.537 | 1904.445 | 5808 |

## 5. ASan / TSan Fuzzing Results

The compiler fuzzer alternates generated token streams with byte mutations of valid `.loom` source. The standard sanitizer slices exercised 1,500 source cases, 1,500 binary mutations, 3,000 VM cases, 120 random runtime cases and the saved regression cases. List testing used six seeds per randomized mode and 16 recorded traces. The sanitizer builds used SwiftPM's native builder with the standalone Metal shader benchmark temporarily omitted from the manifest. The manifest was restored afterward.

- **ASan** produced no memory diagnostics. The initial run completed 54 tests. All seven list-stability tests failed on layout or scroll assertions and the same seven failed on `origin/loom` under ASan. The Release isolation assertions passed.
- **TSan** found an unlocked read of the text-layout count during background shaping. `TextCacheLRUTests.testCountersWhileWarmingTextOnAnotherThread` reproduced the race with the baseline source. After the fix, all 12 fuzz and text cache tests passed without sanitizer diagnostics with TSan's platform symbolizer disabled. The broad run with symbolization enabled reported a thread leak in Xcode's `DebugSymbolsDT` Spotlight query.
- **Swipe assertions** for keyframe timing also reproduced on `origin/loom`, with four assertions failing in three tests. The follow-up passed all six text cache tests and reported no new Loom sanitizer issue.
