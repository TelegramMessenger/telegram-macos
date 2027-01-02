use super::usda::{Builder, Hint, blanks, number_at};
use super::value::Numbers;
use std::ops::Range;
use std::sync::OnceLock;

pub(super) const PARALLEL_BYTES: usize = 256 * 1024;

pub(super) struct Run {
    pub(super) at: usize,
    pub(super) remaining: usize,
    pub(super) count: usize,
    pub(super) width: usize,
}

trait NumbersSink {
    fn len(&self) -> usize;
    fn push(&mut self, value: f64);
    fn truncate(&mut self, length: usize);
}

impl NumbersSink for Vec<f64> {
    #[inline(always)]
    fn len(&self) -> usize {
        Vec::len(self)
    }

    #[inline(always)]
    fn push(&mut self, value: f64) {
        Vec::push(self, value);
    }

    #[inline(always)]
    fn truncate(&mut self, length: usize) {
        Vec::truncate(self, length);
    }
}

impl NumbersSink for Builder {
    #[inline(always)]
    fn len(&self) -> usize {
        Builder::len(self)
    }

    #[inline(always)]
    fn push(&mut self, value: f64) {
        Builder::push(self, value);
    }

    #[inline(always)]
    fn truncate(&mut self, length: usize) {
        Builder::truncate(self, length);
    }
}

pub(super) fn run(bytes: &[u8], from: usize, closing: u8, numbers: &mut Builder, remaining: usize) -> Run {
    match &mut numbers.numbers {
        Numbers::F64(values) => run_into(bytes, from, closing, values, remaining),
        _ => run_into(bytes, from, closing, numbers, remaining),
    }
}

#[inline(always)]
fn run_into(bytes: &[u8], from: usize, closing: u8, numbers: &mut impl NumbersSink, mut remaining: usize) -> Run {
    let mut at = from;
    let (mut count, mut width) = (0, 0);
    loop {
        let mut place = blanks(bytes, at);
        let Some(&first) = bytes.get(place) else { break };
        if first == closing {
            at = place;
            break;
        }
        let before = numbers.len();
        let mut spent = 1usize;
        let element;
        if first == b'(' {
            place += 1;
            let mut inside = 0usize;
            let mut closed = false;
            loop {
                place = blanks(bytes, place);
                match bytes.get(place) {
                    Some(b')') => {
                        place += 1;
                        closed = inside > 0;
                        break;
                    }
                    Some(_) => {}
                    None => break,
                }
                let Some((value, end)) = number_at(bytes, place) else { break };
                if remaining < spent + 1 {
                    break;
                }
                spent += 1;
                numbers.push(value);
                inside += 1;
                place = blanks(bytes, end);
                match bytes.get(place) {
                    Some(b',') => place += 1,
                    Some(b')') => {
                        place += 1;
                        closed = true;
                        break;
                    }
                    _ => break,
                }
            }
            if !closed {
                numbers.truncate(before);
                break;
            }
            element = inside;
        } else {
            let Some((value, end)) = number_at(bytes, place) else { break };
            if remaining < spent {
                break;
            }
            numbers.push(value);
            place = end;
            element = 1;
        }
        let after = blanks(bytes, place);
        match bytes.get(after) {
            Some(b',') => {
                at = after + 1;
                remaining -= spent;
                count += 1;
                width = element;
            }
            Some(&byte) if byte == closing => {
                at = after;
                remaining -= spent;
                count += 1;
                width = element;
                break;
            }
            _ => {
                numbers.truncate(before);
                break;
            }
        }
    }
    Run { at, remaining, count, width }
}

pub(super) fn threads(asked: usize) -> usize {
    static CORES: OnceLock<usize> = OnceLock::new();
    match asked {
        0 => *CORES.get_or_init(|| std::thread::available_parallelism().map_or(1, |count| count.get()).min(8)),
        count => count.min(8),
    }
}

pub(super) fn array_end(bytes: &[u8], from: usize, closing: u8) -> Option<usize> {
    let first = blanks(bytes, from);
    let inside = match bytes.get(first) {
        Some(b'(') => blanks(bytes, first + 1),
        _ => first,
    };
    if !bytes.get(inside).is_some_and(|&byte| byte == b'-' || byte.is_ascii_digit()) {
        return None;
    }
    Some(find(&bytes[from..], closing).map_or(bytes.len(), |length| from + length))
}

fn find(bytes: &[u8], wanted: u8) -> Option<usize> {
    let (blocks, _) = bytes.as_chunks::<64>();
    let skipped =
        blocks.iter().take_while(|block| !block.iter().fold(false, |found, &byte| found | (byte == wanted))).count()
            * 64;
    bytes[skipped..].iter().position(|&byte| byte == wanted).map(|at| skipped + at)
}

fn boundary(bytes: &[u8], range: Range<usize>, tuples: bool) -> Option<usize> {
    let mut at = range.start;
    loop {
        let mark = if tuples { b')' } else { b',' };
        let found = at + bytes.get(at..range.end)?.iter().position(|&byte| byte == mark)?;
        if !tuples {
            return Some(found + 1);
        }
        let comma = blanks(bytes, found + 1);
        if comma < range.end && bytes[comma] == b',' {
            return Some(comma + 1);
        }
        at = found + 1;
    }
}

fn split(bytes: &[u8], range: Range<usize>, parts: usize) -> Vec<usize> {
    let tuples = bytes.get(blanks(bytes, range.start)) == Some(&b'(');
    let mut bounds = vec![range.start];
    for part in 1..parts {
        let target = range.start + range.len() / parts * part;
        if let Some(found) = boundary(bytes, target..range.end, tuples)
            && bounds.last().is_some_and(|&last| found > last)
        {
            bounds.push(found);
        }
    }
    bounds.push(range.end);
    bounds
}

#[cfg(test)]
thread_local! {
    static REFUSE: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
}

fn refused() -> bool {
    #[cfg(test)]
    return REFUSE.with(std::cell::Cell::get);
    #[cfg(not(test))]
    false
}

pub(super) fn spread(
    bytes: &[u8],
    range: Range<usize>,
    hint: &Hint,
    threads: usize,
    mut remaining: usize,
    numbers: &mut Builder,
) -> Run {
    let closing = bytes[range.end];
    let bounds = split(bytes, range.clone(), threads);
    let last = bounds.len() - 2;
    let budget = remaining;
    let part = |index: usize| {
        let mut own = Builder::new(hint);
        let seen = if index == last { range.end + 1 } else { bounds[index + 1] };
        let run = run(&bytes[..seen], bounds[index], closing, &mut own, budget);
        (run, own)
    };
    let parts: Vec<(Run, Builder)> = std::thread::scope(|scope| {
        let part = &part;
        let handles: Vec<_> = (1..=last)
            .map(|index| {
                let spawned = if refused() {
                    None
                } else {
                    std::thread::Builder::new().spawn_scoped(scope, move || part(index)).ok()
                };
                (index, spawned)
            })
            .collect();
        let first = part(0);
        std::iter::once(first)
            .chain(handles.into_iter().map(|(index, handle)| match handle {
                Some(handle) => handle.join().unwrap_or_else(|panic| std::panic::resume_unwind(panic)),
                None => part(index),
            }))
            .collect()
    });
    let mut total = Run { at: range.start, remaining, count: 0, width: 0 };
    let total_values = parts.iter().map(|(_, own)| own.len()).sum();
    match &mut numbers.numbers {
        Numbers::F32(values) => values.reserve(total_values),
        Numbers::F64(values) => values.reserve(total_values),
        Numbers::I32(values) => values.reserve(total_values),
    }
    for (index, (part, own)) in parts.into_iter().enumerate() {
        let spent = budget - part.remaining;
        if total.at != bounds[index] {
            break;
        }
        if spent > remaining {
            let rest = run(bytes, total.at, closing, numbers, remaining);
            total.at = rest.at;
            total.remaining = rest.remaining;
            total.count += rest.count;
            if rest.count > 0 {
                total.width = rest.width;
            }
            break;
        }
        append(numbers, own.numbers);
        remaining -= spent;
        total.at = part.at;
        total.remaining = remaining;
        total.count += part.count;
        if part.count > 0 {
            total.width = part.width;
        }
    }
    total
}

fn append(numbers: &mut Builder, part: Numbers) {
    match (&mut numbers.numbers, part) {
        (Numbers::F32(values), Numbers::F32(mut more)) => values.append(&mut more),
        (Numbers::F64(values), Numbers::F64(mut more)) => values.append(&mut more),
        (Numbers::I32(values), Numbers::I32(mut more)) => values.append(&mut more),
        (Numbers::F64(values), Numbers::I32(more)) => values.extend(more.into_iter().map(f64::from)),
        (Numbers::I32(values), Numbers::F64(more)) => {
            let mut wide: Vec<f64> = values.iter().map(|&entry| f64::from(entry)).collect();
            wide.extend(more);
            numbers.numbers = Numbers::F64(wide);
        }
        _ => unreachable!(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn read(text: &str, hint: &Hint, budget: usize, threads: usize) -> (usize, usize, usize, usize, Numbers) {
        let bytes = text.as_bytes();
        let mut numbers = Builder::new(hint);
        let done = match array_end(bytes, 0, b']') {
            Some(end) if threads > 1 => spread(bytes, 0..end, hint, threads, budget, &mut numbers),
            _ => run(bytes, 0, b']', &mut numbers, budget),
        };
        (done.at, done.remaining, done.count, done.width, numbers.numbers)
    }

    #[test]
    fn an_array_without_its_end_is_searched_once() {
        assert_eq!(array_end(b"1, 2]", 0, b']'), Some(4));
        assert_eq!(array_end(b"1, 2", 0, b']'), Some(4));
        assert_eq!(array_end(b"1,#\n1,", 0, b']'), Some(6));
        assert_eq!(array_end(b"x, 2]", 0, b']'), None);
    }

    #[test]
    fn any_number_of_threads_reads_what_one_reads() {
        let tuples: String = (0..200).map(|index| format!("({index}, -{index}.5, 1e{}), ", index % 9)).collect();
        let flat: String = (0..600).map(|index| format!("{index}, ")).collect();
        let odd =
            ["", "# ), 1, ]", "/* ), 2, */", "x, ", "2.5, ", "4000000000, ", "-0, ", "(1, ), ", "() , ", "(1 2), "];
        for base in [&tuples, &flat] {
            for insert in odd {
                for place in [0, 1, 50, 120, 199] {
                    let at = base.match_indices(", ").nth(place * 2).map_or(base.len(), |(at, _)| at + 2);
                    let text = format!("{}{insert}\n{}7]", &base[..at], &base[at..]);
                    for hint in [Hint::Double, Hint::Int] {
                        for budget in [0, 1, 7, 299, 650, 100_000] {
                            let one = read(&text, &hint, budget, 1);
                            for threads in [2, 3, 8] {
                                assert_eq!(read(&text, &hint, budget, threads), one, "{insert:?} {place} {budget}");
                                REFUSE.with(|refuse| refuse.set(true));
                                let alone = read(&text, &hint, budget, threads);
                                REFUSE.with(|refuse| refuse.set(false));
                                assert_eq!(alone, one, "refused, {insert:?} {place} {budget}");
                            }
                        }
                    }
                }
            }
        }
    }
}
