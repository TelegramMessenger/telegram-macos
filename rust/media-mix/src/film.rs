use crate::Transform;
use std::ops::Range;

pub const SECOND: i64 = 705_600_000;
const LATEST: i64 = 100_000_000 * SECOND;
const NEAR: i64 = SECOND / 600;
const GRID: f32 = 90_000.0;
const USUAL_STEP: i64 = 3000;
pub const UPRIGHT: Transform = Transform { matrix: [1.0, 0.0, 0.0, 1.0], translation: [0.0, 0.0] };

pub fn ticks(value: i64, scale: i32) -> Option<i64> {
    let scale = i64::from(scale);
    if value < 0 || scale <= 0 {
        return None;
    }
    let part = (value % scale * SECOND + scale / 2) / scale;
    let whole = (value / scale).checked_mul(SECOND).and_then(|whole| whole.checked_add(part));
    Some(whole.unwrap_or(LATEST).min(LATEST))
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Shot {
    pub size: [f64; 2],
    pub rate: f64,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct Tone {
    pub stream: usize,
    pub rate: u32,
    pub channels: usize,
}

#[derive(Clone, PartialEq, Eq, Debug)]
pub struct Segment<Part> {
    pub file: usize,
    pub part: Part,
    pub source: i64,
    pub span: Range<i64>,
}

#[derive(Clone)]
pub struct Timeline<Part> {
    pub id: i32,
    pub transform: Transform,
    pub segments: Vec<Segment<Part>>,
    pub span: Range<i64>,
}

pub struct Picture {
    pub span: Range<i64>,
    pub transform: Transform,
    pub shot: Shot,
}

pub struct Sound {
    pub span: Range<i64>,
    pub rate: u32,
    pub channels: usize,
}

#[derive(Clone, Copy)]
pub enum Source {
    Picture,
    Sound(usize),
}

#[derive(Clone)]
pub enum Cut {
    Whole,
    Track(Range<i64>),
    Film(Range<i64>),
}

pub struct Edit<'a> {
    pub film: &'a Film,
    pub source: Source,
    pub cut: Cut,
    pub at: i64,
    pub track: Option<i32>,
    pub keeps_transform: bool,
}

#[derive(Default)]
pub struct Film {
    pub pictures: Vec<Timeline<Shot>>,
    pub sounds: Vec<Timeline<Tone>>,
    pub length: i64,
    pub files: usize,
    pub cuts: Vec<i64>,
    pub last: i32,
}

impl Edit<'_> {
    fn wanted(&self, track: &Range<i64>) -> Range<i64> {
        match &self.cut {
            Cut::Whole => track.clone(),
            Cut::Track(range) => range.clone(),
            Cut::Film(range) => common(&(0..self.film.length), range),
        }
    }
}

fn common(a: &Range<i64>, b: &Range<i64>) -> Range<i64> {
    let start = a.start.max(b.start);
    start..a.end.min(b.end).max(start)
}

impl<Part: Copy> Segment<Part> {
    fn within(&self, range: &Range<i64>, shift: i64) -> Option<Self> {
        let span = common(&self.span, range);
        (!span.is_empty()).then(|| Self {
            source: self.source + (span.start - self.span.start),
            span: span.start.saturating_add(shift)..span.end.saturating_add(shift),
            ..self.clone()
        })
    }
}

impl<Part: Copy> Timeline<Part> {
    pub fn empty(id: i32) -> Self {
        Self { id, transform: UPRIGHT, segments: Vec::new(), span: 0..0 }
    }

    fn whole(id: i32, part: Part, span: Range<i64>) -> Self {
        let segment = Segment { file: 0, part, source: span.start, span: span.clone() };
        Self { segments: vec![segment], span, ..Self::empty(id) }
    }

    fn open(tracks: &mut Vec<Self>, wanted: Option<i32>, free: Option<i32>) -> Option<&mut Self> {
        let index = match tracks.iter().position(|track| Some(track.id) == wanted) {
            Some(index) => index,
            None => {
                tracks.push(Self::empty(free?));
                tracks.len() - 1
            }
        };
        tracks.get_mut(index)
    }

    fn insert(&mut self, clip: &Range<i64>, source: &Self, start: i64, files: usize) {
        let end = self.span.end.max(start);
        let length = clip.end - clip.start;
        let added = source.segments.iter().filter_map(|segment| {
            let segment = segment.within(clip, start - clip.start)?;
            Some(Segment { file: segment.file + files, ..segment })
        });
        let before = self.segments.iter().filter_map(|segment| segment.within(&(0..start), 0));
        let after = self.segments.iter().filter_map(|segment| segment.within(&(start..end), length));
        let mut segments = Vec::with_capacity(self.segments.len() + source.segments.len() + 1);
        segments.extend(before.chain(added).chain(after));
        self.segments = segments;
        self.span = 0..end.saturating_add(length);
    }
}

impl Timeline<Shot> {
    pub fn size(&self) -> [f64; 2] {
        self.segments.first().map_or([0.0; 2], |segment| segment.part.size)
    }

    pub fn rate(&self) -> f64 {
        let (frames, length) = self.segments.iter().fold((0.0, 0.0), |(frames, length), segment| {
            let seconds = (segment.span.end - segment.span.start) as f64 / SECOND as f64;
            (frames + segment.part.rate * seconds, length + seconds)
        });
        if length > 0.0 { frames / length } else { 0.0 }
    }

    pub fn oriented_size(&self) -> [f64; 2] {
        upright(self.transform, self.size()).1
    }

    pub fn orientation(&self, size: [f64; 2]) -> Transform {
        upright(self.transform, size).0
    }

    pub fn step(&self) -> i64 {
        let length = GRID / self.rate() as f32;
        if (1.0..=GRID * 3600.0).contains(&length) { length as i64 } else { USUAL_STEP }
    }
}

fn upright(transform: Transform, [width, height]: [f64; 2]) -> (Transform, [f64; 2]) {
    let [a, b, c, d] = transform.matrix;
    let edges = |x: f64, y: f64| {
        let low = |edge: f64| if edge < 0.0 { edge } else { 0.0 };
        let high = |edge: f64| if edge >= 0.0 { edge } else { 0.0 };
        (low(x) + low(y), high(x) + high(y))
    };
    let (left, right) = edges(a * width, c * height);
    let (top, bottom) = edges(b * width, d * height);
    let size = [right - left, bottom - top];
    let translation = [c * height - left, size[1] + top - d * height];
    (Transform { matrix: [a, -b, -c, d], translation }, size)
}

impl Film {
    pub fn of_file(duration: i64, picture: Option<Picture>, sounds: Vec<Sound>) -> Self {
        let picture =
            picture.map(|Picture { span, transform, shot }| Timeline { transform, ..Timeline::whole(1, shot, span) });
        let first = if picture.is_some() { 2 } else { 1 };
        let sounds = (first..).zip(sounds).enumerate().map(|(stream, (id, Sound { span, rate, channels }))| {
            Timeline::whole(id, Tone { stream, rate, channels }, span)
        });
        let mut film =
            Self { pictures: picture.into_iter().collect(), sounds: sounds.collect(), files: 1, ..Self::default() };
        film.length = film.end().max(duration);
        film.last = (film.pictures.len() + film.sounds.len()) as i32;
        film
    }

    pub fn sound_end(&self) -> i64 {
        self.sounds.iter().map(|track| track.span.end).max().unwrap_or(0)
    }

    fn end(&self) -> i64 {
        self.pictures.iter().map(|track| track.span.end).max().unwrap_or(0).max(self.sound_end())
    }

    fn snapped(&self, time: i64) -> i64 {
        let time = time.max(0);
        let distance = |cut: &i64| (cut - time).abs();
        let cuts = [0].into_iter().chain(self.cuts.iter().copied());
        cuts.min_by_key(distance).filter(|cut| distance(cut) <= NEAR).unwrap_or(time)
    }

    fn free_id(&self, wanted: Option<i32>) -> Option<i32> {
        let mut used = self.pictures.iter().map(|track| track.id).chain(self.sounds.iter().map(|track| track.id));
        match wanted {
            Some(id) if id > 0 && !used.any(|used| used == id) => Some(id),
            _ => self.last.checked_add(1),
        }
    }

    pub fn insert(&mut self, edit: &Edit) -> Option<(i32, Range<i64>)> {
        let free = self.free_id(edit.track);
        let start = self.snapped(edit.at);
        let (id, clip) = match edit.source {
            Source::Picture => {
                let source = edit.film.pictures.first()?;
                let wanted = edit.wanted(&source.span);
                let shown = common(&source.span, &wanted);
                if shown.is_empty() {
                    return None;
                }
                let clip = if matches!(edit.cut, Cut::Film(_)) { wanted } else { shown };
                let track = Timeline::open(&mut self.pictures, edit.track, free)?;
                track.insert(&clip, source, start, self.files);
                if edit.keeps_transform {
                    track.transform = source.transform;
                }
                self.cuts.extend([start, start.saturating_add(clip.end - clip.start)]);
                (track.id, clip)
            }
            Source::Sound(index) => {
                let source = edit.film.sounds.get(index)?;
                let wanted = edit.wanted(&source.span);
                let clip = common(&source.span, &wanted);
                if clip.is_empty() {
                    return None;
                }
                let track = Timeline::open(&mut self.sounds, edit.track, free)?;
                track.insert(&clip, source, start.saturating_add(clip.start - wanted.start), self.files);
                (track.id, clip)
            }
        };
        self.last = self.last.max(id);
        self.files += edit.film.files;
        self.length = self.end();
        Some((id, clip))
    }

    pub fn keep_used_files(&mut self) -> Option<Vec<usize>> {
        let mut used = Vec::new();
        let mut places = vec![None; self.files];
        let pictures = self.pictures.iter_mut().flat_map(|track| &mut track.segments).map(|segment| &mut segment.file);
        let sounds = self.sounds.iter_mut().flat_map(|track| &mut track.segments).map(|segment| &mut segment.file);
        for file in pictures.chain(sounds) {
            *file = *places.get_mut(*file)?.get_or_insert_with(|| {
                used.push(*file);
                used.len() - 1
            });
        }
        self.files = used.len();
        Some(used)
    }

    pub fn spans(&self, ends: &[i64]) -> Vec<Range<i64>> {
        let mut start = 0;
        let last = ends.len().saturating_sub(1);
        let spans = ends.iter().enumerate().map(|(index, &end)| {
            let end = self.snapped(end).max(start).max(if index == last { self.end() } else { 0 });
            let span = start..end;
            start = end;
            span
        });
        spans.collect()
    }
}
