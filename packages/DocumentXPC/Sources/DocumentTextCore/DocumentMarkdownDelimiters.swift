struct DocumentMarkdownDelimiters {
    struct Wrap {
        let opener: Int
        let closer: Int
        let style: UInt
        let length: Int
    }

    private struct Run {
        let mark: UInt8
        let length: Int
        let opens: Bool
        let closes: Bool
        let token: Int
        var left: Int
        var previous: Int
        var next: Int
    }

    private var runs: [Run] = []

    var count: Int { runs.count }

    mutating func add(_ mark: UInt8, length: Int, before: Unicode.Scalar, after: Unicode.Scalar, token: Int) {
        let endsLeft = !after.isMarkdownSpace && (!after.isMarkdownPunctuation || before.isMarkdownSpace || before.isMarkdownPunctuation)
        let endsRight = !before.isMarkdownSpace && (!before.isMarkdownPunctuation || after.isMarkdownSpace || after.isMarkdownPunctuation)
        let isWord = mark == UInt8(ascii: "_")
        let opens = endsLeft && (!isWord || !endsRight || before.isMarkdownPunctuation)
        let closes = endsRight && (!isWord || !endsLeft || after.isMarkdownPunctuation)
        guard opens || closes else { return }
        runs.append(Run(mark: mark, length: length, opens: opens, closes: closes, token: token, left: length, previous: runs.count - 1, next: runs.count + 1))
    }

    mutating func resolve(from bottom: Int, _ budget: inout DocumentMarkdownBudget, _ wrap: (Wrap) -> Void) throws {
        guard bottom < runs.count else { return }
        var searched: [Int: Int] = [:]
        var closer = bottom
        while closer < runs.count {
            try budget.spend()
            let run = runs[closer]
            guard run.closes else {
                closer = run.next
                continue
            }
            let key = Int(run.mark) * 3 + run.length % 3
            let floor = max(bottom, searched[key] ?? bottom)
            var opener = run.previous
            while opener >= floor, !matches(runs[opener], run) {
                try budget.spend()
                opener = runs[opener].previous
            }
            guard opener >= floor else {
                searched[key] = closer
                if !run.opens { remove(closer, bottom) }
                closer = run.next
                continue
            }
            runs[opener].next = closer
            runs[closer].previous = opener
            let isStrikethrough = run.mark == UInt8(ascii: "~")
            guard !isStrikethrough || run.length == runs[opener].length else {
                remove(opener, bottom)
                remove(closer, bottom)
                closer = run.next
                continue
            }
            let length = isStrikethrough ? run.length : min(run.left, runs[opener].left, 2)
            let style = isStrikethrough ? DocumentMarkdownStyle.strikethrough : length == 2 ? DocumentMarkdownStyle.strong : DocumentMarkdownStyle.emphasis
            wrap(Wrap(opener: runs[opener].token, closer: run.token, style: style, length: length))
            runs[opener].left -= length
            runs[closer].left -= length
            if runs[opener].left == 0 { remove(opener, bottom) }
            if runs[closer].left == 0 {
                remove(closer, bottom)
                closer = run.next
            }
        }
        runs.removeSubrange(bottom...)
    }

    private func matches(_ opener: Run, _ closer: Run) -> Bool {
        guard opener.opens, opener.mark == closer.mark else { return false }
        return !(closer.opens || opener.closes) || closer.length % 3 == 0 || (opener.length + closer.length) % 3 != 0
    }

    private mutating func remove(_ index: Int, _ bottom: Int) {
        let run = runs[index]
        if run.previous >= bottom { runs[run.previous].next = run.next }
        if run.next < runs.count { runs[run.next].previous = run.previous }
    }
}
