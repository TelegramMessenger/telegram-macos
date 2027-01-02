#![forbid(unsafe_code)]

mod gate;
mod options;
mod picture;
mod pool;

use std::collections::HashMap;
use std::hash::{BuildHasher, RandomState};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::{Arc, Condvar, Mutex, MutexGuard, OnceLock, PoisonError};
use std::time::{Duration, Instant};

use telegram_frame_source::detect_media_kind;
use telegram_lottie_request::{
    FrameBatch, MAXIMUM_INSTANCES, MAXIMUM_JSON_SIZE, MAXIMUM_OPTIONS_SIZE, OpenReply, Operation, Request,
    TIMING_BYTES, encode_render_reply, is_valid_dimensions, is_valid_timing,
};
use telegram_sticker_colors::key_paths::{KeyPathColor, paint_key_paths};
use telegram_sticker_colors::{Options, prepare_lottie_input};

use gate::{Admission, Claim, Gate};
use picture::{Canvas, Measure, Picture, Target};
use pool::{MOST_WORKERS, Pool};

pub const MEMORY_LIMIT: usize = 512 << 20;
pub const FILES_LIMIT: usize = 256 << 20;
pub const OPENING_BYTES: usize = 64 << 20;
pub const MAXIMUM_PACKED_SIZE: usize = 16 << 20;

const LONGEST_WAIT: Duration = Duration::from_millis(50);

const DONE: u8 = 0;
const REFUSED: u8 = 1;
const AGAIN: u8 = 2;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Failure {
    MalformedInput = 1,
    UnsupportedInput = 2,
    ResourceLimit = 3,
    Cancelled = 4,
    InternalError = 5,
}

pub type Inflate = fn(&[u8], usize) -> Option<Vec<u8>>;

pub struct Limits {
    pub memory: usize,
    pub files: usize,
    pub opening: usize,
    pub instances: usize,
}

impl Default for Limits {
    fn default() -> Self {
        Self { memory: MEMORY_LIMIT, files: FILES_LIMIT, opening: OPENING_BYTES, instances: MAXIMUM_INSTANCES }
    }
}

type Color = (String, [f64; 3]);

struct Instance {
    json: Arc<str>,
    measure: Measure,
    asked: Vec<Color>,
    applied: Vec<Color>,
    shown: Vec<Color>,
    repaint: bool,
    drawn_by: Option<u64>,
    holders: usize,
    closed: bool,
}

#[derive(Default)]
struct State {
    instances: HashMap<u64, Instance>,
    ids: HashMap<i64, u64>,
    opening: usize,
    opened: u64,
    pending: HashMap<u64, Pending>,
    last: u64,
}

enum Stage {
    Received(Vec<u8>),
    Unpacked(Options, Vec<u8>),
    Prepared(String),
}

struct Open {
    stage: Stage,
    counted: bool,
}

struct Render {
    id: i64,
    batch: FrameBatch,
    colors: Vec<Color>,
    key: Option<u64>,
    drawn: i32,
    started: f64,
    reply: Vec<u8>,
}

enum Work {
    Open(Open),
    Render(Render),
}

struct Pending {
    claim: Claim,
    work: Work,
}

enum Outcome {
    Done(Vec<u8>),
    Again { wait: bool },
}

type Step = Result<Outcome, Failure>;

pub struct Helper {
    state: Mutex<(State, Gate)>,
    changed: Condvar,
    limits: Limits,
    inflate: Inflate,
    clock: Box<dyn Fn() -> f64 + Send + Sync>,
    random: RandomState,
    pool: OnceLock<Option<Arc<Pool<Canvas>>>>,
}

fn guarded<T>(work: impl FnOnce() -> T) -> Result<T, Failure> {
    catch_unwind(AssertUnwindSafe(work)).map_err(|payload| {
        std::mem::forget(payload);
        Failure::InternalError
    })
}

fn done(reply: &[u8]) -> Vec<u8> {
    [&[DONE][..], reply].concat()
}

impl Helper {
    pub fn new(inflate: Inflate) -> Self {
        let start = Instant::now();
        Self::with(Limits::default(), inflate, Box::new(move || start.elapsed().as_secs_f64()))
    }

    pub fn with(limits: Limits, inflate: Inflate, clock: Box<dyn Fn() -> f64 + Send + Sync>) -> Self {
        let state = Mutex::new((State::default(), Gate::new(limits.memory, limits.files)));
        let (changed, random, pool) = (Condvar::new(), RandomState::new(), OnceLock::new());
        Self { state, changed, limits, inflate, clock, random, pool }
    }

    fn lock(&self) -> MutexGuard<'_, (State, Gate)> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn picture(&self, key: u64, json: &[u8]) -> Option<Picture> {
        let size = || std::thread::available_parallelism().map_or(1, usize::from).min(MOST_WORKERS);
        let pool = self.pool.get_or_init(|| Pool::new(size())).as_ref()?;
        Picture::open(pool, key, json.to_vec())
    }

    fn painted(&self, key: u64, json: &str, colors: &[Color]) -> Result<Option<Picture>, Failure> {
        let painted = guarded(|| paint(json, colors))?;
        Ok(painted.and_then(|painted| self.picture(key, &painted)))
    }

    pub fn instances(&self) -> usize {
        self.lock().0.ids.len()
    }

    pub fn usage(&self) -> (usize, usize, usize) {
        self.lock().1.usage()
    }

    pub fn step(&self, input: &[u8]) -> Option<Vec<u8>> {
        let (token, rest) = input.split_first_chunk()?;
        let (&cancelled, rest) = rest.split_first()?;
        let token = u64::from_be_bytes(*token);
        if cancelled > 1 {
            return None;
        }
        let cancelled = cancelled == 1;
        if token != 0 {
            if !rest.is_empty() {
                return None;
            }
            let pending = self.lock().0.pending.remove(&token)?;
            return Some(self.advance(token, pending, cancelled));
        }
        let (operation, body) = rest.split_first_chunk()?;
        let operation = Operation::from_raw(u32::from_be_bytes(*operation));
        let token = {
            let state = &mut self.lock().0;
            state.last += 1;
            state.last
        };
        let work = match operation {
            Some(Operation::Open) => Work::Open(Open { stage: Stage::Received(body.to_vec()), counted: false }),
            Some(operation) => match self.simple(operation, body, cancelled) {
                Ok(Simple::Answer(reply)) => return Some(done(&reply)),
                Ok(Simple::Render(render)) => Work::Render(render),
                Err(failure) => return Some(vec![REFUSED, failure as u8]),
            },
            None => return Some(vec![REFUSED, Failure::MalformedInput as u8]),
        };
        Some(self.advance(token, Pending { claim: Claim::default(), work }, cancelled))
    }

    fn simple(&self, operation: Operation, body: &[u8], cancelled: bool) -> Result<Simple, Failure> {
        if cancelled {
            return Err(Failure::Cancelled);
        }
        match Request::decode(operation, body).ok_or(Failure::MalformedInput)? {
            Request::Render { id, batch, colors } => {
                let colors = colors.iter().map(|color| (color.key_path().to_owned(), color.channels())).collect();
                Ok(Simple::Render(Render { id, batch, colors, key: None, drawn: 0, started: 0.0, reply: Vec::new() }))
            }
            Request::Close { id } => {
                let (state, gate) = &mut *self.lock();
                let key = state.ids.remove(&id).ok_or(Failure::MalformedInput)?;
                if let Some(instance) = state.instances.get_mut(&key) {
                    instance.closed = true;
                }
                forget_closed(state, gate, key);
                self.changed.notify_all();
                Ok(Simple::Answer(Vec::new()))
            }
            Request::WarmUp => Ok(Simple::Answer(Vec::new())),
            Request::Identify(prefix) => {
                let kind = detect_media_kind(prefix).ok_or(Failure::UnsupportedInput)?;
                Ok(Simple::Answer(vec![kind as u8]))
            }
            Request::DebugStatus => Err(Failure::UnsupportedInput),
            Request::Open { .. } => Err(Failure::MalformedInput),
        }
    }

    fn advance(&self, token: u64, mut pending: Pending, cancelled: bool) -> Vec<u8> {
        let seen = self.lock().1.changes();
        let step = match &mut pending.work {
            Work::Open(open) => self.open(token, &mut pending.claim, open, cancelled),
            Work::Render(render) => self.render(token, &mut pending.claim, render, cancelled),
        };
        let answer = match step {
            Ok(Outcome::Again { wait }) => {
                let mut held = self.lock();
                held.0.pending.insert(token, pending);
                self.changed.notify_all();
                if wait {
                    let unchanged = |held: &mut (State, Gate)| held.1.changes() == seen;
                    drop(self.changed.wait_timeout_while(held, LONGEST_WAIT, unchanged));
                }
                return [&[AGAIN][..], &token.to_be_bytes(), &[u8::from(wait)]].concat();
            }
            Ok(Outcome::Done(reply)) => {
                self.finish(token, pending);
                reply
            }
            Err(failure) => {
                self.finish(token, pending);
                vec![REFUSED, failure as u8]
            }
        };
        self.changed.notify_all();
        answer
    }

    fn finish(&self, token: u64, mut pending: Pending) {
        let (state, gate) = &mut *self.lock();
        gate.leave(token);
        gate.finish(&mut pending.claim);
        match pending.work {
            Work::Open(open) => state.opening -= usize::from(open.counted),
            Work::Render(render) => {
                let Some(key) = render.key else { return };
                if let Some(instance) = state.instances.get_mut(&key) {
                    instance.holders -= 1;
                    instance.drawn_by.take_if(|drawer| *drawer == token);
                }
                forget_closed(state, gate, key);
            }
        }
    }

    fn opens(&self, token: u64, claim: &mut Claim, file: usize, cancelled: bool) -> Result<bool, Failure> {
        let admission = self.lock().1.opens(token, claim, file, self.limits.opening, cancelled)?;
        Ok(matches!(admission, Admission::Granted))
    }

    fn open(&self, token: u64, claim: &mut Claim, open: &mut Open, cancelled: bool) -> Step {
        const WAIT: Step = Ok(Outcome::Again { wait: true });
        if let Stage::Received(body) = &open.stage {
            if !self.opens(token, claim, body.len(), cancelled)? {
                return WAIT;
            }
            let Some(Request::Open { input, options }) = Request::decode(Operation::Open, body) else {
                return Err(Failure::MalformedInput);
            };
            debug_assert!(options.len() <= MAXIMUM_OPTIONS_SIZE && input.len() <= MAXIMUM_JSON_SIZE);
            let options = options::read(options).ok_or(Failure::MalformedInput)?;
            {
                let state = &mut self.lock().0;
                if state.ids.len() + state.opening >= self.limits.instances {
                    return Err(Failure::ResourceLimit);
                }
                state.opening += 1;
                open.counted = true;
            }
            open.stage = if input.starts_with(&[0x1f, 0x8b]) {
                let packed = (input.len() <= MAXIMUM_PACKED_SIZE).then_some(input).ok_or(Failure::MalformedInput)?;
                let unpacked = guarded(|| (self.inflate)(packed, options.maximum_output_size))?;
                Stage::Unpacked(options, unpacked.ok_or(Failure::MalformedInput)?)
            } else {
                Stage::Prepared(prepare(input, options)?)
            };
        }
        if let Stage::Unpacked(options, unpacked) = &open.stage {
            if !self.opens(token, claim, unpacked.len(), cancelled)? {
                return WAIT;
            }
            open.stage = Stage::Prepared(prepare(unpacked, *options)?);
        }
        let Stage::Prepared(json) = &open.stage else { return Err(Failure::InternalError) };
        if !self.opens(token, claim, json.len(), cancelled)? {
            return WAIT;
        }
        let picture = self.picture(token, json.as_bytes()).ok_or(Failure::MalformedInput)?;
        let measure = picture.measure();
        if !is_valid_timing(measure.start, measure.end, measure.fps)
            || !is_valid_dimensions(measure.width, measure.height)
        {
            return Err(Failure::UnsupportedInput);
        }
        let (state, gate) = &mut *self.lock();
        state.opened += 1;
        let id = (state.opened << 32 | self.random.hash_one(token) >> 32) as i64;
        let reply = OpenReply {
            id,
            start: measure.start,
            end: measure.end,
            fps: measure.fps,
            width: measure.width,
            height: measure.height,
        };
        let reply = reply.encode().ok_or(Failure::UnsupportedInput)?;
        gate.add(token, claim, json.len(), picture);
        let instance = Instance {
            json: json.as_str().into(),
            measure,
            asked: Vec::new(),
            applied: Vec::new(),
            shown: Vec::new(),
            repaint: false,
            drawn_by: None,
            holders: 0,
            closed: false,
        };
        state.instances.insert(token, instance);
        state.ids.insert(id, token);
        Ok(Outcome::Done(done(&reply)))
    }

    fn render(&self, token: u64, claim: &mut Claim, render: &mut Render, cancelled: bool) -> Step {
        let batch = render.batch;
        let [frame, count, step, width, height, bytes_per_row] = batch.fields();
        let frame_bytes = batch.frame_byte_count();
        let (key, mut picture, painted) = {
            let (state, gate) = &mut *self.lock();
            let key = match render.key {
                Some(key) => key,
                None => {
                    let key = *state.ids.get(&render.id).ok_or(Failure::MalformedInput)?;
                    state.instances.get_mut(&key).ok_or(Failure::MalformedInput)?.holders += 1;
                    render.key = Some(key);
                    key
                }
            };
            let instance = state.instances.get_mut(&key).ok_or(Failure::InternalError)?;
            if instance.drawn_by != Some(token) {
                if instance.drawn_by.is_some() {
                    return if cancelled { Err(Failure::Cancelled) } else { Ok(Outcome::Again { wait: true }) };
                }
                if !batch.fits(instance.measure.start, instance.measure.end) {
                    return Err(Failure::UnsupportedInput);
                }
                if cancelled {
                    return Err(Failure::Cancelled);
                }
                instance.drawn_by = Some(token);
                apply(instance, std::mem::take(&mut render.colors));
                render.started = (self.clock)();
            }
            if cancelled {
                return Err(Failure::Cancelled);
            }
            if matches!(gate.draws(token, claim, key, frame_bytes, cancelled)?, Admission::Wait) {
                return Ok(Outcome::Again { wait: true });
            }
            let drawing = gate.drawing(key).ok_or(Failure::InternalError)?;
            let picture = drawing.picture.take().filter(|_| !instance.repaint);
            let painted = picture.is_none().then(|| {
                let wanted = if instance.repaint { &instance.applied } else { &instance.shown };
                (instance.json.clone(), wanted.clone(), instance.shown.clone())
            });
            (key, picture, painted)
        };
        if let Some((json, mut colors, shown)) = painted {
            picture = self.painted(token, &json, &colors)?;
            if picture.is_none() {
                colors = shown;
                picture = self.painted(token, &json, &colors)?;
            }
            if picture.is_some()
                && let Some(instance) = self.lock().0.instances.get_mut(&key)
            {
                instance.shown = colors;
                instance.repaint = false;
            }
        }
        let picture = picture.ok_or(Failure::InternalError)?;
        if render.reply.is_empty() {
            render
                .reply
                .try_reserve_exact(1 + batch.byte_count() + TIMING_BYTES)
                .map_err(|_| Failure::InternalError)?;
            render.reply.push(DONE);
        }
        let target = Target { width, height, bytes_per_row };
        let index = frame + render.drawn * step;
        let reply = std::mem::take(&mut render.reply);
        render.reply = picture.draw(index, target, reply).ok_or(Failure::InternalError)?;
        if let Some(drawing) = self.lock().1.drawing(key) {
            drawing.picture = Some(picture);
        }
        render.drawn += 1;
        if render.drawn < count {
            return Ok(Outcome::Again { wait: false });
        }
        let reply = std::mem::take(&mut render.reply);
        let duration = (self.clock)() - render.started;
        encode_render_reply(reply, duration).map(Outcome::Done).ok_or(Failure::InternalError)
    }
}

enum Simple {
    Answer(Vec<u8>),
    Render(Render),
}

fn prepare(data: &[u8], options: Options) -> Result<String, Failure> {
    guarded(|| prepare_lottie_input(data, options, |_, _| None))?.ok_or(Failure::MalformedInput)
}

fn apply(instance: &mut Instance, colors: Vec<Color>) {
    if instance.asked == colors {
        return;
    }
    for color in &colors {
        instance.applied.retain(|applied| applied.0 != color.0);
        instance.applied.push(color.clone());
        instance.repaint = true;
    }
    instance.asked = colors;
}

fn paint(json: &str, colors: &[Color]) -> Option<Vec<u8>> {
    if colors.is_empty() {
        return Some(json.as_bytes().to_vec());
    }
    let colors: Vec<_> = colors.iter().map(|(key_path, rgb)| KeyPathColor { key_path, rgb: *rgb }).collect();
    paint_key_paths(json.as_bytes(), &colors)
}

fn forget_closed(state: &mut State, gate: &mut Gate, key: u64) {
    if state.instances.get(&key).is_some_and(|instance| instance.closed && instance.holders == 0) {
        state.instances.remove(&key);
        gate.remove(key);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_refused_opening_sends_no_job_to_the_workers() {
        let body = Request::Open { input: b"{}", options: br#"{"maximumOutputSize":64}"# }.encode().unwrap();
        let input = [&[0; 8][..], &[0], &1_u32.to_be_bytes(), &body].concat();
        let need = body.len() * 13;
        for limits in [
            Limits { memory: need - 1, opening: 1, ..Limits::default() },
            Limits { files: body.len() - 1, ..Limits::default() },
            Limits { instances: 0, ..Limits::default() },
        ] {
            let helper = Helper::with(limits, |_, _| None, Box::new(|| 0.0));
            assert_eq!(helper.step(&input).unwrap()[0], REFUSED);
            assert!(helper.pool.get().is_none());
        }
        let helper =
            Helper::with(Limits { memory: need, opening: 1, ..Limits::default() }, |_, _| None, Box::new(|| 0.0));
        assert_eq!(helper.step(&input).unwrap(), [REFUSED, Failure::MalformedInput as u8]);
        assert!(helper.pool.get().is_some());
    }
}
