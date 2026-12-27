const JOINS_SPACE: u8 = 1;
const BLOCKS_ENTITY: u8 = 2;
const PREPEND: u8 = 4;

fn marks(scalar: char) -> u8 {
    if scalar.is_ascii() {
        return 0;
    }
    let ranges = include_bytes!("marks.bin").as_chunks::<5>().0;
    let index = ranges.partition_point(|&[a, b, c, d, _]| u32::from_le_bytes([a, b, c, d]) < scalar as u32);
    ranges[index][4]
}

#[derive(Default)]
pub(super) struct Text {
    pub value: String,
    space: bool,
    skip_marks: bool,
}

impl Text {
    pub fn append(&mut self, mut text: &str) {
        self.value.reserve(text.len());
        while let Some(c) = text.chars().next() {
            if c == '&'
                && let Some((decoded, after)) = entity(&text[1..])
            {
                self.push(decoded);
                text = after;
            } else {
                self.push(c);
                text = &text[c.len_utf8()..];
            }
        }
    }

    pub fn push(&mut self, c: char) {
        if self.skip_marks && marks(c) & JOINS_SPACE != 0 {
            return;
        }
        self.skip_marks = false;
        if c.is_whitespace() {
            let control = c.is_control() || matches!(c, '\u{2028}' | '\u{2029}');
            if control || self.space || !self.value.ends_with(|last| marks(last) & PREPEND != 0) {
                self.skip_marks = !control;
                self.space = !self.value.is_empty();
                return;
            }
        }
        if self.space {
            self.value.push(' ');
            self.space = false;
        }
        self.value.push(c);
    }
}

fn entity(input: &str) -> Option<(char, &str)> {
    let entities = [("nbsp", ' '), ("lt", '<'), ("gt", '>'), ("quot", '"'), ("#39", '\''), ("amp", '&')];
    for (name, value) in entities {
        if let Some(tail) = input.strip_prefix(name)
            && let Some(after) = tail.strip_prefix([';', '\u{37e}'])
            && !after.chars().next().is_some_and(|c| marks(c) & BLOCKS_ENTITY != 0)
        {
            return Some((value, after));
        }
    }
    None
}
