use telegram_shared_links::{Kind, Mark, links};

fn bytes(hex: &str) -> Vec<u8> {
    (0..hex.len()).step_by(2).map(|at| u8::from_str_radix(&hex[at..at + 2], 16).unwrap()).collect()
}

fn number(input: &mut &[u8]) -> i64 {
    let (number, rest) = input.split_first_chunk::<8>().unwrap();
    *input = rest;
    i64::from_le_bytes(*number)
}

fn taken<'a>(input: &mut &'a [u8]) -> &'a str {
    let length = number(input) as usize;
    let (text, rest) = input.split_at(length);
    *input = rest;
    std::str::from_utf8(text).unwrap()
}

fn put(out: &mut Vec<u8>, text: &str) {
    out.extend((text.len() as u32).to_le_bytes());
    out.extend(text.bytes());
}

#[test]
fn every_recorded_answer_of_swift() {
    let mut count = 0;
    for line in include_str!("recorded.txt").lines() {
        let (input, answer) = line.split_once(' ').unwrap();
        let input = bytes(input);
        let mut input = input.as_slice();
        let message = taken(&mut input);
        let marks: Vec<Mark> = (0..number(&mut input))
            .map(|_| {
                let (start, end) = (number(&mut input), number(&mut input));
                let kind = number(&mut input);
                let url = taken(&mut input);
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
        let mut out = Vec::new();
        out.extend((found.len() as u32).to_le_bytes());
        for link in &found {
            put(&mut out, &link.url);
            put(&mut out, &link.label);
            out.push(u8::from(link.is_email));
        }
        assert_eq!(out, bytes(answer), "{message}");
        count += 1;
    }
    assert!(count > 100);
}
