# telegram-markdown-article

Makes the blocks of an article out of a Markdown document that the helper process has read. It is the step between the bytes of the helper and the page that the app shows.

- `Message::read` checks the bytes of the helper and reads the text, its runs, the tree of blocks and the drawn formulas in one pass. Texts and pixels stay in the message.
- `article` builds headings with anchors, paragraphs, code, quotes, lists, tasks, tables and formulas. The caller is asked about every link and gives back the link to show, or none.
- `Article::title` and `Article::first_words` are the name and the description of the page. A document without a title takes the name of its file, which the caller knows.
- `Article::write` hands everything over in one piece of bytes, so that Swift is called once for a document.

```rust
let message = Message::read(bytes)?;
let bytes = article(&message, |link| Some(link.into()))?.write(&message);
```

## In the app

`rust/app` exports `telegram_markdown_article`. Its first number is the length of a list of links in front of the message that stay words, 0 for the first call. The caller asks its rule about the links of the answer and calls again only if the rule refuses one. An answer without bytes is a document with nothing to show or too large for a page, no answer is a damaged message. `DocumentMarkdownArticle` in `DocumentXPC` makes the call, `MarkdownArticle` in `InstantPageRendering` makes the page.

## Refusals

There are two, and both are `None`. `Message::read` refuses bytes that are damaged, over a limit, or hold a picture or an unsafe link. `article` refuses a document that has nothing to show or is too large for a page. No part of a document is ever left out silently. The file itself isn't touched, so the caller opens it as an ordinary file instead of the page.

The limits are the ones of Swift. One is new: the text of formulas that couldn't be drawn may fill 400,000 bytes of a page. All formulas of a document together have at most 60,000, so only a document that repeats the placeholder of a formula in its own text gets there. Swift has no limit for it, and 400,000 letters of such a text grow to more than 100 MB.

## The written article

Numbers have 4 bytes, sizes of pictures are 8-byte floating point numbers, all little endian. A string is its length in bytes and its UTF-8. A list is its count and its items. An optional string has a byte 0 or 1 in front.

| Part | Contents |
|---|---|
| Article | optional title, optional first words, list of links, list of drawn formulas, list of blocks |
| Formula | its source, place and length of the pixels in the message, width and height in pixels, then width, height, font size, ascent and descent in points |
| Block | one byte, then: 0 anchor, a string; 1 to 6 heading of that level, a text; 7 paragraph, a text; 8 code, optional language and a text; 9 divider; 10 quote, list of blocks; 11 list and 12 numbered list, list of items; 13 table, list of rows; 14 formula, its index |
| Item | label (0 none, 1 and a number, 2 open task, 3 done task), then 0 and a text or 1 and a list of blocks |
| Row | 1 for a header, list of cells: side (0 left, 1 center, 2 right) and a text |
| Text | list of pieces |
| Piece | flags (1 bold, 2 italic, 4 strikethrough, 8 fixed width, 16 link, 32 formula), count of tags, tags (0 underline, 1 subscript, 2 superscript, 3 marked), index of the link, then the words or the index of a formula. Inside out it is bold, italic, strikethrough, fixed width, link, tags in their order |

## Differences from Swift

- The old Swift task reader accepted only a space after `[x]`, `[X]` or `[ ]`. Following [GFM §5.3](https://github.github.com/gfm/#task-list-items-extension-), the article accepts a whitespace separator, including a tab. A bare marker still makes an empty checkbox, as [confirmed by the maintainer](https://github.com/TelegramMessenger/telegram-macos/issues/4493#issuecomment-8265726922).
- Swift made a task of `[x]` in code at the start of an item when nothing or more code followed it. The article keeps such a mark as code, as GFM does. This changes the recorded answers of cases 1096, 5253, 5578 and 5740.
- A link goes to the caller as it stands in the message. Swift makes a `URL` of it first, which encodes letters that shouldn't be there. The helper sends encoded links only.
- Letters and digits are those of Swift 6.4.4 on every system. Foundation on Linux doesn't know the digits U+11DE0 to U+11DE9 yet.

## Tests

The comparison applies the [separator correction](https://github.com/TelegramMessenger/telegram-macos/issues/4493#issuecomment-8265601830) only to the task check in the generated Swift reference. It uses Swift characters across styled pieces and counts a formula picture as content. The original text and styles supply the label. In case 6729 the picture immediately follows `[x]`, so the marker and picture stay together and the answer stays unchanged.

Eleven recorded answers differ from the original Swift reader because of the separator. Case numbers start at 1.

| Separator | Checked | Unchecked |
| --- | --- | --- |
| LF (U+000A) | 190, 1264, 6308, 7456 | 3525 |
| CR (U+000D) | 3969 | |
| Nonbreaking space (U+00A0) | 1047, 2260, 3892 | |
| Line separator (U+2028) | 4053 | 5740 |

`cargo test --release` compares 12,060 messages with the answers of Swift recorded in `tests/swift.hashes`: 60 lie on both sides of every limit, the others are random and partly damaged. `tests/damage.rs` cuts a message at every byte and gives every byte every value.

`python3 compare.py OUT` builds the Swift code that this crate replaced and the crate into the folder `OUT` and compares them on other messages. It needs Swift, Bash, the submodule `packages/Loom` and the commit with the Swift code, 83dd0ecd6 or the one that `--revision` names. `--seed` and `--share` choose them, `--time README.md` compares and measures real documents, `--record` writes the answers of Swift into the tests.
