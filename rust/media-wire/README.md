# Requests of the media decoding helper

`command(kind, data)` reads a request as `MediaDecodeCommand(kind, data)` of `packages/MediaDecodeXPC` reads it, with the reading half of `MediaEncodeFormat`, and `Command::data` writes it as `MediaDecodeCommand.data` does. For reading, `None` is where Swift refuses the request. Byte and text fields borrow the request. The app reads compound requests through `header`. Close and finish still use the platform reader for their single stream number. Supply and write keep the body in the caller. The header still has to account for every byte.

`compare.py` compiles the previous Swift implementation from Git (`70fe544e`, required in a shallow checkout) and compares every value on random, cut, changed and oversized requests (`--bench` for times).
