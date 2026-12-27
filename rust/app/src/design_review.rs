use loom_bridge::{LoomBridgeAnswer, bytes};
use std::str;
use telegram_design_review::{Severity, findings};

fn push_u32(out: &mut Vec<u8>, value: usize) {
    out.extend_from_slice(&(value as u32).to_le_bytes());
}

fn push_str(out: &mut Vec<u8>, text: &str) {
    push_u32(out, text.len());
    out.extend_from_slice(text.as_bytes());
}

pub fn review(limit: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let source = str::from_utf8(input).ok()?;
        let found = findings(source, usize::try_from(limit).unwrap_or(usize::MAX));
        let mut out = Vec::with_capacity(4 + found.len() * 256);
        push_u32(&mut out, found.len());
        for item in found {
            let severity = match item.severity {
                Severity::Error => 0u8,
                Severity::Warning => 1u8,
                Severity::Info => 2u8,
            };
            out.push(severity);
            push_u32(&mut out, item.line);
            push_str(&mut out, item.rule);
            push_str(&mut out, &item.code);
            push_str(&mut out, &item.problem);
            push_str(&mut out, &item.fix);
            push_str(&mut out, item.guide);
        }
        Some(out)
    })
}
