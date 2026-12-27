# Requests of the media decoding helper

`command(kind, data)` reads a request as `MediaDecodeCommand(kind, data)` of `packages/MediaDecodeXPC` reads it, with the reading half of `MediaEncodeFormat`, and `Command::data` writes it as `MediaDecodeCommand.data` does. For reading, `None` is where Swift refuses the request. Byte and text fields borrow the request. The app does not call this code yet.

`compare.py` compiles the Swift source of the app beside the crate and compares every value on random, cut, changed and oversized requests (`--bench` for times).
