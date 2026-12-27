# Message previews

The chat list, replies and notifications share the text of an Instant View message. Swift keeps media selection, translated labels, login code detection and the objects attached to marks. All positions below count UTF-16 units. Return the preview string as UTF-8. An empty preview is a valid result. If the caller cannot represent a block, keep the original message and use the Swift preview for the whole page.

Pass one page to `preview`. Map paragraphs and captions to their content, formatting wrappers and buttons to their inner text, and missing content to empty text. Use `Concat` for rich text and `Blocks` for nested blocks, table cells and button rows. Use `First` for alternatives in order, for example a table title followed by its cells, or the blocks, caption and author of a post. Omit unknown list items. An empty numbered item still affects whether the list has explicit numbers. Only top-level blocks are trimmed. The block that takes the total over 140 stays whole. Spaces between blocks do not count toward the limit.

`conceal` applies ranges in input order. A second range can cover the dots left by the first. Call it before adding media labels. `coalesced` takes the chat list marks after edits, with a shared style number for equal styles. Emoji marks stay separate. Use the same numbers to look up the original styles.

Run `cargo test` for recorded Swift cases. Set `PREVIEW_CASES` to the path of a longer recording to compare more seeds. Each line contains a seed, the preview units, emoji ranges and file IDs, the concealed units and the coalesced marks.
