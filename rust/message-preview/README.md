# Message previews

The chat list, replies and notifications share the text of an Instant View message. Swift keeps media selection, translated labels, login code detection and the objects attached to marks. All positions below count UTF-16 units. Return the preview string as UTF-8. An empty preview is a valid result. If the caller cannot represent a block, keep the original message and use the Swift preview for the whole page.

Pass one page to `preview`. Map paragraphs and captions to their content, formatting wrappers and buttons to their inner text, and missing content to empty text. Use `Concat` for rich text and `Blocks` for nested blocks, table cells and button rows. Use `First` for alternatives in order, for example a table title followed by its cells, or the blocks, caption and author of a post. Omit unknown list items. An empty numbered item still affects whether the list has explicit numbers. Only top-level blocks are trimmed. The block that takes the total over 140 stays whole. Spaces between blocks do not count toward the limit.

`conceal` applies ranges in input order. A second range can cover the dots left by the first. Call it before adding media labels. `coalesced` takes the chat list marks after edits, with a shared style number for equal styles. Emoji marks stay separate. Use the same numbers to look up the original styles.

Run `cargo test` for recorded Swift cases. Set `PREVIEW_CASES` to the path of a longer recording to compare more seeds. Each line contains a seed, the preview units, emoji ranges and file IDs, the concealed units and the coalesced marks.

## Blank alternatives

`First` uses the first alternative with content. A blank table title, for example, leaves the cells available for the preview. Whitespace alone, including a no-break space, U+200B–U+200D, U+2060 and U+FEFF, does not count as content. A joiner inside an emoji sequence stays in place. The check leaves the chosen text intact, including its internal whitespace. The usual top-level trim still applies.

The [approved change](https://github.com/TelegramMessenger/telegram-macos/issues/4493#issuecomment-8266063317) differs from the original Swift answers in 12 of the 64 seeds in [swift.txt](tests/swift.txt). The first field is the seed. Lengths count UTF-16 units, including separators.

| Seed | Blank alternative and replacement | Preview length before → after |
| --- | --- | --- |
| 0 | Two pull quotes with U+200B now show their 𝑓𝑥 captions. | 53 → 63 |
| 5 | A space in a pull quote gives way to ✨. | 15 → 17 |
| 11 | A U+3000 details title gives way to the table title 🙂 and the list. | 22 → 62 |
| 12 | A U+3000 table title gives way to a cell with 🙂. | 82 → 85 |
| 20 | A CRLF details title gives way to the table and list. The table title is a no-break space, so the cells supply é. | 0 → 11 |
| 21 | A tab in the table title gives way to the cells containing U+200B and 🙂. | 48 → 51 |
| 36 | A U+200B details title gives way to the table title 文 and the list. | 39 → 53 |
| 41 | A U+3000 table title gives way to a cell with ✨. | 8 → 10 |
| 48 | A tab in the details title gives way to the table title 🙂 and the list. | 2 → 48 |
| 54 | CRLF in a table title and a pull quote gives way to A in each. | 52 → 56 |
| 60 | A space in the details title gives way to the table title ☐ and the list. | 21 → 27 |
| 61 | A no-break space in the details title gives way to the table title A. | 31 → 33 |

In seed 12 all four emoji ranges move forward by three units. In seed 61 the first stays in place and the other three move forward by two. All other emoji ranges, file IDs, concealed text and coalesced marks stay the same.

## Shortening

`shorten` takes a text, the number of lines a row shows and the ranges of its custom emoji. It returns the UTF-16 offset where the preview ends, after 400 visible characters or 400 marks for each line, and the ranges to remove before it. Each written letter keeps four marks, and none when nothing visible is under them. One character can hold several letters: कॉन्फ़्रेंस has five marks on the three consonants in its middle. A custom emoji keeps all of its marks and is never cut. The ranges come in order and don't touch. The caller applies them, from the last to the first.

`sorted_marks` puts rows of more than four marks into their canonical order. `None` means that the text stays as it is.

What counts as one character is what `rangeOfComposedCharacterSequence` of Foundation answers on Linux, which isn't a `Character` of Swift. Two rules come on top: a mark after U+200C or U+200D belongs to the letter before the joiner, as in র‍্যাব and র‌্যান্ড, and a mark that is too new for Foundation on Linux belongs to the letter before it. The limit goes on across joiners. `letters.rs` is generated: each number in `RUNS` is a count of letters × 64 plus the place of their facts in `KINDS`, and `table.rs` names the bits. The facts are answers of that function and of `Unicode.Scalar.Properties` in Swift 6.4.4. The program that asks is in the pull request that added the file, as is the one that records the hashes for `tests.rs`. The pull requests that added these rules and the count for each written letter have them for the Swift function of that program. A newer Unicode in Swift means a new table.
