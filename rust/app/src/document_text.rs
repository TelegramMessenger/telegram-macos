use loom_bridge::{LoomBridgeAnswer, bytes};
use std::collections::{HashMap, HashSet};
use telegram_document_text::{Address, Span, encoded, html, markdown};

fn put_u32(out: &mut Vec<u8>, value: usize) -> Option<()> {
    out.extend_from_slice(&u32::try_from(value).ok()?.to_le_bytes());
    Some(())
}

fn put_u64(out: &mut Vec<u8>, value: u64) {
    out.extend_from_slice(&value.to_le_bytes());
}

fn put_slice(out: &mut Vec<u8>, bytes: &[u8]) -> Option<()> {
    put_u32(out, bytes.len())?;
    out.extend_from_slice(bytes);
    Some(())
}

fn put_span(out: &mut Vec<u8>, span: Option<Span>) {
    match span {
        Some(span) => {
            out.push(1);
            out.extend_from_slice(&span.start.to_le_bytes());
            out.extend_from_slice(&span.end.to_le_bytes());
        }
        None => {
            out.push(0);
            out.extend_from_slice(&[0; 8]);
        }
    }
}

fn read_u32<'a>(input: &mut &'a [u8]) -> Option<usize> {
    let (head, rest) = input.split_first_chunk::<4>()?;
    *input = rest;
    usize::try_from(u32::from_le_bytes(*head)).ok()
}

fn read_slice<'a>(input: &mut &'a [u8]) -> Option<&'a [u8]> {
    let length = read_u32(input)?;
    let (head, rest) = input.split_at_checked(length)?;
    *input = rest;
    Some(head)
}

fn read_u8<'a>(input: &mut &'a [u8]) -> Option<u8> {
    let (&byte, rest) = input.split_first()?;
    *input = rest;
    Some(byte)
}

pub fn rtf(flags: u64, input: &[u8]) -> LoomBridgeAnswer {
    use telegram_document_text::rtf;
    bytes(|| {
        let safe = |address: &[u8]| std::str::from_utf8(address).is_ok_and(telegram_document_records::is_safe_link);
        let mut work = 0;
        let result = match flags {
            0 | 1 => rtf::read_with_work(input, flags == 1, safe, &mut work),
            2 => rtf::read_rtfd(input, safe),
            _ => return None,
        };
        let mut out = Vec::new();
        put_u64(&mut out, work as u64);
        let Some(value) = result else { return Some(out) };
        out.reserve(value.text.len() + value.runs.len() * 30 + 16);
        put_slice(&mut out, value.text.as_bytes())?;
        for strings in [&value.font_names, &value.links] {
            put_u32(&mut out, strings.len())?;
            for string in strings {
                put_slice(&mut out, string.as_bytes())?;
            }
        }
        put_u32(&mut out, value.runs.len())?;
        for run in value.runs {
            out.extend_from_slice(&run.location.to_le_bytes());
            out.extend_from_slice(&run.length.to_le_bytes());
            put_u32(&mut out, run.font.map_or(0, |i| i + 1))?;
            put_u32(&mut out, run.link.map_or(0, |i| i + 1))?;
            put_u64(&mut out, run.size.unwrap_or_default().to_bits());
            out.extend_from_slice(&run.underline.unwrap_or_default().to_le_bytes());
            out.extend_from_slice(&run.strikethrough.unwrap_or_default().to_le_bytes());
            out.push(run.alignment.unwrap_or(u8::MAX));
            out.push(u8::from(run.bold) | u8::from(run.italic) << 1 | u8::from(run.monospaced) << 2
                | u8::from(run.foreground.is_some()) << 3 | u8::from(run.background.is_some()) << 4);
            for color in [run.foreground, run.background].into_iter().flatten() {
                for component in color {
                    put_u64(&mut out, component.to_bits());
                }
            }
        }
        Some(out)
    })
}

pub fn html(flags: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if flags > 3 {
            return None;
        }
        let is_sanitized = flags & 1 != 0;
        let has_known = flags & 2 != 0;
        let mut rest = input;
        let mut known: HashMap<&[u8], bool> = HashMap::new();
        if has_known {
            let count = read_u32(&mut rest)?;
            for _ in 0..count {
                let key = read_slice(&mut rest)?;
                let safe = read_u8(&mut rest)?;
                if safe > 1 {
                    return None;
                }
                known.insert(key, safe == 1);
            }
        }
        let mut missing: Vec<Vec<u8>> = Vec::new();
        let mut seen: HashSet<Vec<u8>> = HashSet::new();
        let parsed = html::read(rest, is_sanitized, |address| {
            if let Some(&safe) = known.get(address) {
                return safe;
            }
            if !has_known && seen.insert(address.to_vec()) {
                missing.push(address.to_vec());
            }
            false
        });
        if !missing.is_empty() {
            let mut out = Vec::new();
            out.push(1);
            put_u32(&mut out, missing.len())?;
            for address in &missing {
                put_slice(&mut out, address)?;
            }
            return Some(out);
        }
        let parsed = parsed?;
        let mut out = Vec::with_capacity(
            parsed.text.len() + parsed.links.len() + parsed.runs.len() * 18 + 16,
        );
        out.push(0);
        put_slice(&mut out, &parsed.text)?;
        put_slice(&mut out, &parsed.links)?;
        put_u32(&mut out, parsed.runs.len())?;
        for run in &parsed.runs {
            out.extend_from_slice(&run.location.to_le_bytes());
            out.extend_from_slice(&run.length.to_le_bytes());
            out.push(run.style);
            put_span(&mut out, run.link);
        }
        Some(out)
    })
}

pub fn markdown(flags: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if flags > 1 {
            return None;
        }
        let has_known = flags == 1;
        let mut rest = input;
        let mut known: HashMap<&[u8], Option<(&[u8], bool)>> = HashMap::new();
        if has_known {
            let count = read_u32(&mut rest)?;
            for _ in 0..count {
                let key = read_slice(&mut rest)?;
                let state = read_u8(&mut rest)?;
                match state {
                    0 => {
                        known.insert(key, None);
                    }
                    1 | 2 => {
                        let text = read_slice(&mut rest)?;
                        known.insert(key, Some((text, state == 2)));
                    }
                    _ => return None,
                }
            }
        }
        let mut missing: Vec<Vec<u8>> = Vec::new();
        let mut seen: HashSet<Vec<u8>> = HashSet::new();
        let (parsed, steps) = markdown::read(rest, |address| {
            if let Some(found) = known.get(address) {
                return found.map(|(text, is_safe)| Address {
                    text: text.to_vec(),
                    is_safe,
                });
            }
            if !has_known && seen.insert(address.to_vec()) {
                missing.push(address.to_vec());
            }
            None
        });
        let mut out = Vec::new();
        if !missing.is_empty() {
            out.push(1);
            put_u64(&mut out, steps as u64);
            put_u32(&mut out, missing.len())?;
            for address in &missing {
                put_slice(&mut out, address)?;
            }
            return Some(out);
        }
        let Some(parsed) = parsed else {
            out.push(2);
            put_u64(&mut out, steps as u64);
            return Some(out);
        };
        out.push(0);
        put_u64(&mut out, steps as u64);
        put_slice(&mut out, &parsed.text)?;
        put_slice(&mut out, &parsed.strings)?;
        put_slice(&mut out, &parsed.columns)?;
        put_u32(&mut out, parsed.components.len())?;
        for component in &parsed.components {
            out.extend_from_slice(&component.parent.to_le_bytes());
            out.extend_from_slice(&component.value.to_le_bytes());
            out.push(component.kind as u8);
            put_span(&mut out, component.hint);
            out.extend_from_slice(&component.columns.start.to_le_bytes());
            out.extend_from_slice(&component.columns.end.to_le_bytes());
        }
        put_u32(&mut out, parsed.runs.len())?;
        for run in &parsed.runs {
            out.extend_from_slice(&run.location.to_le_bytes());
            out.extend_from_slice(&run.length.to_le_bytes());
            out.extend_from_slice(&run.component.to_le_bytes());
            out.extend_from_slice(&run.style.to_le_bytes());
            put_span(&mut out, run.link);
            put_span(&mut out, run.title);
        }
        Some(out)
    })
}

pub fn prepare(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let prepared = markdown::prepare(input)?;
        let mut out = Vec::with_capacity(prepared.text.len() + 16);
        put_slice(&mut out, &prepared.text)?;
        put_u32(&mut out, prepared.formulas.len())?;
        for formula in &prepared.formulas {
            out.push(u8::from(formula.is_block));
            put_slice(&mut out, &formula.latex)?;
        }
        Some(out)
    })
}

pub fn html_blocks(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let mut blocks: Vec<(bool, Vec<u8>)> = Vec::new();
        markdown::html_blocks(input, |text, is_code| {
            blocks.push((is_code, text.to_vec()));
        });
        let mut out = Vec::new();
        put_u32(&mut out, blocks.len())?;
        for (is_code, text) in &blocks {
            out.push(u8::from(*is_code));
            put_slice(&mut out, text)?;
        }
        Some(out)
    })
}

pub fn encode_link(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| Some(encoded(input)))
}

#[cfg(test)]
mod tests {
    use super::*;
    use loom_bridge::find;

    fn answer_bytes(answer: LoomBridgeAnswer) -> Option<Vec<u8>> {
        let text = format!("{answer:?}");
        if !text.ends_with("state: 0 }") {
            return None;
        }
        let id: u64 = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()?;
        Some(find::<Vec<u8>>(id)?.as_ref().clone())
    }

    #[test]
    fn bad_flags_and_truncated_tables_are_refused() {
        assert!(answer_bytes(html(4, b"<p>a</p>")).is_none());
        assert!(answer_bytes(html(2, &[1, 0])).is_none());
        assert!(answer_bytes(html(2, &[1, 0, 0, 0, 1, 0, 0, 0, b'a', 2])).is_none());
        assert!(answer_bytes(markdown(2, b"hi")).is_none());
        assert!(answer_bytes(markdown(1, &[1, 0])).is_none());
        assert!(answer_bytes(markdown(1, &[1, 0, 0, 0, 1, 0, 0, 0, b'a', 3])).is_none());
    }

    #[test]
    fn html_markdown_prepare_and_blocks_round_trip() {
        let h = answer_bytes(html(1, b"<p>Hello <b>world</b></p>")).unwrap();
        assert_eq!(h[0], 0);
        let m = answer_bytes(markdown(0, b"# Title\n\n**bold**")).unwrap();
        assert_eq!(m[0], 0);
        let p = answer_bytes(prepare(0, b"See $x^2$")).unwrap();
        assert!(!p.is_empty());
        let b = answer_bytes(html_blocks(0, b"<p>One</p><pre>Two</pre>")).unwrap();
        assert_eq!(&b[..4], &2u32.to_le_bytes());
        assert_eq!(
            answer_bytes(encode_link(0, b"https://example.org/a b")).unwrap(),
            b"https://example.org/a%20b"
        );
    }
}
