use telegram_caption_offsets::{Item, offsets};

pub fn map(length: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(length) = i64::try_from(length).ok() else { return false; };
    let (records, rest) = input.as_chunks::<24>();
    if !rest.is_empty() || input.len() != output.len() || records.len() > 1 << 20 { return false; }
    let items = records.iter().map(|record| {
        let (words, []) = record.as_chunks::<8>() else { return None; };
        let emoji = match i64::from_le_bytes(words[2]) { 0 => false, 1 => true, _ => return None };
        Some(Item { start: i64::from_le_bytes(words[0]), end: i64::from_le_bytes(words[1]), emoji })
    }).collect::<Option<Vec<_>>>();
    let Some(items) = items else { return false; };
    let Some(plan) = offsets(length, &items) else { return false; };
    for (record, plan) in output.chunks_exact_mut(24).zip(plan) {
        record[..8].copy_from_slice(&plan.start.to_le_bytes());
        record[8..16].copy_from_slice(&plan.end.to_le_bytes());
        record[16..].copy_from_slice(&(i64::from(plan.selected) | (i64::from(plan.replacement) << 1)).to_le_bytes());
    }
    true
}
