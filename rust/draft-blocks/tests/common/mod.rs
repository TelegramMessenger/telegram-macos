use std::fmt::Write;
use telegram_draft_blocks::{Block, Draft};

pub fn hex(bytes: &[u8]) -> String {
    let mut out = String::new();
    for b in bytes {
        write!(out, "{b:02x}").unwrap();
    }
    out
}

pub fn describe(draft: &Draft, text: &[u16], payloads: &[String]) -> String {
    let string = |range| hex(String::from_utf16_lossy(&text[range]).as_bytes());
    let mut out = String::new();
    let mut ids = Vec::new();
    let mut quote_end = None;
    for (i, block) in draft.blocks.iter().enumerate() {
        match block {
            Block::Quote { mark, children, .. } => {
                assert_eq!(children.start, i + 1);
                let collapsed = payloads[*mark] == "1";
                out.push(if collapsed { '[' } else { '{' });
                quote_end = Some((children.end, if collapsed { ']' } else { '}' }));
            }
            Block::Code { text, mark } => {
                write!(out, "C{}/0:{}", payloads[*mark], string(text.clone())).unwrap();
            }
            Block::Paragraph { text, runs } => {
                out.push('P');
                let mut at = text.start;
                for r in &draft.runs[runs.clone()] {
                    assert_eq!(r.text.start, at);
                    at = r.text.end;
                    write!(out, "/{}:", r.flags).unwrap();
                    if r.emoji.is_some() {
                        out.push_str("efbfbc");
                    } else {
                        out.push_str(&string(r.text.clone()));
                    }
                    if let Some(mark) = r.link {
                        write!(out, "@{}", hex(payloads[mark].as_bytes())).unwrap();
                    }
                    if let Some(e) = &r.emoji {
                        let id = ids.iter().position(|v| v == &e).unwrap_or_else(|| {
                            ids.push(e);
                            ids.len() - 1
                        });
                        write!(out, "#{id}.{}.{}", payloads[e.mark], string(e.alt_text.clone())).unwrap();
                    }
                }
                assert_eq!(at, text.end);
            }
        }
        if let Some((end, close)) = quote_end
            && i + 1 == end
        {
            out.push(close);
            quote_end = None;
        }
    }
    assert!(quote_end.is_none());
    out
}
