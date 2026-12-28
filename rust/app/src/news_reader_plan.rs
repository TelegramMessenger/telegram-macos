use telegram_news_reader_plan::{eviction_indices, prepare};

pub fn plan(mode: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Ok(anchor) = usize::try_from(mode >> 3) else { return false; };
    prepare(input, anchor, mode & 1 != 0, mode & 2 != 0, mode & 4 != 0, output)
}

pub fn evict(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let (words, []) = input.as_chunks::<8>() else { return false; };
    let (out, []) = output.as_chunks_mut::<8>() else { return false; };
    let [limit, kept, stamps @ ..] = words else { return false; };
    let (Ok(limit), Ok(kept)) = (usize::try_from(u64::from_ne_bytes(*limit)), usize::try_from(u64::from_ne_bytes(*kept))) else {
        return false;
    };
    let excess = stamps.len().saturating_sub(limit.max(kept));
    if out.len() != excess + 1 { return false; }
    let entries: Vec<_> = stamps.iter().map(|&w| u64::from_ne_bytes(w)).collect();
    let mut indices = vec![0; excess];
    let Some(count) = eviction_indices(&entries, limit, kept, &mut indices) else { return false; };
    out[0] = (count as u64).to_ne_bytes();
    for (word, index) in out[1..].iter_mut().zip(indices.into_iter().take(count)) {
        *word = (index as u64).to_ne_bytes();
    }
    true
}

loom_bridge::border! {
    fill telegram_news_reader_plan = plan;
    fill telegram_news_reader_evict = evict;
}
