use loom_bridge::{LoomBridgeAnswer, border, bytes};
use telegram_design_review::{Severity, review};

border! {
    answer telegram_design_review = review_source;
}

fn push_len(out: &mut Vec<u8>, len: usize) -> Option<()> {
    let value = u32::try_from(len).ok()?;
    out.extend_from_slice(&value.to_le_bytes());
    Some(())
}

fn push_str(out: &mut Vec<u8>, text: &str) -> Option<()> {
    push_len(out, text.len())?;
    out.extend_from_slice(text.as_bytes());
    Some(())
}

pub fn review_source(limit: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let source = std::str::from_utf8(input).ok()?;
        let found = review(source, usize::try_from(limit).unwrap_or(usize::MAX));
        if found.is_empty() {
            return Some(Vec::new());
        }
        let mut out = Vec::with_capacity(4 + found.len() * 256);
        push_len(&mut out, found.len())?;
        for item in found {
            out.push(match item.severity {
                Severity::Error => 0,
                Severity::Warning => 1,
                Severity::Info => 2,
            });
            push_len(&mut out, item.line)?;
            push_str(&mut out, item.rule)?;
            push_str(&mut out, &item.code)?;
            push_str(&mut out, &item.problem)?;
            push_str(&mut out, &item.fix)?;
            push_str(&mut out, item.guide)?;
        }
        Some(out)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn bytes_of(answer: LoomBridgeAnswer) -> Option<Vec<u8>> {
        let text = format!("{answer:?}");
        if !text.ends_with("state: 0 }") {
            return None;
        }
        let id: u64 = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()?;
        let kept = loom_bridge::find::<Vec<u8>>(id)?;
        Some((*kept).clone())
    }

    #[test]
    fn encodes_findings_and_empty_clean_source() {
        assert_eq!(bytes_of(review_source(60, b"Screen { }")), Some(Vec::new()));
        let encoded = bytes_of(review_source(60, b"Text(\"Hello world\")")).unwrap();
        assert_eq!(u32::from_le_bytes(encoded[..4].try_into().unwrap()), 1);
        assert_eq!(encoded[4], 2);
        assert_eq!(u32::from_le_bytes(encoded[5..9].try_into().unwrap()), 1);
        assert!(bytes_of(review_source(60, &[0xFF])).is_none());
    }
}
