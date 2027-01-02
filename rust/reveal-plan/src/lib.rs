#![forbid(unsafe_code)]

pub mod costs;
mod geometry;
use geometry::{State, valid};
use telegram_text_reveal::{Line, Reveal, reveal};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Refusal {
    InvalidLayout,
    InvalidSegments,
    InvalidSamples,
    NoSamples,
    Capacity,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Sample {
    pub time: f64,
    pub count: usize,
}

pub struct Segment<'a> {
    pub end: usize,
    pub no_animate: bool,
    pub samples: &'a [Sample],
}

pub enum Streams<'a> {
    Main(&'a [Sample]),
    Draft(&'a [Segment<'a>]),
}

#[derive(Clone, Copy, Debug)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

pub struct Row {
    pub start: usize,
    pub bottom: f64,
}

pub enum Kind<'a> {
    Text(&'a [Line<'a>]),
    Thinking,
    Code,
    Other,
    Table { title_height: f64, rows: &'a [Row] },
    Details { title_height: f64, body: &'a [Item<'a>] },
}

pub struct Item<'a> {
    pub start: usize,
    pub end: usize,
    pub frame: Rect,
    pub kind: Kind<'a>,
}

#[derive(Clone, Copy)]
pub enum Piece {
    Text(usize),
    Element(usize),
    Group(usize),
    Unmapped,
}

#[derive(Debug, PartialEq)]
pub struct Animation {
    pub piece: usize,
    pub frames: Vec<Sample>,
}

#[derive(Debug, PartialEq)]
pub struct Bounds {
    pub width: f64,
    pub height: f64,
    pub items_max_y: f64,
}

#[derive(Debug, PartialEq)]
pub struct Plan {
    pub bounds: Bounds,
    pub kept: Vec<usize>,
    pub animations: Vec<Animation>,
    pub delay: Option<f64>,
}

#[derive(Debug, PartialEq)]
pub enum Decision {
    Show(Plan),
    Refresh { delay: Option<f64>, bounds: Bounds },
}

#[derive(Clone)]
struct Track<'a> {
    end: usize,
    start: usize,
    cost: usize,
    samples: &'a [Sample],
    no_animate: bool,
}

impl Track<'_> {
    fn paragraph(&self, item: &Item<'_>, times: &[f64]) -> Vec<Reveal> {
        let Kind::Text(lines) = item.kind else { return Vec::new() };
        if self.no_animate || lines.len() < 2 || !(2..=256).contains(&times.len()) {
            return Vec::new();
        }
        let mut track = self.clone();
        let mut budgets = Vec::with_capacity(times.len());
        for &time in times {
            let count = track.advance(time);
            let cursor = track.start + count.min(track.cost);
            if cursor >= item.end {
                break;
            }
            budgets.push(cursor.saturating_sub(item.start) as i64);
        }
        if budgets.len() < 2 || budgets.last() == Some(&0) || !budgets.is_sorted() {
            return Vec::new();
        }
        reveal(lines, &budgets)
    }

    fn advance(&mut self, time: f64) -> usize {
        while self.samples.len() > 1 && self.samples[1].time <= time {
            self.samples = &self.samples[1..];
        }
        self.samples.first().map_or(0, |s| s.count)
    }
}

#[derive(Default)]
struct History {
    first_hidden: bool,
    ever_hidden: bool,
    all_full: bool,
    frames: Vec<Sample>,
}

impl History {
    fn record(&mut self, first: bool, time: f64, state: State) {
        if first {
            self.first_hidden = state == State::Hidden;
            self.all_full = true;
        }
        if self.first_hidden {
            return;
        }
        self.ever_hidden |= state == State::Hidden;
        self.all_full &= state == State::Full;
        let count = match state {
            State::Full => i32::MAX as usize,
            State::Hidden => 0,
            State::Partial(count) => count,
        };
        if self.frames.last().is_none_or(|f| f.count != count) {
            self.frames.push(Sample { time, count });
        }
    }
}

pub fn plan(items: &[Item<'_>], size: (f64, f64), streams: Streams<'_>, pieces: &[Piece]) -> Result<Decision, Refusal> {
    if items.first().is_some_and(|item| item.start != 0)
        || !valid(items)
        || !size.0.is_finite()
        || !size.1.is_finite()
        || size.0 < 0.0
        || size.1 < 0.0
    {
        return Err(Refusal::InvalidLayout);
    }
    let total = items.last().map_or(0, |i| i.end);
    let mut tracks = Vec::new();
    match streams {
        Streams::Main(samples) => {
            tracks.push(Track { end: items.len(), start: 0, cost: i64::MAX as usize, samples, no_animate: false })
        }
        Streams::Draft(segments) => {
            let mut next = 0;
            for s in segments {
                if s.end <= next || s.end > items.len() {
                    return Err(Refusal::InvalidSegments);
                }
                let start = items[next].start;
                let end = items.get(s.end).map_or(total, |i| i.start);
                tracks.push(Track {
                    end: s.end,
                    start,
                    cost: end.checked_sub(start).ok_or(Refusal::InvalidSegments)?,
                    samples: s.samples,
                    no_animate: s.no_animate,
                });
                next = s.end;
            }
            if next != items.len() {
                return Err(Refusal::InvalidSegments);
            }
        }
    }
    let mut times = Vec::new();
    for t in &tracks {
        times.try_reserve(t.samples.len()).map_err(|_| Refusal::Capacity)?;
        if !t.samples.is_sorted_by(|a, b| a.time <= b.time) {
            return Err(Refusal::InvalidSamples);
        }
        for s in t.samples {
            if !s.time.is_finite() || s.time < 0.0 || s.count > i64::MAX as usize {
                return Err(Refusal::InvalidSamples);
            }
            times.push(s.time);
        }
    }
    times.sort_unstable_by(f64::total_cmp);
    if times.first().is_some_and(|t| t.is_sign_negative()) && times.iter().any(|t| t.to_bits() == 0) {
        return Err(Refusal::InvalidSamples);
    }
    times.dedup();
    let last = *times.last().ok_or(Refusal::NoSamples)?;
    let bottom = items.iter().map(|i| i.frame.bottom()).reduce(f64::max).unwrap_or_default();
    let pad = (size.1 - bottom).max(0.0);
    let mut fixed: Option<Rect> = None;
    let mut prefix = 0;
    let mut skip = 0;
    for t in &tracks {
        let least = t.samples.iter().map(|s| s.count).min().unwrap_or(0);
        let cursor = if t.no_animate { i64::MAX as usize } else { t.start + least.min(t.cost) };
        for item in &items[prefix..t.end] {
            if item.end > cursor || item.start == cursor || matches!(item.kind, Kind::Details { .. }) {
                break;
            }
            fixed = Some(fixed.map_or(item.frame, |r| r.union(item.frame)));
            prefix += 1;
        }
        if prefix < t.end || !t.no_animate && least < t.cost {
            break;
        }
        skip += 1;
    }
    let tracks = &mut tracks[skip..];
    let mut history = Vec::new();
    history.try_reserve_exact(items.len() - prefix).map_err(|_| Refusal::Capacity)?;
    history.resize_with(items.len() - prefix, History::default);
    let mut paragraphs = Vec::new();
    paragraphs.try_reserve_exact(items.len() - prefix).map_err(|_| Refusal::Capacity)?;
    for t in tracks.iter() {
        let rest = &items[prefix + paragraphs.len()..t.end];
        paragraphs.extend(rest.iter().map(|item| t.paragraph(item, &times)));
    }
    let mut first_size = None;
    let mut first_bottom = 0.0;
    let mut delay = None;
    for (index, time) in times.into_iter().enumerate() {
        let mut waiting = false;
        let mut start = prefix;
        let mut bounds = fixed;
        for t in tracks.iter_mut() {
            let count = t.advance(time);
            let cursor = if t.no_animate {
                (!waiting).then_some(i64::MAX as usize)
            } else {
                waiting |= count < t.cost;
                Some(t.start + count.min(t.cost))
            };
            for i in start..t.end {
                let prepared = paragraphs[i - prefix].get(index);
                let (state, rect) = cursor.map_or((State::Hidden, None), |c| items[i].at(c, total, prepared));
                history[i - prefix].record(index == 0, time, state);
                if let Some(r) = rect {
                    bounds = Some(bounds.map_or(r, |b| b.union(r)));
                }
            }
            start = t.end;
        }
        let current = match bounds {
            Some(r) if r.bottom() > 0.0 => (size.0.min(r.right().max(0.0)), r.bottom() + pad),
            _ => (0.0, 0.0),
        };
        if index == 0 {
            first_bottom = bounds.map_or(0.0, |r| r.bottom().max(0.0));
        }
        if current != *first_size.get_or_insert(current) {
            delay.get_or_insert(time);
        }
    }
    let (width, height) = first_size.ok_or(Refusal::NoSamples)?;
    let bounds = Bounds { width, height, items_max_y: first_bottom };
    let mut result = Plan {
        bounds,
        kept: Vec::new(),
        animations: Vec::new(),
        delay: delay.or_else(|| (last > 0.0).then_some(last)),
    };
    for (index, piece) in pieces.iter().enumerate() {
        if let Piece::Text(i) | Piece::Element(i) | Piece::Group(i) = *piece
            && let Some(h) = i.checked_sub(prefix).and_then(|j| history.get_mut(j))
        {
            if h.first_hidden {
                continue;
            }
            if !h.all_full {
                if !matches!(items[i].kind, Kind::Text(_) | Kind::Thinking) {
                    return Ok(Decision::Refresh { delay: result.delay, bounds: result.bounds });
                }
                match piece {
                    Piece::Text(_) if !h.frames.is_empty() => {
                        result.animations.push(Animation { piece: index, frames: std::mem::take(&mut h.frames) })
                    }
                    Piece::Element(_) if !h.ever_hidden => (),
                    _ => return Ok(Decision::Refresh { delay: result.delay, bounds: result.bounds }),
                }
            }
        }
        result.kept.push(index);
    }
    Ok(Decision::Show(result))
}
