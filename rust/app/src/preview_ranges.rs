use std::ops::Range;
use telegram_preview_ranges::{PreviewEdits, offsets};

struct Input<'a>(&'a [u8]);

impl<'a> Input<'a> {
    fn take<const N: usize>(&mut self) -> Option<[u8; N]> {
        let (head, rest) = self.0.split_first_chunk::<N>()?;
        self.0 = rest;
        Some(*head)
    }

    fn number(&mut self) -> Option<i64> {
        Some(i64::from(i32::from_le_bytes(self.take()?)))
    }

    fn list<T>(&mut self, item: impl Fn(&mut Self) -> Option<T>) -> Option<Vec<T>> {
        let count = usize::try_from(self.number()?).ok()?;
        (count <= self.0.len()).then_some(())?;
        (0..count).map(|_| item(self)).collect()
    }

    fn text(&mut self) -> Option<&'a str> {
        let count = usize::try_from(self.number()?).ok()?;
        let (head, rest) = self.0.split_at_checked(count)?;
        self.0 = rest;
        std::str::from_utf8(head).ok()
    }

    fn span(&mut self) -> Option<Range<i64>> {
        Some(self.number()?..self.number()?)
    }

    fn cut(&mut self) -> Option<Range<i64>> {
        Some(offsets(self.number()?, self.number()?))
    }
}

fn put(output: &mut Vec<u8>, value: i64) {
    output.extend_from_slice(&(value as u32).to_le_bytes());
}

fn put_span(output: &mut Vec<u8>, span: &Range<i64>) {
    put(output, span.start);
    put(output, span.end);
}

fn put_kept(output: &mut Vec<u8>, span: Option<Range<i64>>) {
    put(output, i64::from(span.is_some()));
    if let Some(span) = span {
        put_span(output, &span);
    }
}

pub fn edit(input: &[u8]) -> Option<Vec<u8>> {
    let mut input = Input(input);
    let inherits = input.number()? != 0;
    let mut text = input.list(|input| input.take().map(u16::from_le_bytes))?;
    let back_to_front = input.list(|input| Some((input.cut()?, input.text()?)))?;
    let marks = input.list(|input| Some((input.span()?, input.number()? != 0, input.number()? != 0)))?;
    let ranges = input.list(Input::span)?;
    input.0.is_empty().then_some(())?;
    let deletes = !inherits && back_to_front.iter().all(|edit| edit.1.is_empty());
    let edits = PreviewEdits::new(&back_to_front, &mut text)?;
    let mut output = Vec::new();
    put(&mut output, text.len() as i64);
    output.extend(text.iter().flat_map(|unit| unit.to_le_bytes()));
    for (mark, keep, whole) in marks {
        let parts = edits.moved(mark, inherits && keep, deletes, whole);
        put(&mut output, parts.len() as i64);
        parts.iter().for_each(|part| put_span(&mut output, part));
    }
    put(&mut output, edits.ranges().len() as i64);
    for (range, &index) in edits.ranges().iter().zip(edits.indices()).rev() {
        put(&mut output, index as i64);
        put_span(&mut output, range);
        put_kept(&mut output, edits.remap(range.clone()));
    }
    for range in ranges {
        put_kept(&mut output, edits.remap(range));
    }
    Some(output)
}

pub fn delete(input: &[u8]) -> Option<Vec<u8>> {
    let mut input = Input(input);
    let mut text = input.text()?.to_owned();
    let cuts = input.list(Input::cut)?;
    let ranges = input.list(Input::cut)?;
    input.0.is_empty().then_some(())?;
    let edits = PreviewEdits::remove(&cuts, &mut text)?;
    let mut output = Vec::new();
    put(&mut output, text.len() as i64);
    output.extend_from_slice(text.as_bytes());
    for range in ranges {
        put_kept(&mut output, edits.remap(range));
    }
    Some(output)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn unreadable_and_empty_requests_are_refused() {
        let numbers = |list: &[i32]| list.iter().flat_map(|number| number.to_le_bytes()).collect::<Vec<_>>();
        assert_eq!(edit(&numbers(&[0, 0, 0, 0, 0])), None);
        assert_eq!(edit(&numbers(&[0, -1])), None);
        assert_eq!(edit(&numbers(&[0, i32::MAX])), None);
        assert_eq!(delete(&numbers(&[0, 0, 0])), None);
        assert_eq!(delete(&numbers(&[5])), None);
    }

    #[test]
    fn a_deletion_answers_the_text_and_each_range() {
        let mut input = 4i32.to_le_bytes().to_vec();
        input.extend_from_slice(b"abcd");
        [1, 1, 2, 2, 0, 1, 1, 2].iter().for_each(|number: &i32| input.extend_from_slice(&number.to_le_bytes()));
        let mut expected = 2u32.to_le_bytes().to_vec();
        expected.extend_from_slice(b"ad");
        [1u32, 0, 1, 0].iter().for_each(|number| expected.extend_from_slice(&number.to_le_bytes()));
        assert_eq!(delete(&input), Some(expected));
    }
}
