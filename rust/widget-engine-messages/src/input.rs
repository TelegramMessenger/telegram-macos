use std::collections::HashSet;
use std::hash::{BuildHasherDefault, Hasher};

use telegram_characters::canonical;
use telegram_isolated_payload::{Reader, Writer};

const NAME: usize = 64;
const FIELD: usize = 4096;
const MESSAGE: usize = 1 << 20;
const PAGE: usize = 4 << 20;

pub type Parameters<'a> = Vec<(&'a str, &'a str)>;

/// Multiply-rotate hasher over 8-byte words for the per-message key sets; they never outlive a decode.
#[derive(Default)]
struct KeyHasher(u64);

const MULTIPLIER: u64 = 0x517c_c1b7_2722_0a95;

impl KeyHasher {
    #[inline(always)]
    fn add(&mut self, word: u64) {
        self.0 = (self.0.rotate_left(5) ^ word).wrapping_mul(MULTIPLIER);
    }
}

impl Hasher for KeyHasher {
    #[inline]
    fn write(&mut self, bytes: &[u8]) {
        let mut words = bytes.chunks_exact(8);
        for word in &mut words {
            self.add(u64::from_le_bytes(word.try_into().unwrap_or_default()));
        }
        let rest = words.remainder();
        if !rest.is_empty() {
            let mut tail = [0_u8; 8];
            tail[..rest.len()].copy_from_slice(rest);
            self.add(u64::from_le_bytes(tail) ^ ((rest.len() as u64) << 56));
        }
    }

    #[inline]
    fn write_u8(&mut self, byte: u8) {
        self.add(u64::from(byte));
    }

    #[inline]
    fn finish(&self) -> u64 {
        (self.0 ^ (self.0 >> 32)).wrapping_mul(MULTIPLIER)
    }
}

type Keys<'a> = HashSet<std::borrow::Cow<'a, str>, BuildHasherDefault<KeyHasher>>;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Viewport {
    pub width: f64,
    pub height: f64,
    pub scale: f64,
}

#[derive(Debug, PartialEq)]
pub struct Configuration<'a> {
    pub viewport: Viewport,
    pub theme: &'a str,
    pub locale: &'a str,
    pub features: Vec<&'a str>,
    pub memory_limit: i64,
    pub maximum_timers: i64,
    pub cpu_limit: f64,
    pub cpu_quota: f64,
    pub cpu_quota_window: f64,
    pub cpu_kill_after: f64,
    pub main_thread_quota: f64,
    pub visible: bool,
    pub strict: bool,
    pub profile: bool,
    pub copy: bool,
    pub preview: bool,
    pub can_query: bool,
    pub background_query: bool,
    pub wallet: bool,
    pub viewer_premium: bool,
    pub safe_area: [f64; 6],
    pub theme_parameters: Parameters<'a>,
    pub local_storage: Parameters<'a>,
    pub session_storage: Parameters<'a>,
    pub chat_data: Option<&'a str>,
    pub public_data: Option<&'a str>,
    pub chat_type: Option<&'a str>,
    pub viewer_first_name: Option<&'a str>,
    pub viewer_last_name: Option<&'a str>,
    pub viewer_username: Option<&'a str>,
    pub viewer_id: Option<i64>,
}

#[derive(Debug, PartialEq)]
pub enum Input<'a> {
    Open { features: &'a str, backend: &'a str },
    Prewarm,
    Start { html: &'a str, config: Box<Configuration<'a>> },
    Event(&'a str),
    ActivationEvent { json: &'a str, gesture: i64 },
    Frame(f64),
    Viewport(Viewport),
    Resize(&'a str),
    Theme(&'a str, Parameters<'a>),
    ContentSafeArea([f64; 6]),
    Data { chat: Option<&'a str>, public: Option<&'a str> },
    Visible(bool),
    Press(bool),
    Stop(&'a str),
    Answer { request: i64, answered: bool, result: Option<&'a str>, failure: Option<&'a str> },
    CollectGarbage,
    Morph(&'a str),
    Evaluate(&'a str),
}

fn viewport(r: &mut Reader<'_>) -> Option<Viewport> {
    let width = r.double()?;
    let height = r.double()?;
    let scale = r.double()?;
    (width > 0.0 && width <= 4096.0 && height > 0.0 && height <= 16384.0 && (1.0..=4.0).contains(&scale))
        .then_some(Viewport { width, height, scale })
}

fn safe_area(r: &mut Reader<'_>) -> Option<[f64; 6]> {
    (r.count(6)? == 6).then_some(())?;
    let mut area = [0.0; 6];
    for value in &mut area {
        *value = r.double()?;
    }
    Some(area)
}

fn positive(r: &mut Reader<'_>) -> Option<i64> {
    let n = r.integer()?;
    (n > 0).then_some(n)
}

fn duration(r: &mut Reader<'_>) -> Option<f64> {
    let n = r.double()?;
    (0.0..=1e9).contains(&n).then_some(n)
}

fn strings<'a>(r: &mut Reader<'a>) -> Option<Parameters<'a>> {
    let count = r.count(4096)?;
    let mut entries = Vec::with_capacity(count);
    let mut keys = Keys::with_capacity_and_hasher(count, BuildHasherDefault::default());
    for _ in 0..count {
        let key = r.text(FIELD)?;
        if !keys.insert(canonical(key)) {
            return None;
        }
        entries.push((key, r.text(MESSAGE)?));
    }
    Some(entries)
}

fn configuration<'a>(r: &mut Reader<'a>) -> Option<Configuration<'a>> {
    let viewport = viewport(r)?;
    let theme = r.text(NAME)?;
    let locale = r.text(128)?;
    let mut features = Vec::new();
    let mut seen = std::collections::HashSet::new();
    for _ in 0..r.count(256)? {
        let feature = r.text(FIELD)?;
        if seen.insert(canonical(feature)) {
            features.push(feature);
        }
    }
    let memory_limit = positive(r)?;
    let maximum_timers = r.integer()?;
    if memory_limit > 512 << 20 || !(0..=4096).contains(&maximum_timers) {
        return None;
    }
    let config = Configuration {
        viewport,
        theme,
        locale,
        features,
        memory_limit,
        maximum_timers,
        cpu_limit: duration(r)?,
        cpu_quota: duration(r)?,
        cpu_quota_window: duration(r)?,
        cpu_kill_after: duration(r)?,
        main_thread_quota: duration(r)?,
        visible: r.flag()?,
        strict: r.flag()?,
        profile: r.flag()?,
        copy: r.flag()?,
        preview: r.flag()?,
        can_query: r.flag()?,
        background_query: r.flag()?,
        wallet: r.flag()?,
        viewer_premium: r.flag()?,
        safe_area: safe_area(r)?,
        theme_parameters: strings(r)?,
        local_storage: strings(r)?,
        session_storage: strings(r)?,
        chat_data: r.optional(|r| r.text(MESSAGE))?,
        public_data: r.optional(|r| r.text(MESSAGE))?,
        chat_type: r.optional(|r| r.text(FIELD))?,
        viewer_first_name: r.optional(|r| r.text(FIELD))?,
        viewer_last_name: r.optional(|r| r.text(FIELD))?,
        viewer_username: r.optional(|r| r.text(FIELD))?,
        viewer_id: r.optional(Reader::integer)?,
    };
    match config.chat_type {
        None | Some("private" | "group" | "supergroup" | "channel") => Some(config),
        _ => None,
    }
}

fn write_viewport(w: &mut Writer, value: Viewport) {
    w.double(value.width);
    w.double(value.height);
    w.double(value.scale);
}

fn write_safe_area(w: &mut Writer, area: &[f64; 6]) {
    w.0.extend_from_slice(&6u32.to_be_bytes());
    for &value in area {
        w.double(value);
    }
}

fn write_strings(w: &mut Writer, entries: &[(&str, &str)]) -> Option<()> {
    w.count(entries.len())?;
    let mut sorted = entries.to_vec();
    if sorted.iter().all(|(key, _)| key.is_ascii()) {
        sorted.sort_unstable_by_key(|&(key, _)| key);
    }
    for (key, value) in sorted {
        w.text(key)?;
        w.text(value)?;
    }
    Some(())
}

fn write_configuration(w: &mut Writer, c: &Configuration<'_>) -> Option<()> {
    write_viewport(w, c.viewport);
    w.text(c.theme)?;
    w.text(c.locale)?;
    let mut features = c.features.clone();
    if features.iter().all(|key| key.is_ascii()) {
        features.sort_unstable();
    }
    w.count(features.len())?;
    for feature in features {
        w.text(feature)?;
    }
    w.integer(c.memory_limit);
    w.integer(c.maximum_timers);
    for value in [c.cpu_limit, c.cpu_quota, c.cpu_quota_window, c.cpu_kill_after, c.main_thread_quota] {
        w.double(value);
    }
    for flag in
        [c.visible, c.strict, c.profile, c.copy, c.preview, c.can_query, c.background_query, c.wallet, c.viewer_premium]
    {
        w.flag(flag);
    }
    write_safe_area(w, &c.safe_area);
    write_strings(w, &c.theme_parameters)?;
    write_strings(w, &c.local_storage)?;
    write_strings(w, &c.session_storage)?;
    for text in [c.chat_data, c.public_data, c.chat_type, c.viewer_first_name, c.viewer_last_name, c.viewer_username] {
        w.optional(text, Writer::text)?;
    }
    w.optional(c.viewer_id, |w, id| {
        w.integer(id);
        Some(())
    })
}
impl<'a> Input<'a> {
    pub fn decode(body: &'a [u8]) -> Option<Self> {
        let mut r = Reader(body);
        let message = match r.byte()? {
            1 => Self::Open { features: r.text(FIELD)?, backend: r.text(NAME)? },
            2 => Self::Prewarm,
            3 => Self::Start { html: r.text(PAGE)?, config: Box::new(configuration(&mut r)?) },
            4 => Self::Event(r.text(MESSAGE)?),
            5 => Self::ActivationEvent { json: r.text(MESSAGE)?, gesture: positive(&mut r)? },
            6 => Self::Frame(r.double()?),
            7 => Self::Viewport(viewport(&mut r)?),
            8 => Self::Resize(r.text(MESSAGE)?),
            9 => Self::Theme(r.text(NAME)?, strings(&mut r)?),
            10 => Self::ContentSafeArea(safe_area(&mut r)?),
            11 => Self::Data { chat: r.optional(|r| r.text(MESSAGE))?, public: r.optional(|r| r.text(MESSAGE))? },
            12 => Self::Visible(r.flag()?),
            13 => Self::Press(r.flag()?),
            14 => Self::Stop(r.text(FIELD)?),
            15 => {
                let request = positive(&mut r)?;
                let answered = r.flag()?;
                let result = r.optional(|r| r.text(MESSAGE))?;
                let failure = r.optional(|r| r.text(NAME))?;
                if (answered && failure.is_some()) || (!answered && result.is_some()) {
                    return None;
                }
                Self::Answer { request, answered, result, failure }
            }
            16 => Self::CollectGarbage,
            17 => Self::Morph(r.text(PAGE)?),
            18 => Self::Evaluate(r.text(MESSAGE)?),
            _ => return None,
        };
        r.end(message)
    }

    pub fn encode(&self) -> Option<Vec<u8>> {
        let mut w = Writer::default();
        match self {
            Self::Open { features, backend } => {
                w.0.push(1);
                w.text(features)?;
                w.text(backend)?;
            }
            Self::Prewarm => w.0.push(2),
            Self::Start { html, config } => {
                w.0.reserve(html.len() + 256);
                w.0.push(3);
                w.text(html)?;
                write_configuration(&mut w, config)?;
            }
            Self::Event(json) => {
                w.0.push(4);
                w.text(json)?;
            }
            Self::ActivationEvent { json, gesture } => {
                w.0.push(5);
                w.text(json)?;
                w.integer(*gesture);
            }
            Self::Frame(time) => {
                w.0.push(6);
                w.double(*time);
            }
            Self::Viewport(viewport) => {
                w.0.push(7);
                write_viewport(&mut w, *viewport);
            }
            Self::Resize(json) => {
                w.0.push(8);
                w.text(json)?;
            }
            Self::Theme(name, params) => {
                w.0.push(9);
                w.text(name)?;
                write_strings(&mut w, params)?;
            }
            Self::ContentSafeArea(area) => {
                w.0.push(10);
                write_safe_area(&mut w, area);
            }
            Self::Data { chat, public } => {
                w.0.push(11);
                w.optional(*chat, Writer::text)?;
                w.optional(*public, Writer::text)?;
            }
            Self::Visible(on) => {
                w.0.push(12);
                w.flag(*on);
            }
            Self::Press(began) => {
                w.0.push(13);
                w.flag(*began);
            }
            Self::Stop(reason) => {
                w.0.push(14);
                w.text(reason)?;
            }
            Self::Answer { request, answered, result, failure } => {
                w.0.push(15);
                w.integer(*request);
                w.flag(*answered);
                w.optional(*result, Writer::text)?;
                w.optional(*failure, Writer::text)?;
            }
            Self::CollectGarbage => w.0.push(16),
            Self::Morph(html) => {
                w.0.push(17);
                w.text(html)?;
            }
            Self::Evaluate(code) => {
                w.0.push(18);
                w.text(code)?;
            }
        }
        Some(w.0)
    }
}
