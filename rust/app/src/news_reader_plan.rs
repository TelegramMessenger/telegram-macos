use telegram_news_reader_plan::{eviction_indices, prepare};

pub fn plan(mode: u64, input: &[u8], output: &mut [u8]) -> bool {
    if mode == u64::MAX {
        return preview_lines(input, output);
    }
    let Ok(anchor) = usize::try_from(mode >> 3) else { return false; };
    prepare(input, anchor, mode & 1 != 0, mode & 2 != 0, mode & 4 != 0, output)
}

fn preview_lines(lines: &[u8], output: &mut [u8]) -> bool {
    const VISIBLE: u8 = 1;
    const TEXT: u8 = 2;
    let ([long, short, endpoint], []) = output.as_chunks_mut::<4>() else {
        return false;
    };
    if lines.len() > u32::MAX as usize {
        return false;
    }
    let mut visible = 0usize;
    let mut nonblank = 0usize;
    let mut visible_text = 0usize;
    let mut tenth = 0;
    let mut third = 0;
    let mut end = 0;
    for (index, &flags) in lines.iter().enumerate() {
        if flags & !(VISIBLE | TEXT) != 0 {
            return false;
        }
        if flags & TEXT != 0 {
            nonblank += 1;
            if nonblank == 3 {
                end = index as u32 + 1;
            }
        }
        if flags & VISIBLE != 0 {
            visible += 1;
            if visible == 10 {
                tenth = index as u32 + 1;
            }
            if flags & TEXT != 0 {
                visible_text += 1;
                if visible_text == 3 {
                    third = index as u32 + 1;
                }
            }
        }
    }
    *long = (if visible > 10 { tenth } else { 0 }).to_le_bytes();
    *short = (if visible_text > 4 { third } else { 0 }).to_le_bytes();
    *endpoint = (if visible_text > 4 { end } else { 0 }).to_le_bytes();
    true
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn preview_lines_keep_cutoffs_and_distinguish_text_from_visible_text() {
        let cuts = |lines: &[u8]| {
            let mut result = [0; 12];
            assert!(plan(u64::MAX, lines, &mut result));
            result.as_chunks::<4>().0.iter().map(|word| u32::from_le_bytes(*word)).collect::<Vec<_>>()
        };
        assert_eq!(cuts(&[3; 4]), [0, 0, 0]);
        assert_eq!(cuts(&[3; 5]), [0, 3, 3]);
        assert_eq!(cuts(&[3; 10]), [0, 3, 3]);
        assert_eq!(cuts(&[3; 11]), [10, 3, 3]);
        assert_eq!(cuts(&[1; 11]), [10, 0, 0]);
        assert_eq!(cuts(&[1, 3, 2, 3, 1, 3, 3, 3, 1, 1, 1, 1]), [11, 6, 4]);
        assert!(!plan(u64::MAX, &[4], &mut [0; 12]));
        assert!(!plan(u64::MAX, &[3], &mut [0; 11]));
    }
}
