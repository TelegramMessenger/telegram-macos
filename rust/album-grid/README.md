# Album layout

`ChatAlbumGrid` of `packages/ChatCore/Sources/AlbumGeometry/ChatAlbumGrid.swift` in Rust: the sizes of the pictures, the largest size, spacing and scale go in; the frame and corners of each picture and the size of the album come out. `batches` groups pictures into albums of at most ten. Nothing is refused. The app doesn't call this crate yet.

`compare.py` runs the Swift file of the app beside the crate:

~~~sh
cargo build --release -p telegram-album-grid --example album_lines
python3 album-grid/compare.py target/release/examples/album_lines
~~~
