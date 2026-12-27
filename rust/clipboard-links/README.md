# clipboard-links

The links and files of a copied list on Linux (`text/uri-list`, GNOME's copied files, `text/x-moz-url`), as
`DesktopClipboardLinks` in `PlatformServices/PlatformLinux/DesktopClipboardFormat.swift` and `DesktopFileURI` read
and write them. It belongs to `rust/clipboard-format`, which reads the other contents of the same clipboard. The app
does not call this crate yet.

| Function | Swift |
| --- | --- |
| `links` | `DesktopClipboardLinks(data, format:)` |
| `contents` | `DesktopClipboardLinks.contents` |
| `file_url` | `DesktopFileURI.url` |
| `web_url` | `URL(string:)` kept only for `http` and `https` addresses |

`compare.py <build folder>` builds that Swift code and this crate and compares their answers. Not covered: reading the
clipboard itself and the pasteboard that offers these lists.
