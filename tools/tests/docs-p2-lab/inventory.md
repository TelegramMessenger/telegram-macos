# docs-p2 round 1: inventory before edits

Branch: `isolate/docs-p2`. Line numbers below refer to the starting worktree, not the historical night branch. No app build, signing, commit or push is authorized in this round.

| External source / sink | Starting call sites | Boundary at start |
|---|---|---|
| Chat, send preview, story reply, live story rich paste | `packages/ChatUI/Sources/ChatUI/ChatInputView.swift:2671`; `packages/PreviewSenderUI/Sources/PreviewSenderUI/PreviewSenderController.swift:3438`; `packages/StoriesUI/Sources/StoriesUI/StoryInputView.swift:831`; `packages/StoriesUI/Sources/StoriesUI/StoryLiveStreamInputView.swift:224` | AppKit RTF/RTFD import in app |
| Text-view drag / default paste | `packages/InputView/Sources/InputView/ChatInputTextView.swift:1697`, `:1735` | Delegate then AppKit fallback; requires separate audit |
| Received Markdown preview / assistant document | `packages/InstantPageUI/Sources/InstantPageUI/MarkdownInstantPage.swift:994`, `:1027`; `Telegram-Mac/packages-integration/hooks/LocalAgentHooksInstall.swift:2234` | AppKit native Markdown in app; embedded image decoding needs same boundary |
| Received SVG wallpaper / gift pattern | `packages/TelegramMediaUtils/Sources/TelegramMediaUtils/FetchCachedRepresentations.swift:235`; `packages/TelegramMediaUtils/Sources/TelegramMediaUtils/WallpaperCache.swift:216`; `packages/TelegramMediaUtils/Sources/TelegramMediaUtils/MediaUtils.swift:2352` | ImageDecodeService synchronous SVG wrapper, not DocumentService |
| Prepared vector thumbnails | `packages/TelegramMediaUtils/Sources/TelegramMediaUtils/MediaUtils.swift:388` | ImageDecodeService prepared-vector operation |
| Web/bot favicon | `packages/WebAppUI/Sources/WebAppUI/WebsiteController.swift:50`, `:53` | ImageDecodeService generic image + NanoSVG fallback |
| General received/pasted/dropped SVG image bytes | `packages/ImageDecodeXPC/Sources/ImageDecodeXPC/RemoteImageSource.swift:291`, `:303`, `:313`; callers in candidate file | ImageDecodeService or general AppKit importer; image-kind routing requires audit |
| Quick Look received files | `packages/GalleryUI/Sources/GalleryUI/QuickLookPreview.swift:73`, `:315` | Original file URL handed to system Quick Look |
| Staged drop thumbnails | `packages/ChatUI/Sources/ChatUI/ChatInputStagedFilesView.swift:323` | Original file URL handed to QLThumbnailGenerator |
| Assistant custom Markdown | `packages/LocalAgent/Sources/LocalAgent/AIAssistantMarkdown.swift:6`; callers in candidate file | Custom Swift parser in app, including streaming replies and outgoing entities |
| Lightweight UI Markdown | `packages/TGUIKit/Sources/Markdown.swift:59`; callers in candidate file | Custom in-process parser; many callers are bundled localization, some interpolate external text |
| Rich editor Markdown parser | `packages/RichTextEditorUI/Sources/RichTextEditorUI/Serialization/RichTextMarkdown.swift:219`, `:223` | No production caller found; serialization and tests only |
| Raw SVG bundled art | `packages/TelegramTheme/Sources/TelegramTheme/TelegramPresentationTheme.swift:288`; `packages/PeerInfoUI/Sources/PeerInfoUI/PeerRatingView.swift:85`, `:104` | Bundled assets; static drawSvgPath strings also excluded |
| Service implementations already present | `packages/DocumentXPC/Sources/DocumentServer/DocumentParser.swift:207`; `packages/DocumentXPC/Sources/DocumentServer/DocumentMarkdownParser.swift:6`; `packages/DocumentXPC/Sources/DocumentServer/DocumentWallpaperParser.swift:6` | Dormant rich schema allows attachments and unrestricted links |

The candidate listing is deliberately broader than the confirmed external inventory: it includes generic image imports, local assets and localization. It makes follow-up provenance review reproducible instead of assuming a filename or MIME label proves an input is safe.
