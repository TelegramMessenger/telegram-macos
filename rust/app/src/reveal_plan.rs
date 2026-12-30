use crate::text_reveal::OwnedLines;
use loom_bridge::{LoomBridgeAnswer, bytes, find};
use std::sync::Arc;
use telegram_reveal_plan::{
    Decision, Item, Kind, Piece, Rect, Row, Sample, Segment, Streams, plan,
};
use telegram_text_reveal::{Character, Content, Line};

struct Reader<'a>(&'a [u8]);

impl Reader<'_> {
    fn word(&mut self) -> Option<u64> {
        let (bytes, rest) = self.0.split_at_checked(8)?;
        self.0 = rest;
        Some(u64::from_le_bytes(bytes.try_into().ok()?))
    }

    fn number(&mut self) -> Option<usize> {
        usize::try_from(i64::try_from(self.word()?).ok()?).ok()
    }

    fn scalar(&mut self) -> Option<f64> {
        let value = f64::from_bits(self.word()?);
        value.is_finite().then_some(value)
    }

    fn count(&mut self, words: usize) -> Option<usize> {
        let n = self.number()?;
        (n <= self.0.len() / 8 / words).then_some(n)
    }

    fn samples(&mut self) -> Option<Vec<Sample>> {
        (0..self.count(2)?)
            .map(|_| {
                Some(Sample {
                    time: self.scalar()?,
                    count: self.number()?,
                })
            })
            .collect()
    }

    fn line(&mut self) -> Option<Measured> {
        let left = self.scalar()?;
        let bottom = self.scalar()?;
        let visual_right = self.scalar()?;
        let content = match self.word()? {
            0 => Ink::Width(u32::try_from(self.word()?).ok()?, self.scalar()?),
            1 => {
                let characters = (0..self.count(2)?)
                    .map(|_| {
                        Some(Character {
                            width: self.scalar()?,
                            offset: self.scalar()?,
                        })
                    })
                    .collect::<Option<_>>()?;
                Ink::Characters(characters)
            }
            _ => return None,
        };
        Some(Measured {
            left,
            bottom,
            visual_right,
            content,
        })
    }

    fn items<'a>(&mut self, depth: usize) -> Option<Vec<Block<'a>>> {
        let n = self.count(7)?;
        if depth > 64 {
            return None;
        }
        let mut items = Vec::with_capacity(n);
        for _ in 0..n {
            let start = self.number()?;
            let end = self.number()?;
            let frame = Rect {
                x: self.scalar()?,
                y: self.scalar()?,
                width: self.scalar()?,
                height: self.scalar()?,
            };
            let data = match self.word()? {
                0 => Data::Other,
                1 => Data::Thinking,
                2 => Data::Code,
                3 => {
                    let measured = (0..self.count(5)?)
                        .map(|_| self.line())
                        .collect::<Option<_>>()?;
                    Data::Text(measured, Vec::new())
                }
                4 => {
                    let title = self.scalar()?;
                    let rows = (0..self.count(2)?)
                        .map(|_| {
                            Some(Row {
                                start: self.number()?,
                                bottom: self.scalar()?,
                            })
                        })
                        .collect::<Option<_>>()?;
                    Data::Table(title, rows)
                }
                5 => Data::Details(self.scalar()?, self.items(depth + 1)?, Vec::new()),
                6 => Data::CachedText(find::<OwnedLines>(self.word()?)?, Vec::new()),
                _ => return None,
            };
            items.push(Block {
                start,
                end,
                frame,
                data,
            });
        }
        Some(items)
    }
}

enum Ink {
    Width(u32, f64),
    Characters(Vec<Character>),
}

struct Measured {
    left: f64,
    bottom: f64,
    visual_right: f64,
    content: Ink,
}

impl Measured {
    fn line(&self) -> Line<'_> {
        let content = match &self.content {
            Ink::Width(length, width) => Content::Unmeasured {
                length: *length,
                width: *width,
            },
            Ink::Characters(chars) => Content::Characters(chars),
        };
        Line {
            left: self.left,
            bottom: self.bottom,
            visual_right: self.visual_right,
            content,
        }
    }
}

enum Data<'a> {
    Other,
    Thinking,
    Code,
    Text(Vec<Measured>, Vec<Line<'a>>),
    CachedText(Arc<OwnedLines>, Vec<Line<'a>>),
    Table(f64, Vec<Row>),
    Details(f64, Vec<Block<'a>>, Vec<Item<'a>>),
}

struct Block<'a> {
    start: usize,
    end: usize,
    frame: Rect,
    data: Data<'a>,
}

impl<'a> Block<'a> {
    fn item(&'a mut self) -> Item<'a> {
        let kind = match &mut self.data {
            Data::Other => Kind::Other,
            Data::Thinking => Kind::Thinking,
            Data::Code => Kind::Code,
            Data::Text(measured, lines) => {
                lines.extend(measured.iter().map(Measured::line));
                Kind::Text(lines)
            }
            Data::CachedText(owned, lines) => {
                *lines = owned.lines();
                Kind::Text(lines)
            }
            Data::Table(height, rows) => Kind::Table {
                title_height: *height,
                rows,
            },
            Data::Details(height, children, body) => {
                body.extend(children.iter_mut().map(Block::item));
                Kind::Details {
                    title_height: *height,
                    body,
                }
            }
        };
        Item {
            start: self.start,
            end: self.end,
            frame: self.frame,
            kind,
        }
    }
}

fn compute(input: &[u8]) -> Option<Vec<u8>> {
    let mut r = Reader(input);
    let size = (r.scalar()?, r.scalar()?);
    let mut layout = r.items(0)?;
    let items: Vec<_> = layout.iter_mut().map(Block::item).collect();
    let groups = r.count(3)?;
    if groups > items.len() {
        return None;
    }
    let mut tracks = Vec::with_capacity(groups.max(1));
    for _ in 0..groups.max(1) {
        let (end, fixed) = if groups == 0 {
            (items.len(), false)
        } else {
            let end = r.number()?;
            let fixed = match r.word()? {
                0 => false,
                1 => true,
                _ => return None,
            };
            (end, fixed)
        };
        tracks.push((end, fixed, r.samples()?));
    }
    let segments: Vec<_> = tracks
        .iter()
        .map(|(end, fixed, samples)| Segment {
            end: *end,
            no_animate: *fixed,
            samples,
        })
        .collect();
    let streams = if groups == 0 {
        Streams::Main(&tracks[0].2)
    } else {
        Streams::Draft(&segments)
    };
    let n = r.count(1)?;
    if r.0.len() / 8 != n || !r.0.len().is_multiple_of(8) {
        return None;
    }
    let mut pieces = Vec::with_capacity(n);
    for _ in 0..n {
        let code = r.word()?;
        let top = usize::try_from(code >> 2).ok()?;
        if code != 0 && top >= items.len() {
            return None;
        }
        pieces.push(match code & 3 {
            0 if code == 0 => Piece::Unmapped,
            1 => Piece::Text(top),
            2 => Piece::Element(top),
            3 => Piece::Group(top),
            _ => return None,
        });
    }
    let decision = plan(&items, size, streams, &pieces).ok()?;
    let (delay, bounds) = match &decision {
        Decision::Show(p) => (p.delay, &p.bounds),
        Decision::Refresh { delay, bounds } => (*delay, bounds),
    };
    let mut out = Vec::with_capacity(32 + n * 8);
    for value in [
        delay.unwrap_or_default(),
        bounds.width,
        bounds.height,
        bounds.items_max_y,
    ] {
        out.extend_from_slice(&value.to_le_bytes());
    }
    let Decision::Show(result) = decision else {
        return Some(out);
    };
    let mut kept = result.kept.into_iter().peekable();
    let mut animations = result.animations.into_iter().peekable();
    for piece in 0..n {
        if kept.next_if_eq(&piece).is_none() {
            out.extend_from_slice(&u64::MAX.to_le_bytes());
        } else if let Some(a) = animations.next_if(|a| a.piece == piece) {
            out.extend_from_slice(&(a.frames.len() as u64).to_le_bytes());
            for frame in a.frames {
                out.extend_from_slice(&frame.time.to_le_bytes());
                out.extend_from_slice(&(frame.count as u64).to_le_bytes());
            }
        } else {
            out.extend_from_slice(&0u64.to_le_bytes());
        }
    }
    Some(out)
}

pub fn reveal(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| compute(input))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn bytes(words: &[u64]) -> Vec<u8> {
        words.iter().flat_map(|x| x.to_le_bytes()).collect()
    }

    fn paragraph() -> Vec<u64> {
        let w = 10f64.to_bits();
        let h = 20f64.to_bits();
        vec![
            w,
            h,
            1,
            0,
            10,
            0,
            0,
            w,
            h,
            3,
            1,
            0,
            h,
            w,
            0,
            10,
            w,
            0,
            2,
            0,
            3,
            0.5f64.to_bits(),
            10,
            2,
            1,
            0,
        ]
    }

    #[test]
    fn one_animated_paragraph_and_an_anchor() {
        let half = 0.5f64.to_bits();
        let input = bytes(&paragraph());
        let expected = bytes(&[
            half,
            3f64.to_bits(),
            20f64.to_bits(),
            20f64.to_bits(),
            2,
            0,
            3,
            half,
            i32::MAX as u64,
            0,
        ]);
        assert_eq!(compute(&input), Some(expected));
        for n in 0..input.len() {
            assert!(compute(&input[..n]).is_none());
        }
        let mut extra = input;
        extra.push(0);
        assert!(compute(&extra).is_none());
    }

    #[test]
    fn refresh_carries_the_first_size_and_unpadded_bottom() {
        let mut words = paragraph();
        words[1] = 27f64.to_bits();
        let group = words.len() - 2;
        words[group] = 3;
        assert_eq!(
            compute(&bytes(&words)),
            Some(bytes(&[
                0.5f64.to_bits(),
                3f64.to_bits(),
                27f64.to_bits(),
                20f64.to_bits()
            ]))
        );
    }

    #[test]
    fn bad_numbers_and_lengths_are_rejected() {
        for index in 0..paragraph().len() {
            let mut input = paragraph();
            input[index] = u64::MAX;
            assert!(compute(&bytes(&input)).is_none(), "{index}");
        }
    }

    #[test]
    fn a_fixed_draft_group_waits_behind_the_changing_one() {
        let w = 10f64.to_bits();
        let time = 0.25f64.to_bits();
        let input = bytes(&[
            w,
            20f64.to_bits(),
            2,
            0,
            10,
            0,
            0,
            w,
            w,
            3,
            1,
            0,
            w,
            w,
            1,
            2,
            5f64.to_bits(),
            0,
            5f64.to_bits(),
            5f64.to_bits(),
            10,
            20,
            0,
            w,
            w,
            w,
            0,
            2,
            1,
            0,
            2,
            0,
            5,
            time,
            10,
            2,
            1,
            1,
            0,
            10,
            2,
            1,
            7,
        ]);
        assert_eq!(
            compute(&input),
            Some(bytes(&[
                time,
                5f64.to_bits(),
                w,
                w,
                2,
                0,
                1,
                time,
                i32::MAX as u64,
                u64::MAX
            ]))
        );
    }

    #[test]
    fn cached_text_handle_matches_inline_measured_lines() {
        let w = 10f64.to_bits();
        let h = 20f64.to_bits();
        let half = 0.5f64.to_bits();
        let text_words: Vec<u64> = vec![1, 0, h, w, (-1i64 - 10) as u64, w];
        let text_raw: Vec<u8> = text_words.iter().flat_map(|x| x.to_ne_bytes()).collect();
        let open_text = format!("{:?}", crate::text_reveal::open(0, &text_raw));
        let handle_id: u64 = open_text
            .split(['{', ':', ','])
            .nth(2)
            .unwrap()
            .trim()
            .parse()
            .unwrap();
        let cached_input = bytes(&[
            w, h, 1, 0, 10, 0, 0, w, h, 6, handle_id, 0, 2, 0, 3, half, 10, 2, 1, 0,
        ]);
        assert_eq!(compute(&cached_input), compute(&bytes(&paragraph())));
        let bad_input = bytes(&[
            w,
            h,
            1,
            0,
            10,
            0,
            0,
            w,
            h,
            6,
            u64::MAX,
            0,
            2,
            0,
            3,
            half,
            10,
            2,
            1,
            0,
        ]);
        assert!(compute(&bad_input).is_none());
    }
}
