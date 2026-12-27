# Album layout

`ChatAlbumGrid` of `packages/ChatCore/Sources/AlbumGeometry/ChatAlbumGrid.swift` in Rust: the sizes of the pictures, the largest size, spacing and scale go in; the frame and corners of each picture and the size of the album come out. The app lays out its albums with it (`rust/app`); nothing is refused. `batches`, which groups pictures into albums of at most ten, has no caller in the app yet.

`tests/swift.txt` holds answers of the Swift code that this replaced.
