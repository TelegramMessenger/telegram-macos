use crate::text_reveal::OwnedLines;
use loom_bridge::{LoomBridgeAnswer, bytes, find};
use std::sync::Arc;
use telegram_reveal_plan::{
    Decision, Item, Kind, Piece, Rect, Row, Sample, Segment, Streams, plan,
};
use telegram_reveal_plan::costs::{self, ContentKind, Group, Key};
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

    fn frame(&mut self) -> Option<Rect> {
        Some(Rect { x: self.scalar()?, y: self.scalar()?, width: self.scalar()?, height: self.scalar()? })
    }

    fn lines(&mut self) -> Option<Vec<Measured>> {
        (0..self.count(5)?).map(|_| self.line()).collect()
    }

    fn items<'a>(&mut self, depth: usize) -> Option<Vec<Block<'a>>> {
        let n = self.count(7)?;
        self.read_items(depth, n)
    }

    fn read_items<'a>(&mut self, depth: usize, n: usize) -> Option<Vec<Block<'a>>> {
        if depth > 64 {
            return None;
        }
        let mut items = Vec::with_capacity(n);
        for _ in 0..n {
            let start = self.number()?;
            let end = self.number()?;
            let frame = self.frame()?;
            let data = match self.word()? {
                0 => Data::Other,
                1 => Data::Thinking,
                2 => Data::Code,
                3 => Data::Text(self.lines()?, Vec::new()),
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

const MEASURED: u64 = 0xfff8_0000_0000_0001;
const PREPARE: u64 = 0xfff8_0000_0000_0002;
const RESUME: u64 = 0xfff8_0000_0000_0003;

struct Layout<'a> {
    source: Vec<(Rect, Source<'a>)>,
    items: Vec<costs::Measured<'a>>,
}

enum Source<'a> {
    Other,
    Thinking,
    Text(bool, Vec<Measured>, Vec<Line<'a>>),
    Cached(u64, Arc<OwnedLines>, Vec<Line<'a>>),
    Details(f64, Vec<Measured>, Vec<Line<'a>>, Layout<'a>),
    Table(f64, Layout<'a>, Vec<(Rect, Layout<'a>)>, Vec<costs::Cell<'a>>),
}

impl<'a> Layout<'a> {
    fn read(r: &mut Reader<'_>, depth: usize) -> Option<Self> {
        let n = r.count(5)?;
        if depth > 16 && n != 0 {
            return None;
        }
        let mut source = Vec::new();
        for _ in 0..n {
            let frame = r.frame()?;
            let content = match r.word()? {
                0 => Source::Other,
                1 => Source::Thinking,
                tag @ (2 | 3) => Source::Text(tag == 2, r.lines()?, Vec::new()),
                4 => {
                    let height = r.scalar()?;
                    let title = Self::read(r, depth + 1)?;
                    let cells = (0..r.count(5)?)
                        .map(|_| Some((r.frame()?, Self::read(r, depth + 1)?)))
                        .collect::<Option<_>>()?;
                    Source::Table(height, title, cells, Vec::new())
                }
                5 => Source::Details(r.scalar()?, r.lines()?, Vec::new(), Self::read(r, depth + 1)?),
                6 => {
                    let id = r.word()?;
                    Source::Cached(id, find::<OwnedLines>(id)?, Vec::new())
                }
                _ => return None,
            };
            source.push((frame, content));
        }
        Some(Self { source, items: Vec::new() })
    }

    fn handles(&self, out: &mut Vec<u64>) -> Option<()> {
        for (_, source) in &self.source {
            match source {
                Source::Cached(id, ..) => out.push(*id),
                Source::Details(_, _, _, child) => child.handles(out)?,
                Source::Text(false, ..) => return None,
                _ => {}
            }
        }
        Some(())
    }

    fn measurements(&'a mut self) -> &'a [costs::Measured<'a>] {
        for (frame, source) in &mut self.source {
            let content = match source {
                Source::Other => ContentKind::Other,
                Source::Thinking => ContentKind::Thinking,
                Source::Text(code, input, lines) => {
                    lines.extend(input.iter().map(Measured::line));
                    if *code { ContentKind::Code(lines) } else { ContentKind::Text(lines) }
                }
                Source::Cached(_, owned, lines) => {
                    *lines = owned.lines();
                    ContentKind::Text(lines)
                }
                Source::Details(bottom, input, title, body) => {
                    title.extend(input.iter().map(Measured::line));
                    ContentKind::Details { title, title_bottom: *bottom, expanded_body: body.measurements() }
                }
                Source::Table(height, title, input, cells) => {
                    cells.extend(input.iter_mut().map(|(frame, body)| costs::Cell {
                        frame: *frame, content: body.measurements(),
                    }));
                    ContentKind::Table { title: title.measurements(), title_height: *height, cells }
                }
            };
            self.items.push(costs::Measured { frame: *frame, content });
        }
        &self.items
    }
}

fn frame_prefix(items: &[Item<'_>], handles: &mut impl Iterator<Item = u64>, out: &mut Vec<u8>) -> Option<()> {
    out.extend_from_slice(&(items.len() as u64).to_le_bytes());
    for item in items {
        let f = item.frame;
        let mut push = |value: u64| out.extend_from_slice(&value.to_le_bytes());
        push(item.start as u64);
        push(item.end as u64);
        for value in [f.x, f.y, f.width, f.height] {
            push(value.to_bits());
        }
        match &item.kind {
            Kind::Other => push(0),
            Kind::Thinking => push(1),
            Kind::Code => push(2),
            Kind::Text(_) => {
                push(6);
                push(handles.next()?);
            }
            Kind::Table { title_height, rows } => {
                push(4);
                push(title_height.to_bits());
                push(rows.len() as u64);
                for row in *rows {
                    push(row.start as u64);
                    push(row.bottom.to_bits());
                }
            }
            Kind::Details { title_height, body } => {
                push(5);
                push(title_height.to_bits());
                frame_prefix(body, handles, out)?;
            }
        }
    }
    Some(())
}

fn measured_message(mut r: Reader<'_>, prepare: bool, resume: bool) -> Option<Vec<u8>> {
    let size = (r.scalar()?, r.scalar()?);
    if size.0 < 0. || size.1 < 0. {
        return None;
    }
    let mut prefix = Vec::new();
    let mut geometry = Vec::new();
    if resume {
        let keep = r.count(4)?;
        let bytes = r.count(1)?.checked_mul(8)?;
        let mut previous = Reader(r.0.get(..bytes)?);
        r.0 = r.0.get(bytes..)?;
        previous.scalar()?;
        previous.scalar()?;
        if previous.count(7)? < keep {
            return None;
        }
        let mut cursor = 0;
        for _ in 0..keep {
            let raw = previous.0;
            let item = previous.read_items(0, 1)?.pop()?;
            let frame = r.frame()?;
            if item.start != cursor || item.end < cursor {
                return None;
            }
            cursor = item.end;
            prefix.push((frame, cursor));
            geometry.extend_from_slice(raw.get(..16)?);
            for v in [frame.x, frame.y, frame.width, frame.height] {
                geometry.extend_from_slice(&v.to_le_bytes());
            }
            geometry.extend_from_slice(raw.get(48..raw.len() - previous.0.len())?);
        }
    }
    let mut blocks = (0..r.count(1)?).map(|_| Layout::read(&mut r, 0)).collect::<Option<Vec<_>>>()?;
    let mut handles = Vec::new();
    if prepare {
        for block in &blocks {
            block.handles(&mut handles)?;
        }
    }
    let sources: Vec<_> = blocks.iter_mut().map(Layout::measurements).collect();
    let mut groups = Vec::new();
    for _ in 0..r.count(4)? {
        let id = r.word()?;
        let from = r.word()? as i64;
        let to = r.word()? as i64;
        let fixed = match r.word()? { 0 => false, 1 => true, _ => return None };
        groups.push(((id != 0).then(|| id.to_string()), from..to, fixed));
    }
    let groups: Vec<_> = groups.iter().map(|(id, blocks, fixed)| Group {
        id: id.as_deref(), blocks: blocks.clone(), no_animate: *fixed,
    }).collect();
    let mut prepared = costs::prepare_after(&prefix, &sources, &groups).ok()?;
    let observations = r.count(1)?;
    if observations != 0 && observations != prepared.drafts.len().max(1) {
        return None;
    }
    let samples = (0..observations).map(|_| r.samples()).collect::<Option<Vec<_>>>()?;
    let mut out = Vec::new();
    out.extend_from_slice(&(prepared.total as u64).to_le_bytes());
    out.extend_from_slice(&(prepared.drafts.len() as u64).to_le_bytes());
    for draft in &prepared.drafts {
        let (kind, token, occurrence) = match draft.key {
            Key::Named(id, n) => (1, id.parse::<u64>().ok()?, n),
            Key::Anonymous(n) => (2, 0, n),
            Key::Ungrouped(n) => (3, 0, n),
        };
        for value in [kind, token, occurrence as u64, draft.items.start as u64, draft.items.end as u64,
            draft.counts.start as u64, draft.counts.end as u64, u64::from(draft.no_animate)] {
            out.extend_from_slice(&value.to_le_bytes());
        }
    }
    if prepare {
        if observations != 0 || r.number()? != 0 || !r.0.is_empty() {
            return None;
        }
        out.extend_from_slice(&size.0.to_le_bytes());
        out.extend_from_slice(&size.1.to_le_bytes());
        let count = prepared.entries.len();
        let items: Vec<_> = prepared.entries[prefix.len()..].iter_mut().map(costs::Entry::item).collect();
        let mut ids = handles.into_iter();
        let offset = out.len();
        frame_prefix(&items, &mut ids, &mut out)?;
        if !prefix.is_empty() {
            out[offset..offset + 8].copy_from_slice(&(count as u64).to_le_bytes());
            out.splice(offset + 8..offset + 8, geometry);
        }
        return ids.next().is_none().then_some(out);
    }
    if observations == 0 {
        return (r.number()? == 0 && r.0.is_empty()).then_some(out);
    }
    let segments: Vec<_> = prepared.drafts.iter().zip(&samples).map(|(draft, s)| draft.segment(s)).collect();
    let streams = if segments.is_empty() { Streams::Main(&samples[0]) } else { Streams::Draft(&segments) };
    let items: Vec<_> = prepared.entries.iter_mut().map(costs::Entry::item).collect();
    finish(r, size, &items, streams, out)
}

fn compute(input: &[u8]) -> Option<Vec<u8>> {
    if let Some(rest) = input.strip_prefix(&MEASURED.to_le_bytes()) {
        return measured_message(Reader(rest), false, false);
    }
    if let Some(rest) = input.strip_prefix(&PREPARE.to_le_bytes()) {
        return measured_message(Reader(rest), true, false);
    }
    if let Some(rest) = input.strip_prefix(&RESUME.to_le_bytes()) {
        return measured_message(Reader(rest), true, true);
    }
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
    finish(r, size, &items, streams, Vec::new())
}

fn finish(mut r: Reader<'_>, size: (f64, f64), items: &[Item<'_>], streams: Streams<'_>, mut out: Vec<u8>) -> Option<Vec<u8>> {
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
    let decision = plan(items, size, streams, &pieces).ok()?;
    let (delay, bounds) = match &decision {
        Decision::Show(p) => (p.delay, &p.bounds),
        Decision::Refresh { delay, bounds } => (*delay, bounds),
    };
    out.reserve(32 + n * 8);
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
    fn measured_message_uses_the_same_frame_and_piece_answer_as_swift_costs() {
        let old = paragraph();
        let mut words = vec![MEASURED, old[0], old[1], 1, 1];
        words.extend_from_slice(&old[5..17]);
        words.extend_from_slice(&[0, 1]);
        words.extend_from_slice(&old[18..]);
        let input = bytes(&words);
        let answer = compute(&input).unwrap();
        assert_eq!(&answer[..16], bytes(&[10, 0]));
        assert_eq!(&answer[16..], compute(&bytes(&old)).unwrap());
        for end in 0..input.len() {
            assert!(compute(&input[..end]).is_none());
        }
        words[9] = 4;
        assert!(compute(&bytes(&words)).is_none());
    }

    #[test]
    fn measured_details_include_their_title_and_each_table_cell_width() {
        let w = 10f64.to_bits();
        let h = 20f64.to_bits();
        let mut words = vec![MEASURED, w, h, 1, 1, 0, 0, w, h, 5, h, 1, 0, h, w, 0, 1, w,
            1, 0, h, w, h, 4, 0, 0, 2, 0, 0, w, h, 0, w, 0, w, h, 1, 0, 0, w, h, 1, 0, 0, 0];
        let header = bytes(&[30, 0]);
        assert_eq!(compute(&bytes(&words)), Some(header.clone()));
        words.truncate(words.len() - 2);
        words.extend_from_slice(&[1, 1, 0, 30, 0]);
        assert!(compute(&bytes(&words)).unwrap().starts_with(&header));
        words[1] = (-1f64).to_bits();
        assert!(compute(&bytes(&words)).is_none());
    }

    #[test]
    fn prepared_prefix_retains_nested_bounds_and_row_costs_between_frames() {
        let w = 10f64.to_bits();
        let h = 20f64.to_bits();
        let mut input = vec![PREPARE, w, h, 1, 1, 0, 0, w, h, 5, h, 1, 0, h, w, 0, 1, w,
            1, 0, h, w, h, 4, 0, 0, 2, 0, 0, w, h, 0, w, 0, w, h, 1, 0, 0, w, h, 1, 0, 0, 0];
        let prepared = compute(&bytes(&input)).unwrap();
        assert_eq!(prepared[..16], bytes(&[30, 0]));
        input[0] = MEASURED;
        input.truncate(input.len() - 2);
        for count in [0, 8, 11, 20, 30] {
            let mut measured = input.clone();
            measured.extend([1, 1, 0, count, 0]);
            let mut frame = prepared[16..].to_vec();
            frame.extend(bytes(&[0, 1, 0, count, 0]));
            assert_eq!(compute(&frame).unwrap(), compute(&bytes(&measured)).unwrap()[16..]);
        }
    }

    #[test]
    fn resumed_details_and_table_keep_costs_but_use_current_frames_and_groups() {
        let w = 10f64.to_bits();
        let h = 20f64.to_bits();
        let mut original = vec![PREPARE, w, h, 1, 1, 0, 0, w, h, 5, h, 1, 0, h, w, 0, 1, w,
            1, 0, h, w, h, 4, 0, 0, 2, 0, 0, w, h, 0, w, 0, w, h, 1, 0, 0, w, h, 1, 0, 0, 0];
        let previous = compute(&bytes(&original)).unwrap();
        let suffix = [1, 0, h, w, h, 0, 1, 51, 0, 1, 0, 0, 0];
        original.truncate(original.len() - 3);
        original[3] = 2;
        original[5] = h;
        original.extend(suffix);
        let mut resumed = bytes(&[RESUME, w, h, 1, (previous.len() / 8 - 2) as u64]);
        resumed.extend(&previous[16..]);
        resumed.extend(bytes(&[h, 0, w, h, 1]));
        resumed.extend(bytes(&suffix));
        let expected = compute(&bytes(&original)).unwrap();
        assert_eq!(compute(&resumed).unwrap(), expected);
        for cut in 0..resumed.len() {
            assert!(compute(&resumed[..cut]).is_none());
        }
        resumed[24] = 2;
        assert!(compute(&resumed).is_none());
    }

    #[test]
    fn measured_drafts_follow_source_blocks_not_drawing_pieces() {
        let w = 10f64.to_bits();
        let h = 20f64.to_bits();
        let mut words = vec![MEASURED, w, h, 4, 0, 2, 0, 0, w, h, 1, 0, 0, w, h, 0,
            1, 0, h, w, h, 0, 1, 0, h, w, h, 0,
            2, 17, 0, 2, 0, 17, 3, 4, 1, 0, 0];
        let answer = compute(&bytes(&words)).unwrap();
        let header = bytes(&[30, 3, 1, 17, 0, 0, 2, 0, 10, 0, 3, 0, 0, 2, 3, 10, 20, 0,
            1, 17, 1, 3, 4, 20, 30, 1]);
        assert_eq!(answer, header);
        words.truncate(words.len() - 2);
        words.extend_from_slice(&[3, 1, 0, 10, 1, 0, 5, 0, 0]);
        assert!(compute(&bytes(&words)).unwrap().starts_with(&header));
        let n = words.len();
        words[n - 9] = 2;
        assert!(compute(&bytes(&words)).is_none());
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
        let request = bytes(&[PREPARE, w, h, 1, 1, 0, 0, w, h, 6, handle_id, 0, 0, 0]);
        let prepared = compute(&request).unwrap();
        assert_eq!(prepared[..16], bytes(&[10, 0]));
        assert_eq!(prepared[16..], cached_input[..88]);
        let mut frame = prepared[16..].to_vec();
        frame.extend_from_slice(&cached_input[88..]);
        assert_eq!(compute(&frame), compute(&cached_input));
        for n in 0..request.len() {
            assert!(compute(&request[..n]).is_none());
        }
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
