const LABEL_LIMIT: usize = 63;
const NAME_LIMIT: usize = 1024;
const BASE: u32 = 36;

fn is_script_letter(c: char) -> bool {
    matches!(c,
        '\u{df}'..='\u{f6}'
            | '\u{f8}'..='\u{131}'
            | '\u{134}'..='\u{13e}'
            | '\u{141}'..='\u{148}'
            | '\u{14a}'..='\u{17e}'
            | '\u{3ac}'..='\u{3ce}'
            | '\u{430}'..='\u{45f}'
            | '\u{491}'
            | '\u{3041}'..='\u{3096}'
            | '\u{30a1}'..='\u{30fa}'
            | '\u{30fc}'..='\u{30fe}'
            | '\u{3400}'..='\u{4dbf}'
            | '\u{4e00}'..='\u{9fff}'
            | '\u{ac00}'..='\u{d7a3}')
}

fn is_label(label: &[char]) -> bool {
    let hyphens = label.first() == Some(&'-') || label.last() == Some(&'-') || label.get(2..4) == Some(&['-', '-']);
    let known = |c: &char| c.is_ascii_alphanumeric() || *c == '-' || is_script_letter(*c);
    !label.is_empty() && !hyphens && label.iter().all(known)
}

fn adapt(delta: u32, points: u32, first: bool) -> u32 {
    let mut delta = if first { delta / 700 } else { delta / 2 };
    delta = delta.saturating_add(delta / points.max(1));
    let mut k = 0;
    while delta > 455 {
        delta /= 35;
        k += BASE;
    }
    k + 36 * delta / (delta + 38)
}

fn digit(value: u32) -> char {
    let value = value as u8;
    char::from(if value < 26 { b'a' + value } else { b'0' + value.saturating_sub(26) })
}

fn punycode(label: &[char]) -> Option<String> {
    let mut out: String = label.iter().filter(|c| c.is_ascii()).collect();
    let basic = out.len() as u32;
    let mut handled = basic;
    if basic > 0 {
        out.push('-');
    }
    let (mut n, mut delta, mut bias) = (128u32, 0u32, 72);
    while (handled as usize) < label.len() {
        let next = label.iter().map(|&c| u32::from(c)).filter(|&c| c >= n).min()?;
        delta = delta.checked_add((next - n).checked_mul(handled + 1)?)?;
        n = next;
        for &c in label {
            let c = u32::from(c);
            if c < n {
                delta = delta.checked_add(1)?;
            }
            if c != n {
                continue;
            }
            let mut q = delta;
            let mut k = BASE;
            loop {
                let t = k.saturating_sub(bias).clamp(1, 26);
                if q < t {
                    break;
                }
                out.push(digit(t + (q - t) % (BASE - t)));
                q = (q - t) / (BASE - t);
                k += BASE;
            }
            out.push(digit(q));
            bias = adapt(delta, handled + 1, handled == basic);
            delta = 0;
            handled += 1;
        }
        delta = delta.checked_add(1)?;
        n += 1;
    }
    Some(out)
}

fn ascii_label(part: &str) -> Option<String> {
    let label: Vec<char> = part.chars().collect();
    if label.len() > LABEL_LIMIT || !is_label(&label) {
        return None;
    }
    let ascii = if part.is_ascii() { part.to_owned() } else { format!("xn--{}", punycode(&label)?) };
    (ascii.len() <= LABEL_LIMIT).then_some(ascii)
}

pub fn to_ascii(name: &str) -> Option<String> {
    if name.len() > NAME_LIMIT {
        return None;
    }
    let name: String = name.chars().flat_map(char::to_lowercase).collect();
    let (name, dot) = match name.strip_suffix('.') {
        Some(name) => (name, "."),
        None => (name.as_str(), ""),
    };
    let labels = name.split('.').map(ascii_label).collect::<Option<Vec<_>>>()?;
    Some(labels.join(".") + dot)
}
