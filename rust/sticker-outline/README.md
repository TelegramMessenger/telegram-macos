# telegram-sticker-outline

`trace`: an RGBA square of up to 256 pixels goes in, the outline of its largest solid shape comes out in parts of the
side, or nothing. The app calls it through `rust/app/src/sticker_outline.rs`, for the sticker of a wallet card in
`packages/WalletUI/Sources/WalletUI/WalletStickerTutorial.swift`.

`compare.py OUT` builds the last Swift version of `StickerOutline` from Git history and compares 100,000 pictures.
