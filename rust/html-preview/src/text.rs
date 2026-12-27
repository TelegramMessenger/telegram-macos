use telegram_characters::{extends_the_last, joins_the_last, joins_the_next};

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
        if self.skip_marks && !c.is_ascii() && joins_the_last(c) {
            return;
        }
        self.skip_marks = false;
        if c.is_whitespace() {
            let control = c.is_control() || matches!(c, '\u{2028}' | '\u{2029}');
            if control || self.space || !self.value.ends_with(|last: char| !last.is_ascii() && joins_the_next(last)) {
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
            && !after.chars().next().is_some_and(|c| !c.is_ascii() && extends_the_last(c))
        {
            return Some((value, after));
        }
    }
    None
}
