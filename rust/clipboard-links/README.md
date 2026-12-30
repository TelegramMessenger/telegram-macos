# clipboard-links

The links and files of a copied list on Linux (`text/uri-list`, GNOME's copied files, `text/x-moz-url`), as
`DesktopClipboardLinks` in `PlatformServices/PlatformLinux/DesktopClipboardFormat.swift` and `DesktopFileURI` read
and write them. It belongs to `rust/clipboard-format`, which reads the other contents of the same clipboard. The Linux app reads lists through `read`, using Foundation for decoded file paths and keeping the web addresses normalized by Rust. Writing stays in Swift.

| Function | Swift |
| --- | --- |
| `links` | `DesktopClipboardLinks(data, format:)` |
| `contents` | `DesktopClipboardLinks.contents` |
| `file_url` | `DesktopFileURI.fileURL` |
| `web_url` | `URL(string:)` kept only for `http` and `https` addresses |

`compare.py <build folder>` builds the pre-switch Swift code from Git at `4050e34c` and this crate and compares their answers. Not covered: reading the
clipboard itself and the pasteboard that offers these lists.
