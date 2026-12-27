pub enum Matched<'a> {
    Component(&'a str),
    Handler(&'a str),
    Modifier(&'a str, Option<&'a str>),
    Path(&'a str, &'a str),
}

pub struct Matches<'a> {
    text: &'a str,
    offset: usize,
    failed_string: bool,
}

impl<'a> Matches<'a> {
    pub fn new(text: &'a str) -> Self {
        Self {
            text,
            offset: 0,
            failed_string: false,
        }
    }
}

fn start(byte: u8) -> bool {
    byte.is_ascii_alphabetic() || byte == b'_'
}

fn word(byte: u8) -> bool {
    start(byte) || byte.is_ascii_digit()
}

fn word_end(text: &[u8], from: usize) -> usize {
    let mut end = from;
    while text.get(end).is_some_and(|byte| word(*byte)) {
        end += 1;
    }
    end
}

fn spaces(text: &[u8], mut from: usize) -> usize {
    while text.get(from) == Some(&b' ') {
        from += 1;
    }
    from
}

fn string_end(text: &[u8], start: usize) -> Option<usize> {
    let mut index = start + 1;
    while let Some(&byte) = text.get(index) {
        match byte {
            b'"' => return Some(index + 1),
            b'\\' => {
                if index + 1 == text.len() {
                    return None;
                }
                index += 2;
            }
            _ => index += 1,
        }
    }
    Some(index)
}

fn literal(text: &str, paren: usize) -> Option<&str> {
    let bytes = text.as_bytes();
    let quote = spaces(bytes, paren + 1);
    if bytes.get(quote) != Some(&b'"') {
        return None;
    }
    let start = quote + 1;
    for (count, &byte) in bytes[start..].iter().take(49).enumerate() {
        match byte {
            b'"' if count > 0 => return Some(&text[start..start + count]),
            b'"' | b'\\' => return None,
            _ => {}
        }
    }
    None
}

fn preceded_by(text: &[u8], index: usize, prefix: &[u8]) -> bool {
    index >= prefix.len() && &text[index - prefix.len()..index] == prefix
}

impl<'a> Iterator for Matches<'a> {
    type Item = Matched<'a>;

    fn next(&mut self) -> Option<Self::Item> {
        let text = self.text;
        let bytes = text.as_bytes();
        while let Some(&byte) = bytes.get(self.offset) {
            let from = self.offset;
            self.offset += 1;
            if byte == b'"' && !self.failed_string {
                if let Some(end) = string_end(bytes, from) {
                    self.offset = end;
                    continue;
                }
                self.failed_string = true;
            }
            if from == 0
                && bytes.starts_with(b"on ")
                && bytes.get(3).is_some_and(|byte| start(*byte))
            {
                self.offset = word_end(bytes, 4);
                return Some(Matched::Handler(&text[..self.offset]));
            }

            let prior = from.checked_sub(1).map(|previous| bytes[previous]);
            let after_word = prior.is_some_and(word);
            if byte == b'.'
                && !after_word
                && bytes.get(from + 1).is_some_and(u8::is_ascii_lowercase)
            {
                let end = word_end(bytes, from + 2);
                let paren = spaces(bytes, end);
                if bytes.get(paren) == Some(&b'(') {
                    self.offset = end;
                    let name = &text[from..end];
                    let argument = match name {
                        ".transition" | ".contentTransition" | ".animation" | ".mask"
                        | ".backdrop" | ".glass" => literal(text, paren),
                        _ => None,
                    };
                    return Some(Matched::Modifier(name, argument));
                }
            }

            if after_word || prior == Some(b'.') || !start(byte) {
                continue;
            }
            let first_end = word_end(bytes, from + 1);
            if byte.is_ascii_uppercase()
                && !preceded_by(bytes, from, b"component ")
                && matches!(bytes.get(spaces(bytes, first_end)), Some(b'(' | b'{'))
            {
                self.offset = first_end;
                return Some(Matched::Component(&text[from..first_end]));
            }

            let mut end = first_end;
            while bytes.get(end) == Some(&b'.')
                && bytes.get(end + 1).is_some_and(|byte| start(*byte))
            {
                end = word_end(bytes, end + 2);
            }
            if end != first_end
                && (preceded_by(bytes, from, b"from ")
                    || bytes.get(spaces(bytes, end)) == Some(&b'('))
            {
                self.offset = end;
                return Some(Matched::Path(&text[from..end], &text[from..first_end]));
            }
        }
        None
    }
}
