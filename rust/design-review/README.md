# Design review

The ten source checks from AssistantStudio's LoomDesignReview.findings. Pass one UTF-8 module and the maximum number of findings (normally 60). The result borrows short code excerpts from the source. It has the same severity order, one-based line numbers, code, problems, fixes and guide names as the Swift report. Rendering, counts and JSON stay with the caller.

The scanner tracks loops and cards as it reads each line. It keeps at most the requested number of findings per severity, then adds a possible missing-state warning and sorts the retained findings stably. A late error can therefore displace an early suggestion.

None means to review the whole module in Swift. The scan accepts up to 2 MiB and a limit up to 256. It leaves CRLF, NUL, zero-width space, multi-scalar characters, non-ASCII numbers, fullwidth hex letters and hexadecimal scale values to Swift. It also defers a possible literal when deciding whether it contains a letter would require a Unicode letter test. No partial findings are returned.

Run `cargo test --locked -p telegram-design-review` from the Rust workspace. The cases in tests/swift.txt have source followed by --- and the Swift rows in report order. Each row has line, rule, severity, code, problem, fix and guide separated by tabs.
