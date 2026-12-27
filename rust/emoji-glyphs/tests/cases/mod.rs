use telegram_emoji_glyphs::{
    OrderingError, fingerprint, is_emoji_sequence, key, panel, split, validate,
};

struct Input<'a>(&'a [u8]);

impl<'a> Input<'a> {
    fn number(&mut self) -> usize {
        let (head, rest) = self.0.split_first_chunk::<4>().expect("a number");
        self.0 = rest;
        u32::from_le_bytes(*head) as usize
    }

    fn text(&mut self) -> &'a str {
        let length = self.number();
        let (head, rest) = self.0.split_at(length);
        self.0 = rest;
        std::str::from_utf8(head).expect("a text")
    }

    fn list(&mut self) -> Vec<&'a str> {
        (0..self.number()).map(|_| self.text()).collect()
    }
}

fn text(out: &mut Vec<u8>, value: &str) {
    out.extend((value.len() as u32).to_le_bytes());
    out.extend(value.as_bytes());
}

fn list(out: &mut Vec<u8>, values: &[&str]) {
    out.extend((values.len() as u32).to_le_bytes());
    values.iter().for_each(|value| text(out, value));
}

pub fn answer(case: &[u8]) -> Vec<u8> {
    let mut input = Input(case);
    let categories: [Vec<&str>; 8] = std::array::from_fn(|_| input.list());
    let excluded = input.list();
    let inventory: Vec<(&str, &str)> = (0..input.number())
        .map(|_| (input.text(), input.text()))
        .collect();
    let checked_categories = input.number();
    let sentence = input.text();

    let mut out = Vec::new();
    for row in panel(&categories, &excluded, &inventory) {
        list(&mut out, &row);
    }
    let mut checked = categories.to_vec();
    checked.resize(checked_categories, Vec::new());
    let (code, value) = match validate(&checked, &excluded) {
        Ok(()) => (0, ""),
        Err(OrderingError::CategoryCount) => (1, ""),
        Err(OrderingError::TooManyEmoji) => (2, ""),
        Err(OrderingError::InvalidEmoji(value)) => (3, value),
        Err(OrderingError::Duplicate(value)) => (4, value),
    };
    out.push(code);
    text(&mut out, value);
    text(&mut out, &fingerprint(&categories, &excluded));
    list(&mut out, &split(sentence));
    for &(_, value) in &inventory {
        out.push(u8::from(is_emoji_sequence(value)));
        text(&mut out, &key(value));
    }
    out
}
