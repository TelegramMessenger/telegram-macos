use crate::{Routing, allows_download, should_refresh};
use std::collections::{BTreeMap, BTreeSet};
use std::mem::take;

const LANGUAGE_MODEL: &str = "tinylid";
const VOICE_MODEL: &str = "silero-vad";
const KEPT: usize = 2;
const PROGRESS_STEP: f64 = 0.01;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Model {
    pub key: String,
    pub id: i64,
    pub version: i32,
    pub bytes: i64,
    pub languages: Vec<String>,
    pub listed: Vec<String>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Installed {
    pub key: String,
    pub id: i64,
    pub has_file: bool,
}

/// What Swift knows when something happens: the clocks, the files and the choices of the person.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Surroundings {
    pub uptime: f64,
    pub date: f64,
    pub installed: Vec<Installed>,
    pub system_languages: Vec<String>,
    pub languages: Vec<String>,
    pub detects_language: bool,
    pub transcribes_voice: bool,
    pub is_paused: bool,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Catalog {
    pub models: Vec<Model>,
    pub listed_on: Option<f64>,
    pub is_of_this_build: bool,
    pub requested_on: Option<f64>,
    pub needs_refresh: bool,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Event<'a> {
    Account(bool),
    Network { is_connected: bool, is_wifi: bool },
    AutoDownload(bool),
    Selected { detected_before: bool },
    Wanted(&'a str),
    Paused(&'a str),
    Deleted,
    TimePassed,
    RefreshWanted,
    Listed { refresh: u64, models: Option<Vec<Model>> },
    Unlisted { refresh: u64 },
    Asked { waiter: u64, key: &'a str, is_explicit: bool, waits: bool },
    Left { waiter: u64 },
    Arrived { download: u64, bytes: i64 },
    Fetched { download: u64, is_whole: bool },
    Unpacked { download: u64, is_valid: bool },
    Stored { download: u64, is_stored: bool },
    Read { reading: u64, is_valid: bool },
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Order {
    Refresh(u64),
    StopRefresh,
    Adopt,
    Fetch { download: u64, key: String },
    StopFetch,
    Unpack { download: u64, key: String },
    Store { download: u64, key: String },
    Read { reading: u64, key: String },
    Keep(String),
    Release(String),
    Forget(String),
    DeleteAll,
    SetPaused(bool),
    Answer { waiter: u64, key: Option<String> },
    Progress,
    Publish,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum State {
    NotDownloaded,
    Downloading(f64),
    Paused(f64),
    Downloaded,
    UpdateAvailable,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Status {
    pub language: String,
    pub key: String,
    pub state: State,
    pub is_downloading: bool,
    pub is_given_up: bool,
}

struct Wish {
    key: String,
    is_explicit: bool,
    language: Option<String>,
}

struct Download {
    id: u64,
    wish: Wish,
    model: i64,
    size: i64,
    is_update: bool,
    bytes: i64,
    shown: f64,
    is_unpacking: bool,
}

struct Pause {
    language: String,
    progress: f64,
    model: i64,
}

pub struct Models {
    is_supported: bool,
    has_account: bool,
    is_connected: bool,
    is_wifi: bool,
    downloads_alone: bool,
    catalog: Catalog,
    around: Surroundings,
    requested_at: Option<f64>,
    refresh: Option<u64>,
    kept: Vec<String>,
    failed: BTreeSet<String>,
    wishes: Vec<Wish>,
    download: Option<Download>,
    paused: BTreeMap<String, Pause>,
    waiters: Vec<(u64, String)>,
    reading: BTreeMap<String, (u64, i64)>,
    last_id: u64,
    orders: Vec<Order>,
    is_changed: bool,
}

fn is_recognizer(key: &str) -> bool {
    key != LANGUAGE_MODEL && key != VOICE_MODEL
}

impl Catalog {
    fn model(&self, key: &str) -> Option<&Model> {
        self.models.iter().filter(|model| model.key == key).max_by_key(|model| model.version)
    }
}

impl Wish {
    fn join(&mut self, is_explicit: bool, language: Option<&str>) {
        self.is_explicit |= is_explicit;
        self.language = self.language.take().or(language.map(str::to_owned));
    }
}

impl Download {
    fn progress(&self) -> f64 {
        match self.size {
            _ if self.is_unpacking => 1.0,
            1.. => (self.bytes as f64 / self.size as f64).min(1.0),
            _ => 0.0,
        }
    }
}

impl Models {
    pub fn new(is_supported: bool, catalog: Catalog) -> Self {
        Self {
            is_supported,
            has_account: false,
            is_connected: false,
            is_wifi: false,
            downloads_alone: false,
            catalog,
            around: Surroundings::default(),
            requested_at: None,
            refresh: None,
            kept: Vec::new(),
            failed: BTreeSet::new(),
            wishes: Vec::new(),
            download: None,
            paused: BTreeMap::new(),
            waiters: Vec::new(),
            reading: BTreeMap::new(),
            last_id: 0,
            orders: Vec::new(),
            is_changed: false,
        }
    }

    pub fn look(&mut self, around: Surroundings) {
        self.around = around;
    }

    pub fn step(&mut self, event: Event) -> Vec<Order> {
        self.handle(event);
        if take(&mut self.is_changed) {
            self.orders.push(Order::Publish);
        }
        take(&mut self.orders)
    }

    pub fn is_available(&self) -> bool {
        let models = &self.catalog.models;
        self.is_supported
            && self.has_account
            && self.model(VOICE_MODEL).is_some()
            && models.iter().any(|model| is_recognizer(&model.key))
    }

    /// How much of what the captions in `key` need has arrived, while it is on its way.
    pub fn progress(&self, key: &str) -> Option<f64> {
        let download = self.download.as_ref().filter(|download| !download.is_unpacking && !download.is_update)?;
        if download.wish.key != key && download.wish.key != VOICE_MODEL {
            return None;
        }
        let size = |key| self.model(key).map_or(0, |model| model.bytes) as f64;
        let wanted = size(key) + size(VOICE_MODEL);
        let arrived = if self.has_file(VOICE_MODEL) { size(VOICE_MODEL) } else { 0.0 };
        Some(if wanted > 0.0 { ((arrived + download.bytes as f64) / wanted).min(1.0) } else { 0.0 })
    }

    pub fn has_downloads(&self) -> bool {
        !self.around.installed.is_empty() || self.download.is_some() || !self.paused.is_empty()
    }

    pub fn statuses(&self) -> Vec<Status> {
        let routing = self.routing();
        let is_current = |model: &&Model| {
            is_recognizer(&model.key) && self.model(&model.key).map(|current| current.id) == Some(model.id)
        };
        let mut languages: Vec<&String> = Vec::new();
        for language in self.catalog.models.iter().filter(is_current).flat_map(|model| &model.listed) {
            if !languages.contains(&language) {
                languages.push(language);
            }
        }
        let statuses = languages.into_iter().filter_map(|language| {
            let key = routing.as_ref()?.starting(&[language], false)?.key;
            let is_wished = |wish: &Wish| wish.key == key && wish.language.is_some();
            Some(Status {
                language: language.clone(),
                state: self.state(self.model(&key)?, language),
                is_downloading: self.download.iter().map(|download| &download.wish).chain(&self.wishes).any(is_wished),
                is_given_up: self.failed.contains(&key),
                key,
            })
        });
        statuses.collect()
    }

    fn state(&self, model: &Model, language: &str) -> State {
        let key = &model.key;
        let is_for_it = |wish: &Wish| wish.key == *key && wish.language.as_deref() == Some(language);
        if self.has_current(model) && self.has_file(VOICE_MODEL) {
            return State::Downloaded;
        }
        if let Some(download) = self.download.as_ref().filter(|download| is_for_it(&download.wish)) {
            return State::Downloading(download.progress());
        }
        if self.wishes.iter().any(is_for_it) {
            return State::Downloading(0.0);
        }
        match self.paused.get(key) {
            Some(pause) if pause.language == language && pause.model == model.id => State::Paused(pause.progress),
            _ if self.has_file(key) && !self.has_current(model) => State::UpdateAvailable,
            _ => State::NotDownloaded,
        }
    }

    fn handle(&mut self, event: Event) -> Option<()> {
        match event {
            Event::Account(has_account) => self.change_account(has_account),
            Event::Network { is_connected, is_wifi } => {
                (self.is_connected, self.is_wifi) = (is_connected, is_connected && is_wifi);
                self.check_downloads();
                self.refresh_if_needed();
            }
            Event::AutoDownload(is_on) => {
                self.downloads_alone = is_on;
                self.check_downloads();
            }
            Event::Selected { detected_before } => {
                if self.around.detects_language != detected_before {
                    self.set_paused(false);
                }
                self.download_alone();
            }
            Event::Wanted(language) => self.want(language)?,
            Event::Paused(language) => self.pause(language)?,
            Event::Deleted => self.delete(),
            Event::TimePassed => self.refresh_if_needed(),
            Event::RefreshWanted => self.refresh_soon(),
            Event::Listed { refresh, models } => {
                self.refresh.take_if(|asked| *asked == refresh)?;
                self.list(models);
            }
            Event::Unlisted { refresh } => drop(self.refresh.take_if(|asked| *asked == refresh)),
            Event::Asked { waiter, key, is_explicit, waits } => self.ask(waiter, key, is_explicit, waits),
            Event::Left { waiter } => {
                let place = self.waiters.iter().position(|(id, _)| *id == waiter)?;
                self.waiters.remove(place);
                self.orders.push(Order::Answer { waiter, key: None });
            }
            Event::Arrived { download, bytes } => {
                let download = self.download.as_mut().filter(|active| active.id == download && !active.is_unpacking)?;
                if download.bytes == bytes {
                    return None;
                }
                download.bytes = bytes;
                self.orders.push(Order::Progress);
                let progress = download.progress();
                if progress >= 1.0 || progress - download.shown >= PROGRESS_STEP {
                    download.shown = progress;
                    self.is_changed = true;
                }
            }
            Event::Fetched { download, is_whole } => {
                let active = self.download.as_mut().filter(|active| active.id == download)?;
                if is_whole {
                    active.is_unpacking = true;
                    let key = active.wish.key.clone();
                    self.orders.extend([Order::Progress, Order::Unpack { download, key }]);
                } else {
                    self.finish(false)?;
                }
            }
            Event::Unpacked { download, is_valid } => {
                let active = self.download.as_ref().filter(|active| active.id == download)?;
                let key = active.wish.key.clone();
                if is_valid {
                    self.orders.push(Order::Store { download, key });
                } else {
                    self.finish(false)?;
                }
            }
            Event::Stored { download, is_stored } => {
                self.download.as_ref().filter(|active| active.id == download)?;
                self.finish(is_stored)?;
            }
            Event::Read { reading, is_valid } => self.finish_reading(reading, is_valid)?,
        }
        Some(())
    }

    fn id(&mut self) -> u64 {
        self.last_id += 1;
        self.last_id
    }

    fn model(&self, key: &str) -> Option<&Model> {
        self.catalog.model(key)
    }

    fn installed(&self, key: &str) -> Option<i64> {
        self.around.installed.iter().find(|installed| installed.key == key).map(|installed| installed.id)
    }

    fn has_file(&self, key: &str) -> bool {
        self.around.installed.iter().any(|installed| installed.key == key && installed.has_file)
    }

    fn has_current(&self, model: &Model) -> bool {
        self.has_file(&model.key) && self.installed(&model.key) == Some(model.id)
    }

    fn routing(&self) -> Option<Routing> {
        let recognizers = self.catalog.models.iter().filter(|model| is_recognizer(&model.key));
        let groups: BTreeMap<_, _> = recognizers.map(|model| (model.key.clone(), model.languages.clone())).collect();
        let installed = self.around.installed.iter().filter(|installed| installed.has_file);
        Routing::new(
            groups.into_iter().collect(),
            installed.map(|installed| installed.key.clone()).collect(),
            Vec::new(),
        )
    }

    fn recognizer(&self, languages: &[String], fallback: bool) -> Option<String> {
        let languages: Vec<&str> = languages.iter().map(String::as_str).collect();
        Some(self.routing()?.starting(&languages, fallback)?.key)
    }

    fn allows(&self, is_update: bool, is_explicit: bool) -> bool {
        allows_download(self.is_connected, self.is_wifi, self.downloads_alone, is_update, is_explicit)
    }

    fn set_paused(&mut self, is_paused: bool) {
        if self.around.is_paused != is_paused {
            self.around.is_paused = is_paused;
            self.orders.push(Order::SetPaused(is_paused));
        }
    }

    fn change_account(&mut self, has_account: bool) {
        let was_refreshing = self.refresh.take().is_some();
        self.orders.push(Order::StopRefresh);
        self.stop_download();
        self.wishes.clear();
        self.paused.clear();
        self.answer_all(|_| true);
        (self.has_account, self.downloads_alone) = (has_account, false);
        self.catalog.needs_refresh |= has_account && was_refreshing;
        self.is_changed = true;
        self.refresh_if_needed();
    }

    fn refresh_soon(&mut self) {
        self.catalog.needs_refresh = true;
        self.refresh_if_needed();
    }

    fn refresh_if_needed(&mut self) {
        if !self.is_connected || !self.has_account || self.refresh.is_some() {
            return;
        }
        let Surroundings { uptime, date, .. } = self.around;
        let in_process = self.requested_at.map(|time| uptime - time);
        let since = in_process.or(self.catalog.requested_on.map(|time| date - time));
        let age = self.catalog.listed_on.map_or(f64::INFINITY, |time| date - time);
        let Catalog { is_of_this_build, needs_refresh, .. } = self.catalog;
        if should_refresh(since, in_process, age, self.is_available(), !is_of_this_build, needs_refresh) {
            let refresh = self.id();
            self.refresh = Some(refresh);
            self.catalog.needs_refresh = false;
            (self.requested_at, self.catalog.requested_on) = (Some(uptime), Some(date));
            self.orders.push(Order::Refresh(refresh));
        }
    }

    fn list(&mut self, models: Option<Vec<Model>>) {
        self.orders.push(Order::Adopt);
        let is_answered = models.is_some();
        self.catalog.models = models.unwrap_or_default();
        self.paused.retain(|key, pause| self.catalog.model(key).is_some_and(|model| model.id == pause.model));
        if is_answered {
            (self.catalog.listed_on, self.catalog.is_of_this_build) = (Some(self.around.date), true);
            self.failed.clear();
        }
        let is_gone =
            |download: &Download| self.model(&download.wish.key).is_none_or(|model| model.id != download.model);
        if self.download.as_ref().is_some_and(is_gone) {
            self.stop_download();
        }
        if !self.is_available() {
            self.wishes.clear();
            self.answer_all(|_| true);
        }
        self.is_changed = true;
        self.download_alone();
    }

    fn check_downloads(&mut self) {
        let is_refused = |download: &Download| !self.allows(download.is_update, download.wish.is_explicit);
        if self.download.as_ref().is_some_and(is_refused) {
            self.stop_download();
        }
        self.download_alone();
    }

    fn download_alone(&mut self) {
        if self.is_available() && self.is_connected && self.downloads_alone && !self.around.is_paused {
            if self.is_wifi {
                let old = |installed: &&Installed| {
                    self.model(&installed.key).is_none_or(|model| model.id != installed.id)
                        && !self.paused.contains_key(&installed.key)
                };
                let mut old: Vec<_> = self.around.installed.iter().filter(old).map(|one| one.key.clone()).collect();
                old.sort();
                for key in old {
                    self.wish(&key, false, None);
                }
            }
            let around = &self.around;
            let (detects_language, transcribes_voice) = (around.detects_language, around.transcribes_voice);
            let keys: Vec<_> = if detects_language {
                self.recognizer(&around.system_languages, true).into_iter().collect()
            } else {
                let choices = around.languages.chunks(1);
                choices.filter_map(|language| self.recognizer(language, false)).collect()
            };
            if detects_language || transcribes_voice {
                self.wish(LANGUAGE_MODEL, false, None);
            }
            for key in keys {
                if !self.paused.contains_key(&key) {
                    self.wish(&key, false, None);
                }
            }
        }
        self.start_next();
    }

    fn want(&mut self, language: &str) -> Option<()> {
        let key = self.recognizer(&[language.to_owned()], false).filter(|_| self.is_available())?;
        self.set_paused(false);
        self.wish(LANGUAGE_MODEL, !self.has_file(LANGUAGE_MODEL), None);
        self.wish(&key, true, Some(language));
        self.is_changed = true;
        self.start_next();
        Some(())
    }

    fn wish(&mut self, key: &str, is_explicit: bool, language: Option<&str>) {
        if is_recognizer(key) && !self.has_file(VOICE_MODEL) {
            self.wish(VOICE_MODEL, is_explicit, None);
        }
        if self.model(key).is_none_or(|model| self.has_current(model)) || self.failed.contains(key) {
            return;
        }
        self.paused.remove(key);
        let known = self.download.iter_mut().map(|download| &mut download.wish).chain(&mut self.wishes);
        match known.into_iter().find(|wish| wish.key == key) {
            Some(wish) => wish.join(is_explicit, language),
            None => self.wishes.push(Wish { key: key.into(), is_explicit, language: language.map(str::to_owned) }),
        }
    }

    fn start_next(&mut self) {
        if self.download.is_some() || !self.is_available() {
            return;
        }
        while !self.wishes.is_empty() {
            let has_voice = self.has_file(VOICE_MODEL);
            let voice = self.wishes.iter().position(|wish| !has_voice && wish.key == VOICE_MODEL);
            let next = voice.or_else(|| self.wishes.iter().position(|wish| wish.is_explicit)).unwrap_or(0);
            let wish = self.wishes.remove(next);
            let key = wish.key.clone();
            let Some(model) = self.model(&key).filter(|model| !self.has_current(model) && !self.failed.contains(&key))
            else {
                continue;
            };
            let is_update = self.has_file(&key);
            if self.allows(is_update, wish.is_explicit) && (has_voice || !is_recognizer(&key)) {
                let (model, size) = (model.id, model.bytes);
                let id = self.id();
                let (bytes, shown, is_unpacking) = (0, 0.0, false);
                self.download = Some(Download { id, wish, model, size, is_update, bytes, shown, is_unpacking });
                self.orders.push(Order::Fetch { download: id, key });
                self.is_changed = true;
                return;
            }
            self.answer(&key, false);
        }
    }

    fn stop_download(&mut self) {
        if let Some(download) = self.download.take() {
            self.orders.push(Order::StopFetch);
            self.answer(&download.wish.key, false);
        }
    }

    fn finish(&mut self, is_stored: bool) -> Option<()> {
        let key = self.download.take()?.wish.key;
        self.orders.push(Order::StopFetch);
        if is_stored {
            if key == VOICE_MODEL {
                let kept = take(&mut self.kept);
                let (recognizers, others) = kept.into_iter().partition(|key| is_recognizer(key));
                self.kept = others;
                self.orders.extend(Vec::into_iter(recognizers).map(Order::Release));
                self.reading.retain(|key, _| !is_recognizer(key));
                let mut waiting: Vec<_> = self.waiters.iter().map(|(_, key)| key.clone()).collect();
                waiting.retain(|key| is_recognizer(key));
                for key in waiting {
                    self.read(&key);
                }
            }
            self.keep(&key);
            self.answer(&key, true);
        } else {
            self.failed.insert(key.clone());
            self.catalog.needs_refresh = true;
            self.answer(&key, false);
            if key == VOICE_MODEL && !self.has_file(VOICE_MODEL) {
                self.answer_all(is_recognizer);
            }
            self.refresh_if_needed();
        }
        self.is_changed = true;
        self.start_next();
        Some(())
    }

    fn ask(&mut self, waiter: u64, key: &str, is_explicit: bool, waits: bool) {
        let is_known = self.is_available() && self.model(key).is_some();
        if !is_known || self.kept.iter().any(|kept| kept == key) {
            let key = is_known.then(|| key.to_owned());
            return self.orders.push(Order::Answer { waiter, key });
        }
        let has_voice = self.has_file(VOICE_MODEL) || !is_recognizer(key);
        let is_local = self.has_file(key) && has_voice;
        if is_explicit {
            self.set_paused(false);
        }
        let has_failed = self.failed.contains(key) || !has_voice && self.failed.contains(VOICE_MODEL);
        let can_come = waits && self.allows(false, is_explicit) && !has_failed;
        if is_local || can_come {
            self.waiters.push((waiter, key.into()));
        }
        if is_local {
            self.read(key);
        } else {
            self.wish(key, is_explicit, None);
            self.start_next();
            if !can_come {
                self.orders.push(Order::Answer { waiter, key: None });
            }
        }
    }

    fn read(&mut self, key: &str) {
        let Some(id) = self.installed(key).filter(|_| self.has_file(key) && !self.reading.contains_key(key)) else {
            return;
        };
        let reading = self.id();
        self.reading.insert(key.into(), (reading, id));
        self.orders.push(Order::Read { reading, key: key.into() });
    }

    fn finish_reading(&mut self, reading: u64, is_valid: bool) -> Option<()> {
        let (key, &(_, id)) = self.reading.iter().find(|(_, (asked, _))| *asked == reading)?;
        let key = key.clone();
        self.reading.remove(&key);
        if !self.is_available() {
            return None;
        }
        if self.installed(&key) != Some(id) {
            if !self.kept.contains(&key) {
                self.read(&key);
            }
        } else if is_valid {
            self.keep(&key);
            self.answer(&key, true);
        } else {
            self.around.installed.retain(|installed| installed.key != key);
            self.orders.push(Order::Forget(key.clone()));
            self.answer(&key, false);
            self.refresh_soon();
            self.is_changed = true;
        }
        Some(())
    }

    fn keep(&mut self, key: &str) {
        if key == VOICE_MODEL {
            return;
        }
        self.kept.retain(|kept| kept != key);
        self.kept.push(key.into());
        self.orders.push(Order::Keep(key.into()));
        if self.kept.iter().filter(|key| is_recognizer(key)).count() > KEPT
            && let Some(oldest) = self.kept.iter().position(|key| is_recognizer(key))
        {
            self.orders.push(Order::Release(self.kept.remove(oldest)));
        }
    }

    fn pause(&mut self, language: &str) -> Option<()> {
        let key = self.recognizer(&[language.to_owned()], false)?;
        if self.waiters.iter().any(|(_, waited)| *waited == key) {
            return None;
        }
        let pause = |progress, model| Pause { language: language.into(), progress, model };
        if let Some(download) = self.download.as_ref().filter(|download| download.wish.key == key) {
            if download.is_unpacking {
                return None;
            }
            self.paused.insert(key, pause(download.progress(), download.model));
            self.stop_download();
            self.start_next();
        } else if let Some(place) = self.wishes.iter().position(|wish| wish.key == key) {
            let model = self.model(&key)?.id;
            self.wishes.remove(place);
            self.paused.insert(key, pause(0.0, model));
        }
        self.is_changed = true;
        Some(())
    }

    fn delete(&mut self) {
        self.set_paused(true);
        self.around.installed.clear();
        for key in take(&mut self.kept) {
            self.orders.push(Order::Release(key));
        }
        self.wishes.clear();
        self.paused.clear();
        self.failed.clear();
        self.reading.clear();
        self.stop_download();
        self.answer_all(|_| true);
        self.orders.push(Order::DeleteAll);
        self.is_changed = true;
    }

    fn answer(&mut self, key: &str, is_found: bool) {
        for (waiter, _) in self.waiters.extract_if(.., |(_, waited)| waited == key) {
            self.orders.push(Order::Answer { waiter, key: is_found.then(|| key.to_owned()) });
        }
    }

    fn answer_all(&mut self, is_chosen: impl Fn(&str) -> bool) {
        for (waiter, _) in self.waiters.extract_if(.., |(_, key)| is_chosen(key)) {
            self.orders.push(Order::Answer { waiter, key: None });
        }
    }
}
