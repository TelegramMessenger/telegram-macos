use loom_bridge::{LoomBridgeAnswer, bytes};
use telegram_document_text::{Address, Span, html, inline, markdown};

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

pub fn rtf(flags: u64, input: &[u8]) -> LoomBridgeAnswer {
    use telegram_document_text::rtf;
    bytes(|| {
        let result = match flags {
            0 | 1 => rtf::read(input, flags == 1, is_safe),
            2 => rtf::read_rtfd(input, is_safe),
            _ => return None,
        };
        let value = result?;
        let mut out = Vec::new();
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
        if flags > 1 {
            return None;
        }
        let parsed = html::read(input, flags == 1, is_safe)?;
        let mut out = Vec::with_capacity(parsed.text.len() + parsed.links.len() + parsed.runs.len() * 18 + 16);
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

fn is_safe(address: &[u8]) -> bool {
    std::str::from_utf8(address).is_ok_and(telegram_document_records::is_safe_link)
}

fn resolved(address: &[u8]) -> Option<Address> {
    let written = std::str::from_utf8(address).ok()?;
    let absolute = telegram_document_records::absolute_link(written)?;
    let is_safe = telegram_document_records::is_safe_link(&absolute);
    Some(Address { text: absolute.into_bytes(), is_safe })
}

const MOST_PREPARED: usize = 2_097_152;

pub fn markdown(flags: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if flags != 0 {
            return None;
        }
        let prepared = markdown::prepare(input)?;
        if prepared.text.len() > MOST_PREPARED {
            return None;
        }
        let parsed = markdown::read(&prepared.text, resolved).0?;
        let mut out = Vec::new();
        put_u32(&mut out, prepared.formulas.len())?;
        for formula in &prepared.formulas {
            out.push(u8::from(formula.is_block));
            put_slice(&mut out, &formula.latex)?;
        }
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

fn lockdown(mut input: &[u8]) -> Option<Vec<u8>> {
    let labels = inline::Labels {
        image_with_alt: std::str::from_utf8(read_slice(&mut input)?).ok()?,
        image: std::str::from_utf8(read_slice(&mut input)?).ok()?,
    };
    let text = std::str::from_utf8(read_slice(&mut input)?).ok()?;
    if !input.is_empty() {
        return None;
    }
    inline::sanitize_lockdown(text, labels, telegram_document_records::web_host).map(|text| text.into_owned().into_bytes())
}

pub fn inline_markdown(flags: u64, input: &[u8]) -> LoomBridgeAnswer {
    use inline::Kind;
    bytes(|| {
        if flags == 16 && input.len() <= 16_777_216 {
            return lockdown(input);
        }
        if flags > 7 || input.len() > 2_097_152 {
            return None;
        }
        let text = std::str::from_utf8(input).ok()?;
        let parsed = inline::scan(text, flags & 1 != 0, flags & 2 != 0, |s| Some(s.into()))?;
        let unchanged = parsed.text == text;
        let body = if unchanged { &[][..] } else { parsed.text.as_bytes() };
        let mut out = Vec::with_capacity(9 + body.len() + parsed.entities.len() * 9 + parsed.strings.len());
        let page = flags & 4 != 0 && inline::wants_page(text);
        out.push(u8::from(page) | (u8::from(unchanged) << 1));
        put_slice(&mut out, body)?;
        put_u32(&mut out, parsed.entities.len())?;
        for entity in parsed.entities {
            out.extend_from_slice(&entity.range.start.to_le_bytes());
            out.extend_from_slice(&entity.range.end.to_le_bytes());
            let (tag, extra) = match entity.kind {
                Kind::Bold => (0, None),
                Kind::Italic => (1, None),
                Kind::Code => (2, None),
                Kind::Strikethrough => (3, None),
                Kind::Spoiler => (4, None),
                Kind::BlockQuote => (5, None),
                Kind::Pre(None) => (6, None),
                Kind::Pre(Some(language)) => (7, Some(language)),
                Kind::TextUrl(target) => (8, Some(target)),
            };
            out.push(tag);
            if let Some(span) = extra {
                put_slice(&mut out, &parsed.strings.as_bytes()[span.range()])?;
            }
        }
        Some(out)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use loom_bridge::find;

    fn read_u8(input: &mut &[u8]) -> Option<u8> {
        let (&byte, rest) = input.split_first()?;
        *input = rest;
        Some(byte)
    }

    fn answer_bytes(answer: LoomBridgeAnswer) -> Option<Vec<u8>> {
        let text = format!("{answer:?}");
        if answer.state != 0 {
            return None;
        }
        let id: u64 = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()?;
        Some(find::<Vec<u8>>(id)?.as_ref().clone())
    }

    #[test]
    fn lockdown_reads_hosts_and_rechecks_generated_links_in_one_call() {
        let mut input = Vec::new();
        for part in ["[{alt}](https://{host}/y)", "", "![x](https://a) ![y](https://a) [z](file:///a)"] {
            put_slice(&mut input, part.as_bytes()).unwrap();
        }
        assert_eq!(answer_bytes(inline_markdown(16, &input)).unwrap(), b"x (a) y (a) z");
        input.push(0);
        assert!(answer_bytes(inline_markdown(16, &input)).is_none());
        assert!(answer_bytes(inline_markdown(16, &[255; 12])).is_none());
    }

    #[test]
    fn inline_ranges_are_utf16_and_destinations_are_left_to_the_host() {
        let input = "😀[a](tg://chat?id=7)\n  ``".as_bytes();
        let raw = answer_bytes(inline_markdown(7, input)).unwrap();
        let mut rest = &raw[..];
        assert_eq!(read_u8(&mut rest), Some(0));
        assert_eq!(read_slice(&mut rest), Some("😀a\n  ".as_bytes()));
        assert_eq!(read_u32(&mut rest), Some(1));
        assert_eq!(read_u32(&mut rest), Some(2));
        assert_eq!(read_u32(&mut rest), Some(3));
        assert_eq!(read_u8(&mut rest), Some(8));
        assert_eq!(read_slice(&mut rest), Some(&b"tg://chat?id=7"[..]));
        assert!(rest.is_empty());
        assert_eq!(answer_bytes(inline_markdown(6, b"# A")).unwrap()[0], 1);
        assert_eq!(answer_bytes(inline_markdown(2, b"# A")).unwrap()[0], 0);
        assert!(answer_bytes(inline_markdown(8, b"")).is_none());
        assert!(answer_bytes(inline_markdown(0, &[0xff])).is_none());
        assert!(answer_bytes(inline_markdown(0, &vec![0; 2_097_153])).is_none());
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
    fn addresses_are_answered_no_looser_than_foundation() {
        use telegram_document_text::encoded;
        let hex = |text: &str| -> Vec<u8> {
            (0..text.len() / 2).map(|at| u8::from_str_radix(&text[2 * at..2 * at + 2], 16).unwrap()).collect()
        };
        let mut differences = Vec::new();
        let mut refusals = Vec::new();
        let mut compared = 0;
        for line in include_str!("../tests/foundation-addresses.txt").lines() {
            let (written, answer) = line.split_once(' ').unwrap();
            let written = hex(written);
            if written.is_empty() || encoded(&written) != written {
                continue;
            }
            compared += 1;
            let foundation = answer.strip_prefix('=').map(|text| String::from_utf8(hex(text)).unwrap());
            let answered = resolved(&written);
            if answered.is_some() != foundation.is_some() {
                refusals.push(String::from_utf8(written.clone()).unwrap());
            }
            let ours = answered.unwrap_or(Address { text: Vec::new(), is_safe: false });
            let theirs = foundation.as_deref().filter(|link| telegram_document_records::is_safe_link(link));
            assert!(!ours.is_safe || theirs.map(str::as_bytes) == Some(&ours.text[..]), "{}", line);
            if !ours.is_safe && theirs.is_some() {
                differences.push(String::from_utf8(written).unwrap());
            }
        }
        assert!(compared >= 100, "{compared}");
        assert_eq!(refusals, ["http://[fe80::1%en0]/", "tg://%/"]);
        assert_eq!(differences, ["http://[fe80::1%en0]/", "tg://%/"]);
    }

    #[test]
    fn a_rewritten_address_is_safe_up_to_the_limit_and_not_one_past_it() {
        let address = |length: usize| {
            let start = "https://\u{fc}/";
            let tail = length - "https://xn--tda/".len();
            format!("{start}{}", "a".repeat(tail))
        };
        let at = resolved(address(8192).as_bytes()).unwrap();
        assert_eq!((at.is_safe, at.text.len()), (true, 8192));
        let past = resolved(address(8193).as_bytes()).unwrap();
        assert_eq!((past.is_safe, past.text.len()), (false, 8193));
        assert!(is_safe(&at.text) && !is_safe(&past.text) && !is_safe(b"https://\xff/"));
    }

    fn markdown_text(input: &[u8]) -> Option<(usize, Vec<u8>)> {
        let raw = answer_bytes(markdown(0, input))?;
        let mut rest = &raw[..];
        let formulas = read_u32(&mut rest)?;
        for _ in 0..formulas {
            read_u8(&mut rest)?;
            read_slice(&mut rest)?;
        }
        Some((formulas, read_slice(&mut rest)?.to_vec()))
    }

    fn markdown_runs(input: &str) -> Option<usize> {
        let prepared = markdown::prepare(input.as_bytes())?;
        Some(markdown::read(&prepared.text, resolved).0?.runs.len())
    }

    #[test]
    fn html_and_markdown_round_trip() {
        let h = answer_bytes(html(1, b"<p>Hello <b>world</b></p>")).unwrap();
        assert_eq!(read_slice(&mut &h[..]), Some(&b"Hello world\n"[..]));
        let (formulas, text) = markdown_text(b"# Title\n\n**bold** $x^2$").unwrap();
        assert_eq!((formulas, &text[..]), (1, &b"Titlebold TGMDMATH0TGMD"[..]));
        let reply = answer_bytes(markdown(0, b"See $x^2$ and\n\n$$\ny\n$$")).unwrap();
        let mut rest = &reply[..];
        assert_eq!(read_u32(&mut rest), Some(2));
        assert_eq!((read_u8(&mut rest), read_slice(&mut rest)), (Some(0), Some(&b"x^2"[..])));
        assert_eq!((read_u8(&mut rest), read_slice(&mut rest)), (Some(1), Some(&b"y"[..])));
        assert!(markdown_text(b"").is_none());
    }

    #[test]
    fn markdown_input_is_read_up_to_two_mebibytes_and_not_one_byte_past_them() {
        let mut input = vec![b'\n'; MOST_PREPARED];
        input[0] = b'a';
        assert_eq!(markdown_text(&input), Some((0, b"a".to_vec())));
        input.push(b'\n');
        assert!(markdown_text(&input).is_none());
    }

    #[test]
    fn prepared_markdown_is_read_up_to_two_mebibytes_and_not_one_byte_past_them() {
        let growth = "TGMDMATH0TGMD".len() - "$x$".len();
        let mut input = vec![b'\n'; MOST_PREPARED - growth];
        input[..3].copy_from_slice(b"$x$");
        assert_eq!(markdown::prepare(&input).unwrap().text.len(), MOST_PREPARED);
        assert_eq!(markdown_text(&input), Some((1, b"TGMDMATH0TGMD".to_vec())));
        input.push(b'\n');
        assert!(input.len() < MOST_PREPARED);
        assert!(markdown_text(&input).is_none());
    }

    #[test]
    fn markdown_limits_hold_at_the_value_and_one_past_it() {
        let units = format!("{}{}", format!("{}\n", "a".repeat(999)).repeat(399), "a".repeat(1000));
        assert_eq!(markdown_text(units.as_bytes()).map(|(_, text)| text.len()), Some(400_000));
        assert!(markdown_text(format!("{units}a").as_bytes()).is_none());

        let lines = "*a*\n".repeat(9_999);
        assert_eq!(markdown_runs(&format!("{lines}*a* b")), Some(20_000));
        assert_eq!(markdown_runs(&format!("{lines}*a* b *c*")), None);

        assert_eq!(markdown_runs(&"a\n\n".repeat(10_000)), Some(10_000));
        assert_eq!(markdown_runs(&"a\n\n".repeat(10_001)), None);

        let nested = format!("{}a", "- ".repeat(63));
        assert_eq!(markdown_runs(&format!("> {nested}")), Some(1));
        assert_eq!(markdown_runs(&format!("> > {nested}")), None);
    }
}

#[cfg(test)]
mod apple_markdown;
