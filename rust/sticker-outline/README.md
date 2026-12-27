# telegram-sticker-outline

`StickerOutline.trace` of `packages/WalletUI/Sources/WalletUI/Portable/StickerOutline.swift`: an RGBA square of up to
256 pixels goes in, the outline of its largest solid shape comes out in parts of the side, or nothing.
The app does not call this code yet.

`compare.py OUT` builds the Swift source of the app beside this crate and compares 100,000 pictures.
