use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use loom_model_payload::Limits as ViewerLimits;
use std::{
    panic::{AssertUnwindSafe, catch_unwind},
    sync::{Arc, Condvar, LazyLock, Mutex, PoisonError},
    thread,
};
use telegram_model_wireframe::DEFAULT_MOST_TRIANGLES;
use telegram_models::{Error, Limits, NoResources, Payload, Resources, Texture, viewer};

const LIMITS_BYTES: usize = 120;
const IDLE_POOL_LIMIT: usize = 4;

const FORMAT_OBJ: u64 = 0;
const FORMAT_STL: u64 = 1;
const FORMAT_PLY: u64 = 2;
const FORMAT_USDZ: u64 = 3;
const FORMAT_USD: u64 = 4;
const FORMAT_USDA: u64 = 5;
const FORMAT_USDC: u64 = 6;

const TAG_ERROR: u8 = 0;
const TAG_DONE: u8 = 1;
const TAG_NEED_SESSION: u8 = 2;
const TAG_FILE: u8 = 3;
const TAG_TEXTURE: u8 = 4;

fn format_name(code: u64) -> Option<&'static str> {
    match code {
        FORMAT_OBJ => Some("obj"),
        FORMAT_STL => Some("stl"),
        FORMAT_PLY => Some("ply"),
        FORMAT_USDZ => Some("usdz"),
        FORMAT_USD => Some("usd"),
        FORMAT_USDA => Some("usda"),
        FORMAT_USDC => Some("usdc"),
        _ => None,
    }
}

fn read_u64(input: &[u8], offset: usize) -> Option<u64> {
    let slice: [u8; 8] = input.get(offset..offset + 8)?.try_into().ok()?;
    Some(u64::from_le_bytes(slice))
}

fn read_usize(input: &[u8], offset: usize) -> Option<usize> {
    usize::try_from(read_u64(input, offset)?).ok()
}

fn parse_input(format_code: u64, input: &[u8]) -> Option<(&'static str, Limits, &[u8])> {
    let format = format_name(format_code)?;
    if input.len() < LIMITS_BYTES {
        return None;
    }
    let limits = Limits {
        max_file_size: read_u64(input, 0)?,
        max_meshes: read_usize(input, 8)?,
        max_materials: read_usize(input, 16)?,
        max_textures: read_usize(input, 24)?,
        max_vertices: read_usize(input, 32)?,
        max_triangles: read_usize(input, 40)?,
        max_texture_dimension: read_usize(input, 48)?,
        max_texture_bytes: read_usize(input, 56)?,
        max_payload_bytes: read_usize(input, 64)?,
        max_joints: read_usize(input, 72)?,
        max_animation_clips: read_usize(input, 80)?,
        max_keyframes_per_track: read_usize(input, 88)?,
        max_total_keyframes: read_usize(input, 96)?,
        max_name_bytes: read_usize(input, 104)?,
        max_animation_duration: f32::from_bits(read_u64(input, 112)? as u32),
    };
    Some((format, limits, &input[LIMITS_BYTES..]))
}

fn error_code(error: Error) -> u8 {
    match error {
        Error::UnsupportedFormat => 0,
        Error::TooLarge => 1,
        Error::EmptyModel => 2,
        Error::TooComplex => 3,
        Error::Malformed => 4,
    }
}

fn encode_result(result: Result<Payload, Error>) -> Vec<u8> {
    match result {
        Ok(payload) => {
            let encoded = payload.encode();
            let mut out = Vec::with_capacity(1 + encoded.len());
            out.push(TAG_DONE);
            out.extend_from_slice(&encoded);
            out
        }
        Err(error) => vec![TAG_ERROR, error_code(error)],
    }
}

fn may_need_resources(format: &str, data: &[u8]) -> bool {
    format.starts_with("usd")
        || format == "obj" && (data.windows(6).any(|window| window == b"mtllib") || data.contains(&b'\\'))
}

pub fn read_sync(format_code: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let (format, limits, data) = parse_input(format_code, input)?;
        if may_need_resources(format, data) {
            return Some(vec![TAG_NEED_SESSION]);
        }
        Some(encode_result(telegram_models::read(data, format, limits, &NoResources)))
    })
}

fn viewer_limits(limits: &Limits) -> ViewerLimits {
    ViewerLimits {
        file_bytes: usize::try_from(limits.max_file_size).unwrap_or(usize::MAX),
        meshes: limits.max_meshes,
        materials: limits.max_materials,
        textures: limits.max_textures,
        vertices: limits.max_vertices,
        triangles: limits.max_triangles,
        texture_dimension: limits.max_texture_dimension,
        texture_bytes: limits.max_texture_bytes,
        payload_bytes: limits.max_payload_bytes,
        joints: limits.max_joints,
        clips: limits.max_animation_clips,
        keys_per_track: limits.max_keyframes_per_track,
        total_keys: limits.max_total_keyframes,
        name_bytes: limits.max_name_bytes,
        duration: limits.max_animation_duration,
        ..ViewerLimits::STANDARD
    }
}

pub fn picture(format_code: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let (_, limits, image) = parse_input(format_code, input)?;
        let texture = telegram_models::picture(image, viewer_limits(&limits))?;
        let mut out = Vec::with_capacity(16 + texture.pixels.len());
        out.extend((texture.width as u64).to_le_bytes());
        out.extend((texture.height as u64).to_le_bytes());
        out.extend(texture.pixels);
        Some(out)
    })
}

pub fn shown(_: u64, payload: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let shown = viewer::shown(payload, ViewerLimits::STANDARD).ok()?;
        let mut out = shown.solid;
        out.extend(shown.unit.to_bits().to_le_bytes());
        out.extend([u8::from(shown.is_physical), u8::from(shown.is_clear)]);
        Some(out)
    })
}

pub fn wireframe(half_width: u64, solid: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let half_width = f32::from_bits(u32::try_from(half_width).ok()?);
        viewer::wireframe(solid, half_width, DEFAULT_MOST_TRIANGLES).ok()
    })
}

enum Request {
    File { path: String, max_bytes: usize },
    Texture { data: Vec<u8>, max_dim: usize },
    Finished(Vec<u8>),
}

enum Reply {
    File(Option<Vec<u8>>),
    Texture(Option<Texture>),
    Cancel,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Pending {
    Initial,
    File { max_bytes: usize },
    Texture { max_dim: usize },
    Finished,
}

struct ChannelState {
    request: Option<Request>,
    reply: Option<Reply>,
    cancelled: bool,
    worker_done: bool,
}

struct Channel {
    state: Mutex<ChannelState>,
    signal: Condvar,
}

impl Channel {
    fn new() -> Self {
        Self {
            state: Mutex::new(ChannelState {
                request: None,
                reply: None,
                cancelled: false,
                worker_done: false,
            }),
            signal: Condvar::new(),
        }
    }

    fn ask(&self, request: Request) -> Reply {
        let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        if guard.cancelled {
            return Reply::Cancel;
        }
        guard.request = Some(request);
        self.signal.notify_all();
        loop {
            if let Some(reply) = guard.reply.take() {
                return reply;
            }
            if guard.cancelled {
                return Reply::Cancel;
            }
            guard = self.signal.wait(guard).unwrap_or_else(PoisonError::into_inner);
        }
    }

    fn finish(&self, out: Vec<u8>) {
        let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        guard.request = Some(Request::Finished(out));
        guard.worker_done = true;
        self.signal.notify_all();
    }

    fn cancel_and_wait(&self) {
        let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        guard.cancelled = true;
        guard.reply = Some(Reply::Cancel);
        self.signal.notify_all();
        while !guard.worker_done {
            guard = self.signal.wait(guard).unwrap_or_else(PoisonError::into_inner);
        }
    }
}

struct Job {
    format: &'static str,
    limits: Limits,
    data: Vec<u8>,
    channel: Arc<Channel>,
}

struct WorkerSlot {
    job: Mutex<Option<Option<Job>>>,
    signal: Condvar,
}

impl WorkerSlot {
    fn spawn() -> Option<Arc<Self>> {
        let slot = Arc::new(Self { job: Mutex::new(None), signal: Condvar::new() });
        let worker_slot = Arc::clone(&slot);
        let started = thread::Builder::new().name("models-decode".to_string()).spawn(move || {
            loop {
                let next = {
                    let mut guard = worker_slot.job.lock().unwrap_or_else(PoisonError::into_inner);
                    loop {
                        if let Some(item) = guard.take() {
                            break item;
                        }
                        guard = worker_slot.signal.wait(guard).unwrap_or_else(PoisonError::into_inner);
                    }
                };
                let Some(job) = next else {
                    break;
                };
                run_job(job);
                let mut pool = IDLE_WORKERS.lock().unwrap_or_else(PoisonError::into_inner);
                if pool.len() < IDLE_POOL_LIMIT {
                    pool.push(Arc::clone(&worker_slot));
                } else {
                    break;
                }
            }
        });
        started.is_ok().then_some(slot)
    }

    fn dispatch(&self, job: Job) {
        let mut guard = self.job.lock().unwrap_or_else(PoisonError::into_inner);
        *guard = Some(Some(job));
        self.signal.notify_one();
    }
}

static IDLE_WORKERS: LazyLock<Mutex<Vec<Arc<WorkerSlot>>>> = LazyLock::new(|| Mutex::new(Vec::new()));

fn dispatch_job(job: Job) -> bool {
    let idle = {
        let mut pool = IDLE_WORKERS.lock().unwrap_or_else(PoisonError::into_inner);
        pool.pop()
    };
    let Some(slot) = idle.or_else(WorkerSlot::spawn) else {
        return false;
    };
    slot.dispatch(job);
    true
}

struct BridgeResources {
    channel: Arc<Channel>,
}

impl Resources for BridgeResources {
    fn file(&self, relative_path: &str, maximum_bytes: usize) -> Option<Vec<u8>> {
        match self.channel.ask(Request::File {
            path: relative_path.to_owned(),
            max_bytes: maximum_bytes,
        }) {
            Reply::File(Some(bytes)) if bytes.len() <= maximum_bytes => Some(bytes),
            _ => None,
        }
    }

    fn texture(&self, data: &[u8], maximum_dimension: usize) -> Option<Texture> {
        match self.channel.ask(Request::Texture {
            data: data.to_vec(),
            max_dim: maximum_dimension,
        }) {
            Reply::Texture(Some(texture))
                if texture.width >= 1
                    && texture.height >= 1
                    && texture.width <= maximum_dimension
                    && texture.height <= maximum_dimension
                    && texture.pixels.len() == texture.width.saturating_mul(texture.height).saturating_mul(4) =>
            {
                Some(texture)
            }
            _ => None,
        }
    }
}

fn run_job(job: Job) {
    let resources = BridgeResources { channel: Arc::clone(&job.channel) };
    let result = catch_unwind(AssertUnwindSafe(|| {
        telegram_models::read(&job.data, job.format, job.limits, &resources)
    }));
    let out = match result {
        Ok(res) => encode_result(res),
        Err(_) => vec![TAG_ERROR, error_code(Error::Malformed)],
    };
    job.channel.finish(out);
}

struct Session {
    channel: Arc<Channel>,
    pending: Pending,
}

impl Drop for Session {
    fn drop(&mut self) {
        self.channel.cancel_and_wait();
    }
}

pub fn start(format_code: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            let (format, limits, data) = parse_input(format_code, input)?;
            let channel = Arc::new(Channel::new());
            let is_started = dispatch_job(Job {
                format,
                limits,
                data: data.to_vec(),
                channel: Arc::clone(&channel),
            });
            is_started.then(|| Mutex::new(Session { channel, pending: Pending::Initial }))
        },
    )
}

pub fn step(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let kept = find::<Mutex<Session>>(id)?;
        let mut session = kept.lock().ok()?;
        let reply = match session.pending {
            Pending::Initial => {
                if !input.is_empty() {
                    return None;
                }
                None
            }
            Pending::File { max_bytes } => {
                let flag = *input.first()?;
                match flag {
                    0 => Some(Reply::File(None)),
                    1 => {
                        let payload = &input[1..];
                        if payload.len() > max_bytes {
                            Some(Reply::File(None))
                        } else {
                            Some(Reply::File(Some(payload.to_vec())))
                        }
                    }
                    _ => return None,
                }
            }
            Pending::Texture { max_dim } => {
                let flag = *input.first()?;
                match flag {
                    0 => Some(Reply::Texture(None)),
                    1 => {
                        if input.len() < 9 {
                            return None;
                        }
                        let width = u32::from_le_bytes(input[1..5].try_into().ok()?) as usize;
                        let height = u32::from_le_bytes(input[5..9].try_into().ok()?) as usize;
                        let pixels = &input[9..];
                        let expected = width.checked_mul(height)?.checked_mul(4)?;
                        if width >= 1 && height >= 1 && width <= max_dim && height <= max_dim && pixels.len() == expected
                        {
                            Some(Reply::Texture(Some(Texture {
                                width,
                                height,
                                pixels: pixels.to_vec(),
                            })))
                        } else {
                            Some(Reply::Texture(None))
                        }
                    }
                    _ => return None,
                }
            }
            Pending::Finished => return None,
        };
        let next = {
            let mut guard = session.channel.state.lock().unwrap_or_else(PoisonError::into_inner);
            if let Some(reply) = reply {
                guard.reply = Some(reply);
                session.channel.signal.notify_all();
            }
            loop {
                if let Some(request) = guard.request.take() {
                    break request;
                }
                guard = session.channel.signal.wait(guard).unwrap_or_else(PoisonError::into_inner);
            }
        };
        match next {
            Request::File { path, max_bytes } => {
                session.pending = Pending::File { max_bytes };
                let bytes = path.as_bytes();
                let mut out = Vec::with_capacity(9 + bytes.len());
                out.push(TAG_FILE);
                out.extend_from_slice(&(max_bytes as u64).to_le_bytes());
                out.extend_from_slice(bytes);
                Some(out)
            }
            Request::Texture { data, max_dim } => {
                session.pending = Pending::Texture { max_dim };
                let mut out = Vec::with_capacity(9 + data.len());
                out.push(TAG_TEXTURE);
                out.extend_from_slice(&(max_dim as u64).to_le_bytes());
                out.extend_from_slice(&data);
                Some(out)
            }
            Request::Finished(out) => {
                session.pending = Pending::Finished;
                Some(out)
            }
        }
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn packed_limits() -> Vec<u8> {
        let l = Limits::STANDARD;
        let fields = [
            l.max_file_size,
            l.max_meshes as u64,
            l.max_materials as u64,
            l.max_textures as u64,
            l.max_vertices as u64,
            l.max_triangles as u64,
            l.max_texture_dimension as u64,
            l.max_texture_bytes as u64,
            l.max_payload_bytes as u64,
            l.max_joints as u64,
            l.max_animation_clips as u64,
            l.max_keyframes_per_track as u64,
            l.max_total_keyframes as u64,
            l.max_name_bytes as u64,
            u64::from(l.max_animation_duration.to_bits()),
        ];
        fields.into_iter().flat_map(u64::to_le_bytes).collect()
    }

    fn is_done(answer: LoomBridgeAnswer) -> bool {
        answer.state == 0
    }

    #[test]
    fn refuses_short_and_bad_format_and_reads_triangle_obj() {
        assert!(!is_done(read_sync(7, &packed_limits())));
        assert!(!is_done(read_sync(0, &[0u8; 4])));
        let mut input = packed_limits();
        input.extend_from_slice(b"v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n");
        assert!(is_done(read_sync(FORMAT_OBJ, &input)));
    }

    fn session_answer(format_code: u64, data: &[u8]) -> Vec<u8> {
        let (format, limits, _) = parse_input(format_code, &packed_limits()).expect("format");
        let channel = Arc::new(Channel::new());
        assert!(dispatch_job(Job { format, limits, data: data.to_vec(), channel: Arc::clone(&channel) }));
        let mut guard = channel.state.lock().unwrap_or_else(PoisonError::into_inner);
        loop {
            match guard.request.take() {
                Some(Request::Finished(out)) => return out,
                Some(_) => guard.reply = Some(Reply::Cancel),
                None => guard = channel.signal.wait(guard).unwrap_or_else(PoisonError::into_inner),
            }
            channel.signal.notify_all();
        }
    }

    #[test]
    fn a_usda_triangle_is_read_and_the_deepest_one_is_refused_on_a_worker() {
        let triangle = "def Mesh \"m\" {\npoint3f[] points = [(0, 0, 0), (1, 0, 0), (0, 1, 0)]\n\
            int[] faceVertexCounts = [3]\nint[] faceVertexIndices = [0, 1, 2]\n}\n";
        let file = format!("#usda 1.0\n{triangle}");
        for code in [FORMAT_USDZ, FORMAT_USD, FORMAT_USDA, FORMAT_USDC] {
            assert_eq!(session_answer(code, file.as_bytes())[0], TAG_DONE);
        }
        let deep = format!("#usda 1.0\n{}{triangle}{}", "def \"p\" {\n".repeat(5_000), "}\n".repeat(5_000));
        assert_eq!(session_answer(FORMAT_USDA, deep.as_bytes()), vec![TAG_ERROR, error_code(Error::TooComplex)]);
    }
}
