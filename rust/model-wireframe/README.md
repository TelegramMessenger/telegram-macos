# Model wireframe

This crate expands indexed triangles into the thicker edge triangles used by Telegram's 3D model viewer. A single call consumes the mesh slices for one model. The return value owns its positions, optional normals, optional texture coordinates and indices. Each output mesh carries the original material index.

The model-wide sampling step is computed before processing individual meshes. Sampling restarts at each mesh. Faces with out-of-range indices or zero area are skipped, output mesh order is retained and empty outputs are removed. The limits on total input vertices, triangles and meshes match the standard Telegram model payload. A partial attribute array is treated as absent, as in the source function.

The source blends one weighted corner component at a time and computes the two additions in order. For finite outside positions, it preserves the original sign of an exactly zero result by examining the signs of all three contributions. Each inner vertex and each attribute uses the original multiplication and addition order.

## Tests and Swift comparison

From the rust workspace:

~~~sh
cargo test --offline --locked -p telegram-model-wireframe
cargo test --offline --locked --release -p telegram-model-wireframe
cargo build --offline --locked --release -p telegram-model-wireframe --example wireframe_lab
python3 model-wireframe/compare.py --rust target/release/examples/wireframe_lab --directory scratch/model-wireframe --check-copies
~~~

On Windows add .exe to the example file name. The comparison generates 2,573 synthetic cases including four large grids. By default it checks the complete Rust result against the hashes recorded from the unmodified Swift function. Pass --swift with the path to a reference runner to compare the actual bytes from both executables. The optional copy check also compares the output of the Rust laboratory path that deep-copies all input and output arrays.

The recorded reference uses Loom 411869a86767ef95c17ab6398cb04ed27016e7f1 and the Telegram generator blob c5dcb77f2d5883cd37ebeca55a38e58f44a4e16b. [Swift generator](https://github.com/TelegramMessenger/telegram-macos/blob/577c12218d6b696edf87fdfa2d058a6cfb768cd1/packages/ModelPreviewUI/Sources/ModelPreviewScene/ModelPreviewWireframe.swift)
