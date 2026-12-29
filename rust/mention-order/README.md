# Mention order

This crate follows `ComposerSuggestions` and `PairedInlineBotMention` in ChatCore and the title rules in `PeerDisplayRule`. The app calls Rust for member ordering when all titles needed for sorting are ASCII. It falls back to Swift for other titles or if the bridge declines the input or returns an invalid index.

Pass the members in their original order and author IDs from newest to oldest. The first occurrence of an author sets the rank. Only members without a rank need a display title. The last sort key is the input position, including when IDs repeat. After sorting, the first matching account moves to the front.

Keep absent and empty names distinct. Supply the translated labels for anonymous and deleted users. For other peers pass the group, channel or community title and the optional synthetic title. A title used for sorting must already be in NFC. If the shared character rules would change it, `ordered` returns `NameNeedsNormalization`.

For suggestions, pass the result of the Postbox token match for the lowercased query, whether the raw title is nonempty and the deletion flag from the caller. A user with an inline placeholder is an `InlineBot`. Keep the account, paired bot, recent bots, members and chats separate. The result identifies the source and position so Swift can reuse the original peers. Hashtags and commands return positions in their own input lists.

A nonempty prefix comparison with non-ASCII text returns `NonAsciiPrefix`. On either refusal use the Swift operation on the entire list.

## Comparison

Run `cargo test` for the recorded lists. From this directory run `python3 compare.py` with Swift and Rust installed to compare 200,000 cases against the Swift implementation before member ordering switched to Rust. The comparison, recording and timing modes all need the three Swift sources at `9941a72872546e01c96b4ba5c62f005a00a4506c` in local Git history.

The driver supplies peers and token match results. Use `--record tests/swift.txt` to replace the first 400 answers. Use `--speed` for seven Release timings of member ordering with 100 recent authors, including repeats. Inputs are in memory. The timings exclude the app bridge.
