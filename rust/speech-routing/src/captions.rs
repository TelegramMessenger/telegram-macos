use crate::{CaptionSelection, Route, Routing, Sound, Verdict};
use std::collections::{BTreeMap, VecDeque};
use std::mem::take;
use std::ops::Range;
use telegram_caption_wire::{Event as Recognized, Word};
use telegram_characters::cluster_end;

pub const SILENCE: usize = 960;
const SECOND: usize = 16_000;
const BATCH: usize = 5_120;
const BEFORE_SPEECH: usize = SECOND / 2;
const RETURNING: usize = 2 * SECOND;
const HISTORY: usize = 60 * SECOND;
const WAITING: usize = HISTORY + 2 * SECOND;
const WINDOW: usize = SECOND / 2;
const LANGUAGE_SECONDS: [f64; 5] = [1.0, 2.0, 5.0, 10.0, 20.0];
const MOST_LANGUAGE_SECONDS: f64 = 30.0;
const MOST_SPEAKERS: usize = 32;
const MOST_TALKING: usize = 4;
const MOST_MODELS: usize = 5;
const LONG_TEXT: usize = 180;
const SILENCE_AFTER: f64 = 0.12;
const SILENCE_EVERY: f64 = 0.06;
const PAUSE: f64 = 1.6;
const FINISH_WITHIN: f64 = 2.0;
const DECODE_WITHIN: f64 = 6.0;
const LOAD_WITHIN: f64 = 60.0;
const QUIET: f64 = 6.0;
const ON_SCREEN: f64 = 6.0;
const STARTING: u64 = 0;

#[derive(Clone, Debug, PartialEq)]
pub struct Caption {
    pub id: i64,
    pub speaker: u32,
    pub text: String,
    pub at: f64,
    pub is_final: bool,
}

pub enum Event<'a> {
    Started(Route),
    Heard { speaker: u32, count: usize, is_speaking: bool },
    Recalled { speaker: u32, language: Option<&'a str>, routing: Option<&'a Routing> },
    Identified { request: u64, verdict: Option<Verdict<'a>>, language: Option<&'a str>, routing: Option<&'a Routing> },
    Loaded { model: u64, is_ready: bool },
    Ready { stream: u64 },
    Suspended { stream: u64 },
    Reconnected { stream: u64 },
    Failed { stream: u64 },
    Decoded { stream: u64, events: Vec<Recognized<'a>> },
    Finished { stream: u64, events: Vec<Recognized<'a>> },
    Tick,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Order {
    Load { model: u64, key: String },
    Unload { model: u64 },
    Open { stream: u64, model: u64, languages: Vec<String> },
    Decode { stream: u64, speaker: u32, sound: Sound },
    Finish { stream: u64 },
    Close { stream: u64 },
    Recall { speaker: u32 },
    Remember { speaker: u32, language: String },
    Identify { request: u64, speaker: u32, sound: Sound, seconds: f64 },
    Ignore { request: u64 },
    Silence { speaker: u32 },
    Forget { speaker: u32, until: Option<usize> },
    Show(Vec<Caption>),
    Fail,
}

#[derive(Clone, PartialEq)]
struct Pack {
    route: Route,
    model: u64,
}

struct Model {
    id: u64,
    key: String,
    ready_by: Option<f64>,
}

struct Stream {
    id: u64,
    is_ready: bool,
    awaits_replay: bool,
    is_finishing: bool,
    waiting: VecDeque<(Sound, bool)>,
    decoding: Option<(f64, bool)>,
}

struct Listening {
    request: u64,
    is_last: bool,
}

struct Speaker {
    before: Sound,
    sentence: Sound,
    next_sentence: Sound,
    language: Sound,
    returning: Vec<(Range<usize>, bool, f64)>,
    is_leaving: bool,
    last_speech: Option<f64>,
    last_input: f64,
    next_silence: f64,
    selection: CaptionSelection,
    listening: Option<Listening>,
    next_window: usize,
    language_checks: usize,
    minimum_speech: f64,
    intended: Option<Route>,
    loading: Option<Pack>,
    installed: Option<Pack>,
    using: Option<Pack>,
    stream: Option<Stream>,
    replaying: usize,
    finish_by: Option<f64>,
    caption: i64,
    committed: String,
    partial: Vec<(String, bool)>,
    has_end: bool,
    has_sure_end: bool,
    is_shown: bool,
}

pub struct Captions {
    detects_language: bool,
    own_language: Option<String>,
    lines: usize,
    starting: Option<Pack>,
    models: Vec<Model>,
    heard: BTreeMap<u32, Range<usize>>,
    speakers: BTreeMap<u32, Speaker>,
    shown: BTreeMap<u32, Caption>,
    last_shown: Vec<Caption>,
    last_caption: i64,
    last_id: u64,
    now: f64,
    orders: Vec<Order>,
    recalls: Vec<Order>,
    has_failed: bool,
}

fn add(text: &mut String, word: &str, joins: bool) {
    if !text.is_empty() && !joins {
        text.push(' ');
    }
    text.push_str(word);
}

fn is_long(text: &str) -> bool {
    let ends = std::iter::successors(Some(0), |&start| (start < text.len()).then(|| cluster_end(text, start)));
    text.len() >= LONG_TEXT && ends.skip(1).count() >= LONG_TEXT
}

impl Stream {
    fn new(id: u64) -> Self {
        let (waiting, decoding) = (VecDeque::new(), None);
        Self { id, is_ready: false, awaits_replay: false, is_finishing: false, waiting, decoding }
    }

    fn hear(&mut self, sound: Sound, may_split: bool) -> bool {
        if self.is_finishing || self.awaits_replay {
            return true;
        }
        let has_room = self.waiting.iter().map(|(sound, _)| sound.len()).sum::<usize>() + sound.len() <= WAITING;
        if has_room {
            self.waiting.push_back((sound, may_split));
        }
        has_room
    }

    fn next(&mut self, speaker: u32, now: f64) -> Option<Order> {
        if !self.is_ready || self.decoding.is_some() {
            return None;
        }
        if self.is_finishing {
            self.is_ready = false;
            return Some(Order::Finish { stream: self.id });
        }
        let (sound, may_split) = self.waiting.pop_front()?;
        self.decoding = Some((now + DECODE_WITHIN, may_split));
        Some(Order::Decode { stream: self.id, speaker, sound })
    }
}

impl Speaker {
    fn new(now: f64, caption: i64) -> Self {
        Self {
            before: Sound::default(),
            sentence: Sound::default(),
            next_sentence: Sound::default(),
            language: Sound::default(),
            returning: Vec::new(),
            is_leaving: false,
            last_speech: None,
            last_input: now,
            next_silence: now + SILENCE_AFTER,
            selection: CaptionSelection::default(),
            listening: None,
            next_window: WINDOW,
            language_checks: 0,
            minimum_speech: 1.0,
            intended: None,
            loading: None,
            installed: None,
            using: None,
            stream: None,
            replaying: 0,
            finish_by: None,
            caption,
            committed: String::new(),
            partial: Vec::new(),
            has_end: false,
            has_sure_end: false,
            is_shown: false,
        }
    }

    fn oldest_sound(&self) -> Option<usize> {
        let waiting = self.stream.iter().flat_map(|stream| &stream.waiting).map(|(sound, _)| sound);
        let sounds = [&self.before, &self.sentence, &self.next_sentence, &self.language].into_iter().chain(waiting);
        sounds.filter_map(Sound::first).chain(self.returning.iter().map(|(sound, ..)| sound.start)).min()
    }

    fn uses(&self, model: u64) -> bool {
        [&self.loading, &self.installed, &self.using].into_iter().flatten().any(|pack| pack.model == model)
    }

    fn apply(&mut self, events: Vec<Recognized>) {
        for event in events {
            match event {
                Recognized::Commit(words) => {
                    for Word { text, join, .. } in &words {
                        add(&mut self.committed, text, *join);
                    }
                    self.partial.clear();
                }
                Recognized::Partial { open, tail } => {
                    let words = open.into_iter().chain(tail);
                    self.partial = words.map(|word| (word.text.into_owned(), word.join)).collect();
                }
                Recognized::EndOfTurn { probability, .. } => {
                    self.has_end = true;
                    self.has_sure_end |= probability > 0.5;
                }
                Recognized::Language(_) => {}
            }
        }
    }

    fn text(&self) -> String {
        let mut text = self.committed.clone();
        for (word, joins) in &self.partial {
            add(&mut text, word, *joins);
        }
        text
    }

    fn reset_words(&mut self) {
        self.committed.clear();
        self.partial.clear();
        (self.has_end, self.has_sure_end, self.is_shown) = (false, false, false);
    }
}

impl Captions {
    pub fn new(detects_language: bool, own_language: Option<String>, lines: usize) -> Self {
        Self {
            detects_language,
            own_language,
            lines,
            starting: None,
            models: Vec::new(),
            heard: BTreeMap::new(),
            speakers: BTreeMap::new(),
            shown: BTreeMap::new(),
            last_shown: Vec::new(),
            last_caption: 0,
            last_id: STARTING,
            now: 0.0,
            orders: Vec::new(),
            recalls: Vec::new(),
            has_failed: false,
        }
    }

    pub fn step(&mut self, event: Event, now: f64) -> Vec<Order> {
        if self.has_failed {
            return Vec::new();
        }
        self.now = now;
        self.handle(event);
        self.clean_up();
        self.orders.append(&mut self.recalls);
        take(&mut self.orders)
    }

    fn handle(&mut self, event: Event) -> Option<()> {
        match event {
            Event::Started(route) => self.start(route),
            Event::Heard { speaker, count, is_speaking } => self.hear(speaker, count, is_speaking),
            Event::Recalled { speaker, language, routing } => self.recall(speaker, language, routing?)?,
            Event::Identified { request, verdict, language, routing } => {
                self.identify(request, verdict, language, routing)?;
            }
            Event::Loaded { model, is_ready } => self.load(model, is_ready)?,
            Event::Ready { stream } => {
                let (key, stream) = self.stream(stream)?;
                stream.is_ready = true;
                self.pump(key)?;
            }
            Event::Suspended { stream } => {
                let (key, stream) = self.stream(stream)?;
                (stream.is_ready, stream.awaits_replay, stream.decoding) = (false, true, None);
                stream.waiting.clear();
                if stream.is_finishing {
                    self.complete(key, Vec::new())?;
                }
            }
            Event::Reconnected { stream } => {
                let (key, stream) = self.stream(stream)?;
                stream.is_ready = true;
                if stream.is_finishing {
                    self.complete(key, Vec::new())?;
                } else {
                    self.speakers.get_mut(&key)?.reset_words();
                    self.replay(key)?;
                }
            }
            Event::Failed { stream } => {
                let (key, _) = self.stream(stream)?;
                self.fail(key)?;
            }
            Event::Decoded { stream, events } => {
                let (key, stream) = self.stream(stream)?;
                let (_, may_split) = stream.decoding.take()?;
                self.decode(key, events, may_split)?;
            }
            Event::Finished { stream, events } => {
                let (key, stream) = self.stream(stream)?;
                if stream.is_finishing {
                    self.complete(key, events)?;
                }
            }
            Event::Tick => self.tick(),
        }
        Some(())
    }

    fn clean_up(&mut self) {
        let Self { speakers, models, heard, orders, recalls, .. } = self;
        models.retain(|model| {
            let is_used = !recalls.is_empty() || speakers.values().any(|speaker| speaker.uses(model.id));
            if !is_used {
                orders.push(Order::Unload { model: model.id });
            }
            is_used
        });
        heard.retain(|&key, heard| {
            let Some(speaker) = speakers.get(&key) else {
                orders.push(Order::Forget { speaker: key, until: None });
                return false;
            };
            let needed = speaker.oldest_sound().unwrap_or(heard.end);
            if needed - heard.start >= SECOND {
                heard.start = needed;
                orders.push(Order::Forget { speaker: key, until: Some(needed) });
            }
            true
        });
    }

    fn sound(&mut self, key: u32, count: usize) -> Range<usize> {
        let heard = self.heard.entry(key).or_default();
        heard.end += count;
        heard.end - count..heard.end
    }

    fn id(&mut self) -> u64 {
        self.last_id += 1;
        self.last_id
    }

    fn stream(&mut self, id: u64) -> Option<(u32, &mut Stream)> {
        self.speakers.iter_mut().find_map(|(&key, speaker)| {
            speaker.stream.as_mut().filter(|stream| stream.id == id).map(|stream| (key, stream))
        })
    }

    fn start(&mut self, mut route: Route) {
        if self.starting.is_some() {
            return;
        }
        route.variants.sort();
        self.starting = Some(Pack { route, model: STARTING });
        for key in self.keys(|speaker| speaker.last_speech.is_some()) {
            self.attach(key);
            self.check_language(key);
        }
    }

    fn keys(&self, wanted: impl Fn(&Speaker) -> bool) -> Vec<u32> {
        self.speakers.iter().filter(|(_, speaker)| wanted(speaker)).map(|(&key, _)| key).collect()
    }

    fn hear(&mut self, key: u32, count: usize, is_speaking: bool) {
        let sound = self.sound(key, count);
        match self.speakers.get_mut(&key).filter(|speaker| speaker.is_leaving) {
            Some(leaving) => {
                let room = RETURNING - leaving.returning.iter().map(|(sound, ..)| sound.len()).sum::<usize>();
                if room > 0 {
                    leaving.returning.push((sound.start..sound.end.min(sound.start + room), is_speaking, self.now));
                }
            }
            None => self.receive(key, sound, is_speaking, self.now),
        }
    }

    fn receive(&mut self, key: u32, sound: Range<usize>, is_speaking: bool, at: f64) {
        if !self.speakers.contains_key(&key) {
            if self.speakers.len() == MOST_SPEAKERS {
                return;
            }
            self.last_caption += 1;
            self.speakers.insert(key, Speaker::new(at, self.last_caption));
        }
        if let Some(speaker) = self.speakers.get_mut(&key) {
            (speaker.last_input, speaker.next_silence) = (at, at + SILENCE_AFTER);
            self.feed(key, sound, is_speaking, at);
        }
    }

    fn feed(&mut self, key: u32, sound: Range<usize>, is_speaking: bool, at: f64) -> Option<()> {
        let talking = self.speakers.values().filter(|speaker| speaker.last_speech.is_some()).count();
        let speaker = self.speakers.get_mut(&key)?;
        if speaker.last_speech.is_none() {
            if !is_speaking || talking >= MOST_TALKING {
                speaker.before.push(sound);
                speaker.before.keep_last(BEFORE_SPEECH);
                return None;
            }
            speaker.sentence = take(&mut speaker.before);
        }
        if is_speaking {
            speaker.last_speech = Some(at);
        }
        let mut is_heard = true;
        if speaker.finish_by.is_some() {
            speaker.next_sentence.push(sound.clone());
            speaker.next_sentence.keep_first(HISTORY);
        } else {
            speaker.sentence.push(sound.clone());
            speaker.sentence.keep_last(HISTORY);
            if speaker.stream.is_some() {
                is_heard = self.push(key, &Sound::from(sound.clone()), true)?;
            } else {
                self.attach(key);
            }
        }
        let speaker = self.speakers.get_mut(&key)?;
        if self.detects_language && speaker.language_checks < LANGUAGE_SECONDS.len() {
            speaker.language.push(sound);
            speaker.language.keep_first(HISTORY);
            self.check_language(key);
        }
        if !is_heard {
            return self.fail(key);
        }
        let speaker = self.speakers.get(&key)?;
        let has_paused = speaker.last_speech.is_some_and(|last| at - last >= PAUSE);
        if speaker.replaying == 0 && speaker.has_end && has_paused && speaker.partial.is_empty() {
            self.finish(key);
        }
        Some(())
    }

    fn attach(&mut self, key: u32) -> Option<()> {
        self.open(key, self.starting.clone()?)?;
        if self.detects_language {
            self.recalls.push(Order::Recall { speaker: key });
        }
        Some(())
    }

    fn recall(&mut self, key: u32, language: Option<&str>, routing: &Routing) -> Option<()> {
        let own = self.own_language.as_deref().filter(|_| key == 0);
        let current = &self.starting.as_ref()?.route;
        let route = routing.route_for(language.or(own)?, current, true).filter(|route| route != current)?;
        self.request(key, route)
    }

    fn replay(&mut self, key: u32) -> Option<()> {
        let speaker = self.speakers.get_mut(&key)?;
        speaker.stream.as_mut()?.awaits_replay = false;
        speaker.replaying = speaker.sentence.len().div_ceil(BATCH);
        let sentence = speaker.sentence.clone();
        self.push(key, &sentence, false).map(drop)
    }

    fn push(&mut self, key: u32, sound: &Sound, may_split: bool) -> Option<bool> {
        let stream = self.speakers.get_mut(&key)?.stream.as_mut()?;
        let mut parts = sound.parts(BATCH).into_iter();
        while let Some(part) = parts.next() {
            if !stream.hear(part, may_split && parts.len() == 0) {
                return Some(false);
            }
            self.orders.extend(stream.next(key, self.now));
        }
        Some(true)
    }

    fn pump(&mut self, key: u32) -> Option<()> {
        let order = self.speakers.get_mut(&key)?.stream.as_mut()?.next(key, self.now)?;
        self.orders.push(order);
        Some(())
    }

    fn check_language(&mut self, key: u32) -> Option<()> {
        let speaker = self.speakers.get(&key)?;
        let count = speaker.language.len();
        if self.starting.is_none() || speaker.listening.is_some() || count < speaker.next_window {
            return None;
        }
        let seconds = LANGUAGE_SECONDS.get(speaker.language_checks)?.max(speaker.minimum_speech);
        let (request, is_last) = (self.id(), count == HISTORY);
        let speaker = self.speakers.get_mut(&key)?;
        speaker.next_window = if is_last { usize::MAX } else { HISTORY.min(count + WINDOW) };
        speaker.listening = Some(Listening { request, is_last });
        self.orders.push(Order::Identify { request, speaker: key, sound: speaker.language.clone(), seconds });
        Some(())
    }

    fn identify(
        &mut self,
        request: u64,
        verdict: Option<Verdict>,
        language: Option<&str>,
        routing: Option<&Routing>,
    ) -> Option<()> {
        let is_asked = |speaker: &Speaker| speaker.listening.as_ref().is_some_and(|asked| asked.request == request);
        let key = self.keys(is_asked).pop()?;
        let speaker = self.speakers.get_mut(&key)?;
        let is_last = speaker.listening.take()?.is_last;
        if let Some(verdict) = verdict {
            speaker.minimum_speech = verdict.speech_seconds + 0.5;
            let is_known = routing.and_then(|routing| self.choose_language(key, verdict, language, routing)).is_some();
            let speaker = self.speakers.get_mut(&key)?;
            if is_known {
                let passed = LANGUAGE_SECONDS.iter().filter(|&&seconds| verdict.speech_seconds >= seconds).count();
                speaker.language_checks = speaker.language_checks.max(passed);
            }
        }
        let speaker = self.speakers.get_mut(&key)?;
        if is_last || speaker.minimum_speech > MOST_LANGUAGE_SECONDS {
            speaker.language_checks = LANGUAGE_SECONDS.len();
        }
        if speaker.language_checks == LANGUAGE_SECONDS.len() {
            speaker.language = Sound::default();
        }
        Some(())
    }

    fn choose_language(
        &mut self,
        key: u32,
        verdict: Verdict,
        remembered: Option<&str>,
        routing: &Routing,
    ) -> Option<()> {
        let speaker = self.speakers.get_mut(&key)?;
        let starting = self.starting.as_ref()?;
        let current = speaker.using.as_ref().unwrap_or(starting).route.clone();
        let route = speaker.selection.route(verdict, remembered, &current, routing, true)?;
        self.orders.push(Order::Remember { speaker: key, language: route.languages.first()?.clone() });
        if route == current {
            speaker.intended = Some(route);
            return Some(());
        }
        let known = [speaker.installed.as_ref(), Some(starting)].into_iter().flatten().find(|pack| pack.route == route);
        match known.cloned().filter(|_| speaker.finish_by.is_none()) {
            Some(pack) => {
                speaker.intended = Some(route);
                self.open(key, pack);
            }
            None => {
                self.request(key, route);
            }
        }
        Some(())
    }

    fn request(&mut self, key: u32, route: Route) -> Option<()> {
        let speaker = self.speakers.get_mut(&key)?;
        speaker.intended = Some(route.clone());
        if [&speaker.installed, &speaker.loading].into_iter().flatten().any(|pack| pack.route == route) {
            return Some(());
        }
        (speaker.installed, speaker.loading) = (None, None);
        let starting = self.starting.as_ref().filter(|pack| pack.route.key == route.key);
        let loaded = self.models.iter().find(|model| model.key == route.key);
        let (model, is_ready) = match (starting, loaded) {
            (Some(pack), _) => (pack.model, true),
            (None, Some(model)) => (model.id, model.ready_by.is_none()),
            (None, None) if self.models.len() == MOST_MODELS => return None,
            (None, None) => {
                let id = self.id();
                self.models.push(Model { id, key: route.key.clone(), ready_by: Some(self.now + LOAD_WITHIN) });
                self.orders.push(Order::Load { model: id, key: route.key.clone() });
                (id, false)
            }
        };
        let pack = Pack { route, model };
        if is_ready {
            return self.install(key, pack);
        }
        self.speakers.get_mut(&key)?.loading = Some(pack);
        Some(())
    }

    fn install(&mut self, key: u32, pack: Pack) -> Option<()> {
        let speaker = self.speakers.get_mut(&key)?;
        speaker.installed = Some(pack.clone());
        if speaker.intended.as_ref() == Some(&pack.route) && speaker.finish_by.is_none() {
            self.open(key, pack)?;
        }
        Some(())
    }

    fn load(&mut self, id: u64, is_ready: bool) -> Option<()> {
        let place = self.models.iter().position(|model| model.id == id)?;
        if is_ready {
            self.models[place].ready_by = None;
        } else {
            self.models.remove(place);
            self.orders.push(Order::Unload { model: id });
        }
        for key in self.keys(|speaker| speaker.loading.as_ref().is_some_and(|pack| pack.model == id)) {
            let pack = self.speakers.get_mut(&key)?.loading.take()?;
            if is_ready {
                self.install(key, pack);
            }
        }
        Some(())
    }

    fn open(&mut self, key: u32, pack: Pack) -> Option<()> {
        let id = self.id();
        let speaker = self.speakers.get_mut(&key)?;
        if let Some(old) = speaker.stream.replace(Stream::new(id)) {
            self.orders.push(Order::Close { stream: old.id });
        }
        let languages = pack.route.languages.clone();
        self.orders.push(Order::Open { stream: id, model: pack.model, languages });
        speaker.using = Some(pack);
        speaker.reset_words();
        self.replay(key)
    }

    fn fail(&mut self, key: u32) -> Option<()> {
        let speaker = self.speakers.get_mut(&key)?;
        if speaker.stream.as_ref()?.is_finishing {
            return self.complete(key, Vec::new());
        }
        let failed = speaker.using.as_ref()?.route.clone();
        match self.starting.clone().filter(|starting| starting.route != failed) {
            Some(starting) => {
                speaker.installed.take_if(|pack| pack.route == failed);
                self.open(key, starting)
            }
            None => {
                self.has_failed = true;
                self.orders.push(Order::Fail);
                None
            }
        }
    }

    fn decode(&mut self, key: u32, events: Vec<Recognized>, may_split: bool) -> Option<()> {
        let speaker = self.speakers.get_mut(&key)?;
        speaker.replaying = speaker.replaying.saturating_sub(1);
        speaker.apply(events);
        let text = self.show(key, false)?;
        let speaker = self.speakers.get(&key)?;
        let is_complete = speaker.has_sure_end && speaker.partial.is_empty();
        let is_full = speaker.sentence.len() >= HISTORY || is_long(&text) || is_complete;
        if may_split && is_full && !speaker.is_leaving {
            self.finish(key);
        }
        self.pump(key)
    }

    fn finish(&mut self, key: u32) -> Option<()> {
        let speaker = self.speakers.get_mut(&key)?;
        let stream = speaker.stream.as_mut().filter(|_| speaker.finish_by.is_none())?;
        speaker.finish_by = Some(self.now + FINISH_WITHIN);
        stream.is_finishing = true;
        speaker.next_sentence = Sound::default();
        for (sound, _) in stream.waiting.drain(..) {
            speaker.next_sentence.extend(sound.ranges().iter().cloned());
        }
        speaker.next_sentence.keep_first(HISTORY);
        self.pump(key)
    }

    fn complete(&mut self, key: u32, events: Vec<Recognized>) -> Option<()> {
        self.speakers.get_mut(&key)?.apply(events);
        self.show(key, true);
        let speaker = self.speakers.get_mut(&key)?;
        speaker.finish_by = None;
        if speaker.is_leaving {
            return self.leave(key);
        }
        speaker.sentence = take(&mut speaker.next_sentence);
        self.last_caption += 1;
        speaker.caption = self.last_caption;
        let known = [&speaker.installed, &self.starting].into_iter().flatten();
        let intended = known.into_iter().find(|pack| Some(&pack.route) == speaker.intended.as_ref());
        let pack = intended.or(speaker.using.as_ref())?.clone();
        self.open(key, pack)
    }

    fn retire(&mut self, key: u32) -> Option<()> {
        let speaker = self.speakers.get_mut(&key)?;
        if let Some(listening) = speaker.listening.take() {
            self.orders.push(Order::Ignore { request: listening.request });
        }
        (speaker.loading, speaker.installed, speaker.language) = (None, None, Sound::default());
        if speaker.stream.is_none() {
            return self.leave(key);
        }
        speaker.is_leaving = true;
        self.finish(key)
    }

    fn leave(&mut self, key: u32) -> Option<()> {
        let speaker = self.speakers.remove(&key)?;
        self.orders.extend(speaker.stream.map(|stream| Order::Close { stream: stream.id }));
        for (sound, is_speaking, at) in speaker.returning {
            self.receive(key, sound, is_speaking, at);
        }
        Some(())
    }

    fn tick(&mut self) {
        let is_late = |time: Option<f64>, now: f64| time.is_some_and(|time| time <= now);
        let now = self.now;
        let decodes_late = |speaker: &Speaker| {
            is_late(speaker.stream.as_ref().and_then(|stream| stream.decoding).map(|(time, _)| time), now)
        };
        for key in self.keys(decodes_late) {
            self.fail(key);
            if self.has_failed {
                return;
            }
        }
        let late: Vec<u64> =
            self.models.iter().filter(|model| is_late(model.ready_by, now)).map(|model| model.id).collect();
        for model in late {
            self.load(model, false);
        }
        for is_leaving in [true, false] {
            for key in self.keys(|speaker| speaker.is_leaving == is_leaving && is_late(speaker.finish_by, now)) {
                self.complete(key, Vec::new());
            }
        }
        for key in self.keys(|speaker| !speaker.is_leaving) {
            self.wait(key);
        }
        self.publish();
    }

    fn wait(&mut self, key: u32) -> Option<()> {
        let speaker = self.speakers.get_mut(&key)?;
        let is_quiet = speaker.last_speech.is_some_and(|last| self.now - last >= QUIET);
        if is_quiet || self.now - speaker.last_input > QUIET {
            if speaker.replaying == 0 {
                self.retire(key)?;
            }
        } else if speaker.last_speech.is_some() && self.now >= speaker.next_silence {
            speaker.next_silence = self.now + SILENCE_EVERY;
            let sound = self.sound(key, SILENCE);
            self.orders.push(Order::Silence { speaker: key });
            self.feed(key, sound, false, self.now)?;
        }
        Some(())
    }

    fn show(&mut self, key: u32, is_final: bool) -> Option<String> {
        let speaker = self.speakers.get_mut(&key)?;
        let text = speaker.text();
        let last = self.shown.get(&key).filter(|last| last.text == text);
        if !text.is_empty() && (!speaker.is_shown || last.is_none_or(|last| last.is_final != is_final)) {
            let at = last.filter(|_| speaker.is_shown).map_or(self.now, |last| last.at);
            speaker.is_shown = true;
            let caption = Caption { id: speaker.caption, speaker: key, text: text.clone(), at, is_final };
            self.shown.insert(key, caption);
            self.publish();
        }
        Some(text)
    }

    fn publish(&mut self) {
        self.shown.retain(|_, caption| self.now - caption.at <= ON_SCREEN);
        let mut visible: Vec<_> = self.shown.values().cloned().collect();
        visible.sort_by(|one, other| other.at.total_cmp(&one.at));
        visible.truncate(self.lines);
        if visible != self.last_shown {
            self.last_shown.clone_from(&visible);
            self.orders.push(Order::Show(visible));
        }
    }
}
