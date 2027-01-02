use crate::CONTEXT_LINES;
use crate::edits::{Edit, Kind};
use crate::output::Output;

pub fn write(old: &str, new: &str, output: &mut Output) -> bool {
    let mut before: Vec<_> = old.split_terminator('\n').collect();
    let mut after: Vec<_> = new.split_terminator('\n').collect();
    let marked;
    if old.ends_with('\n') != new.ends_with('\n') {
        let unterminated = if old.ends_with('\n') { &mut after } else { &mut before };
        if let Some(last) = unterminated.last_mut() {
            marked = format!("{last}\n\\ No newline at end of file");
            *last = &marked;
        }
    }
    let edits = crate::edits::between(&before, &after);
    write_with(&edits, |parts| output.line(parts))
}

pub fn lines(edits: &[Edit]) -> Vec<String> {
    let mut out = Vec::new();
    write_with(edits, |parts| {
        out.push(parts.concat());
        true
    });
    out
}

fn write_with(edits: &[Edit], mut emit: impl FnMut(&[&str]) -> bool) -> bool {
    let mut changed = edits.iter().enumerate().filter(|(_, edit)| edit.0 != Kind::Same).map(|(index, _)| index);
    let Some(mut first) = changed.next() else { return true };
    let mut line = Lines { old: 1, new: 1, at: 0 };
    loop {
        let mut last = first;
        let next = changed.find(|&index| {
            let apart = index - last > 2 * CONTEXT_LINES + 1;
            if !apart {
                last = index;
            }
            apart
        });
        let start = first.saturating_sub(CONTEXT_LINES);
        let end = edits.len().min(last + CONTEXT_LINES + 1);
        line.skip_to(edits, start);
        if !hunk(&edits[start..end], &line, &mut emit) {
            return false;
        }
        match next {
            Some(index) => first = index,
            None => return true,
        }
    }
}

struct Lines {
    old: usize,
    new: usize,
    at: usize,
}

impl Lines {
    fn skip_to(&mut self, edits: &[Edit], end: usize) {
        for edit in &edits[self.at..end] {
            self.old += usize::from(edit.0 != Kind::Added);
            self.new += usize::from(edit.0 != Kind::Removed);
        }
        self.at = end;
    }
}

fn hunk(edits: &[Edit], line: &Lines, emit: &mut impl FnMut(&[&str]) -> bool) -> bool {
    let old = edits.iter().filter(|edit| edit.0 != Kind::Added).count();
    let new = edits.iter().filter(|edit| edit.0 != Kind::Removed).count();
    emit(&[&format!("@@ -{},{old} +{},{new} @@", line.old - usize::from(old == 0), line.new - usize::from(new == 0))])
        && edits.iter().all(|&(kind, text)| {
            let mark = match kind {
                Kind::Same => " ",
                Kind::Removed => "-",
                Kind::Added => "+",
            };
            emit(&[mark, text])
        })
}
