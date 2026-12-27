# telegram-text-runs

Joins the formatting marks of one chat message before layout.

- `runs` takes the marks in the order in which `ChatTextSpans` applies them. Each range starts at `lower` and ends before `upper`, in UTF-16 units. Empty and reversed ranges do nothing. The caller clips the ranges to the message.
- `Style` holds the flags to set and the fields to replace. Equal inks and quotes must have equal indices. Zero is a valid index. An icon sets `reset` to clear the style before it sets its emoji.
- The last active mark for each field wins. Bold and italic together override the face. Adjacent runs join only when the full styles agree, before that choice of face.

## Tests

`cargo test --release` compares the count and hash of the runs with the answers of Swift in `tests/swift.txt`. Each line gives the kind of message, its size or seed, the count and the hash. For code, the size counts the colours, with one more mark for the whole block.

`cargo run --release --example runs_speed -- code 4095 100` builds the marks, joins them and reads every field of every run 100 times. It prints the total time in nanoseconds and the line it checked.
