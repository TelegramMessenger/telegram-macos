use telegram_characters::joins_the_next;

#[inline]
pub(crate) fn cluster_end(text: &str, start: usize) -> usize {
    match text.as_bytes()[start..] {
        [first, second, ..] if first.is_ascii() && second.is_ascii() && first != b'\r' => start + 1,
        _ => telegram_characters::cluster_end(text, start),
    }
}

/// A place where a cluster certainly starts.
fn is_a_break(text: &str, at: usize) -> bool {
    if at == 0 {
        return true;
    }
    if !text.is_char_boundary(at) {
        return false;
    }
    let (Some(before), Some(after)) = (text[..at].chars().next_back(), text[at..].chars().next()) else {
        return false;
    };
    let stands_alone =
        after.is_ascii() || matches!(after, '\u{c0}'..='\u{24f}' | '\u{400}'..='\u{481}' | '\u{4e00}'..='\u{9fff}');
    stands_alone && !(before == '\r' && after == '\n') && !joins_the_next(before)
}

/// Whether a cluster boundary stands at `at`.
pub(crate) fn is_a_boundary(text: &str, at: usize) -> bool {
    if is_a_break(text, at) || at == text.len() {
        return true;
    }
    let mut start = at;
    while !is_a_break(text, start) {
        start -= 1;
    }
    while start < at {
        start = cluster_end(text, start);
    }
    start == at
}

/// The cluster boundaries before a boundary, one after the other towards the start of the text.
pub(crate) struct Backwards<'a> {
    text: &'a str,
    at: usize,
    known: Vec<usize>,
}

impl<'a> Backwards<'a> {
    pub(crate) fn new(text: &'a str, at: usize) -> Self {
        Self { text, at, known: Vec::new() }
    }

    pub(crate) fn previous(&mut self) -> Option<usize> {
        if self.at == 0 {
            return None;
        }
        if let Some(found) = self.known.pop() {
            self.at = found;
            return Some(found);
        }
        let last = self.text[..self.at].chars().next_back()?;
        let mut start = self.at - last.len_utf8();
        if is_a_break(self.text, start) {
            self.at = start;
            return Some(start);
        }
        // Far enough back for the steps that follow, so that a run without a sure break is walked once.
        let far = self.at.saturating_sub(96);
        start = start.min(far);
        while !is_a_break(self.text, start) {
            start -= 1;
        }
        while start < self.at {
            self.known.push(start);
            start = cluster_end(self.text, start);
        }
        self.at = self.known.pop()?;
        Some(self.at)
    }
}
