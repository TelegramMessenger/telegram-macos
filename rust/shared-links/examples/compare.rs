use std::io::Write;
use telegram_shared_links::{Kind, Mark, links};

fn text(output: &mut Vec<u8>, value: &str) {
    output.extend_from_slice(&(value.len() as u32).to_le_bytes());
    output.extend_from_slice(value.as_bytes());
}

struct Input<'a>(&'a [u8]);

impl<'a> Input<'a> {
    fn number(&mut self) -> i64 {
        let (number, rest) = self.0.split_first_chunk::<8>().unwrap();
        self.0 = rest;
        i64::from_le_bytes(*number)
    }

    fn text(&mut self) -> &'a str {
        let length = self.number() as usize;
        let (text, rest) = self.0.split_at(length);
        self.0 = rest;
        std::str::from_utf8(text).unwrap()
    }
}

fn main() -> std::io::Result<()> {
    let arguments: Vec<_> = std::env::args().skip(1).collect();
    let data = std::fs::read(&arguments[0])?;
    let mut input = Input(&data);
    let mut output = Vec::new();
    while !input.0.is_empty() {
        let message = input.text();
        let count = input.number();
        let marks: Vec<Mark> = (0..count)
            .map(|_| {
                let (start, end, kind) = (input.number(), input.number(), input.number());
                let url = input.text();
                let kind = match kind {
                    0 => Kind::Url,
                    1 => Kind::Email,
                    2 => Kind::TextUrl(url),
                    _ => Kind::Other,
                };
                Mark { start, end, kind }
            })
            .collect();
        let found = links(message, &marks);
        output.extend_from_slice(&(found.len() as u32).to_le_bytes());
        for link in &found {
            text(&mut output, &link.url);
            text(&mut output, &link.label);
            output.push(u8::from(link.is_email));
        }
    }
    std::fs::File::create(&arguments[1])?.write_all(&output)
}
