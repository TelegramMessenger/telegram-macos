use loom_bridge::{LoomBridgeAnswer, border, find, keep};
use telegram_text_reveal::{Character, Content, Line, reveal as compute_reveal};

border! {
    answer telegram_text_reveal_open = open;
}

border! {
    fill telegram_text_reveal_run = run;
}

enum OwnedContent {
    Characters(usize, usize),
    Unmeasured { length: u32, width: f64 },
}

struct OwnedLine {
    left: f64,
    bottom: f64,
    visual_right: f64,
    content: OwnedContent,
}

pub(crate) struct OwnedLines {
    lines: Vec<OwnedLine>,
    chars: Vec<Character>,
}

impl OwnedLines {
    pub(crate) fn lines(&self) -> Vec<Line<'_>> {
        self.lines
            .iter()
            .map(|line| Line {
                left: line.left,
                bottom: line.bottom,
                visual_right: line.visual_right,
                content: match line.content {
                    OwnedContent::Characters(start, end) => Content::Characters(&self.chars[start..end]),
                    OwnedContent::Unmeasured { length, width } => Content::Unmeasured { length, width },
                },
            })
            .collect()
    }
}

struct Words<'a> {
    rest: &'a [[u8; 8]],
}

impl<'a> Words<'a> {
    fn next_u64(&mut self) -> Option<u64> {
        let (&head, tail) = self.rest.split_first()?;
        self.rest = tail;
        Some(u64::from_ne_bytes(head))
    }

    fn next_f64(&mut self) -> Option<f64> {
        Some(f64::from_bits(self.next_u64()?))
    }
}

pub fn open(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |owned: &OwnedLines| owned.lines.len(),
        || {
            let (chunks, []) = input.as_chunks::<8>() else {
                return None;
            };
            let mut reader = Words { rest: chunks };
            let line_count = usize::try_from(reader.next_u64()?).ok()?;
            if line_count.checked_mul(4)? > reader.rest.len() {
                return None;
            }
            let mut lines = Vec::with_capacity(line_count);
            let mut chars = Vec::new();
            for _ in 0..line_count {
                let left = reader.next_f64()?;
                let bottom = reader.next_f64()?;
                let visual_right = reader.next_f64()?;
                let tag = reader.next_u64()? as i64;
                let content = if tag >= 0 {
                    let count = usize::try_from(tag).ok()?;
                    if count.checked_mul(2)? > reader.rest.len() {
                        return None;
                    }
                    let start = chars.len();
                    chars.reserve(count);
                    for _ in 0..count {
                        let width = reader.next_f64()?;
                        let offset = reader.next_f64()?;
                        chars.push(Character { width, offset });
                    }
                    OwnedContent::Characters(start, chars.len())
                } else {
                    let length = u32::try_from((-1i64).checked_sub(tag)?).ok()?;
                    let width = reader.next_f64()?;
                    OwnedContent::Unmeasured { length, width }
                };
                lines.push(OwnedLine {
                    left,
                    bottom,
                    visual_right,
                    content,
                });
            }
            if !reader.rest.is_empty() {
                return None;
            }
            Some(OwnedLines { lines, chars })
        },
    )
}

pub fn run(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let (budget_chunks, []) = input.as_chunks::<8>() else {
        return false;
    };
    let Some(needed) = budget_chunks.len().checked_mul(24) else {
        return false;
    };
    if output.len() != needed {
        return false;
    }
    let Some(owned) = find::<OwnedLines>(id) else {
        return false;
    };
    let mut budgets = Vec::with_capacity(budget_chunks.len());
    for &chunk in budget_chunks {
        budgets.push(i64::from_ne_bytes(chunk));
    }
    let lines = owned.lines();
    let results = compute_reveal(&lines, &budgets);
    for (dst, item) in output.chunks_exact_mut(24).zip(results) {
        let Ok(count) = u64::try_from(item.count) else {
            return false;
        };
        dst[0..8].copy_from_slice(&count.to_ne_bytes());
        dst[8..16].copy_from_slice(&item.width.to_bits().to_ne_bytes());
        dst[16..24].copy_from_slice(&item.height.to_bits().to_ne_bytes());
    }
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    fn answer_id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        if !text.ends_with("state: 0 }") {
            return None;
        }
        text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()
    }

    #[test]
    fn text_reveal_border_computes_and_validates() {
        let words: Vec<u64> = vec![
            2,
            0.0f64.to_bits(),
            20.0f64.to_bits(),
            30.0f64.to_bits(),
            2,
            10.0f64.to_bits(),
            0.0f64.to_bits(),
            20.0f64.to_bits(),
            10.0f64.to_bits(),
            0.0f64.to_bits(),
            40.0f64.to_bits(),
            50.0f64.to_bits(),
            (-1i64 - 5) as u64,
            50.0f64.to_bits(),
        ];
        let raw: Vec<u8> = words.iter().flat_map(|w| w.to_ne_bytes()).collect();
        let id = answer_id(open(0, &raw)).unwrap();
        let budgets: Vec<u8> = [0i64, 15, 55].iter().flat_map(|b| b.to_ne_bytes()).collect();
        let mut out = [0u8; 72];
        assert!(run(id, &budgets, &mut out));
        let got: Vec<u64> = out.chunks_exact(8).map(|c| u64::from_ne_bytes(c.try_into().unwrap())).collect();
        assert_eq!(got[0], 0);
        assert_eq!(got[3], 1);
        assert_eq!(f64::from_bits(got[4]), 10.0);
        assert_eq!(f64::from_bits(got[5]), 20.0);
        assert_eq!(got[6], 4);
        assert_eq!(f64::from_bits(got[7]), 30.0);
        assert_eq!(f64::from_bits(got[8]), 40.0);
        assert!(!run(id, &budgets[..4], &mut out));
        assert!(!run(id, &budgets, &mut out[..24]));
        assert!(answer_id(open(0, &raw[..raw.len() - 8])).is_none());
    }
}
