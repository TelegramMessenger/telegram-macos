use telegram_rich_text_copy::{Style, copy};

fn decode(hex: &str) -> String {
    let bytes = (0..hex.len()).step_by(2).map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap()).collect();
    String::from_utf8(bytes).unwrap()
}

#[test]
fn recorded_selections() {
    use Style::*;
    let styles = [Quote, Pre, Bold, Italic, Underline, Strikethrough, Code];
    let mut count = 0;
    for line in include_str!("swift.txt").lines() {
        count += 1;
        let mut fields = line.split('|');
        let text = decode(fields.next().unwrap());
        let marks: Vec<_> = fields
            .next()
            .unwrap()
            .split_terminator(',')
            .map(|mark| {
                let mut parts = mark.split(':');
                let start: isize = parts.next().unwrap().parse().unwrap();
                let end = parts.next().unwrap().parse().unwrap();
                let key = parts.next().unwrap();
                (start..end, key, key.strip_prefix('L').map(decode))
            })
            .collect();
        let marks: Vec<_> = marks
            .iter()
            .map(|(range, key, url)| {
                let style = match url {
                    Some(url) => Link(url),
                    None => styles[key.parse::<usize>().unwrap()],
                };
                (range.clone(), style)
            })
            .collect();
        let result = copy(&text, &marks);
        assert_eq!(result.html, decode(fields.next().unwrap()), "HTML line {count}");
        assert_eq!(result.rtf, decode(fields.next().unwrap()), "RTF line {count}");
    }
    assert_eq!(count, 161);
}
