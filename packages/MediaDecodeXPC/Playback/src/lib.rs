#![forbid(unsafe_code)]

mod audio;
mod boxes;
mod colour;
mod edits;
mod files;
pub mod films;
mod gifs;
mod opus;
mod pictures;
mod store;
mod upload;
mod video;
mod webm;

use audio::Audio;
use gifs::Gif;
use pictures::Sticker;
use safer_ffi::{prelude::*, slice};
use std::{
    collections::HashMap,
    panic::{AssertUnwindSafe, catch_unwind},
    sync::{LazyLock, Mutex},
};
use store::{Missing, Store};
use video::{Video, halves};
use webm::Webm;

const MAX_PLAYERS: usize = 64;
const MAX_WHOLE: u64 = 40 << 20;
const MAX_FRAMES: u32 = 32;
const MAX_BATCH: usize = 24 << 20;
const MAX_PCM: u32 = 96_000;
const MAX_EDGE: u32 = 1280;

enum Picture {
    Sticker(Box<Sticker>),
    Gif(Gif),
    Video(Box<Video>),
    Webm(Box<Webm>),
}

struct Opened {
    picture: Option<Picture>,
    audio: Option<Audio>,
}

struct Player {
    store: Store,
    edge: u32,
    fps: u32,
    opened: Option<Opened>,
    checked: boxes::Total,
    tape: Vec<u8>,
}

enum Reply {
    Done(Vec<u8>),
    Missing(Missing),
}

struct Input<'a>(&'a [u8]);

impl Input<'_> {
    fn u32(&mut self) -> Option<u32> {
        let (value, rest) = self.0.split_first_chunk()?;
        self.0 = rest;
        Some(u32::from_le_bytes(*value))
    }

    fn u64(&mut self) -> Option<u64> {
        let (value, rest) = self.0.split_first_chunk()?;
        self.0 = rest;
        Some(u64::from_le_bytes(*value))
    }
}

pub(crate) fn put(out: &mut Vec<u8>, value: u64) {
    out.extend_from_slice(&value.to_le_bytes());
}

pub(crate) fn start_reply(capacity: usize) -> Vec<u8> {
    let mut out = Vec::with_capacity(8 + capacity);
    put(&mut out, 0);
    out
}

impl Player {
    fn open(&mut self) -> Option<Result<(), Missing>> {
        if self.opened.is_some() {
            return Some(Ok(()));
        }
        let made = self.read();
        if let Some(missing) = self.store.missing() {
            return Some(Err(missing));
        }
        let made = made?;
        self.tape = Vec::new();
        if made.has_whole_file() {
            self.store.clear();
        }
        self.opened = Some(made);
        Some(Ok(()))
    }

    fn read(&mut self) -> Option<Opened> {
        let head = self.store.range(0, self.store.size().min(12) as usize)?;
        let still = |picture| Some(Opened { picture: Some(picture), audio: None });
        if head.starts_with(&[0x1f, 0x8b]) {
            return still(Picture::Sticker(Box::new(Sticker::open(&self.store.whole(1 << 20)?, self.edge, self.fps)?)));
        }
        if head.starts_with(b"GIF8") {
            return still(Picture::Gif(Gif::open(self.store.whole(MAX_WHOLE)?, self.edge)?));
        }
        if head.starts_with(&[0x1a, 0x45, 0xdf, 0xa3]) {
            return still(Picture::Webm(Box::new(Webm::open(self.store.whole(webm::MAX_FILE)?, self.edge, self.fps)?)));
        }
        if head.get(4..8) == Some(b"ftyp") {
            let mp4 = store::movie(&self.store, &mut self.checked, &mut self.tape)?;
            let picture = Video::open(&mp4, self.edge, self.fps).map(|video| Picture::Video(Box::new(video)));
            let audio = Audio::track(&mp4).or_else(|| Audio::other(&mp4, &self.store));
            return (picture.is_some() || audio.is_some()).then_some(Opened { picture, audio });
        }
        Some(Opened { picture: None, audio: Some(Audio::file(&self.store)?) })
    }
}

impl Opened {
    fn has_whole_file(&self) -> bool {
        matches!(self.picture, Some(Picture::Sticker(_) | Picture::Gif(_) | Picture::Webm(_)))
    }

    fn info(&self) -> Vec<u8> {
        let (size, length) = match &self.picture {
            Some(Picture::Sticker(sticker)) => (sticker.size, sticker.duration()),
            Some(Picture::Gif(gif)) => (gif.size, gif.duration),
            Some(Picture::Video(video)) => (video.size, video.duration),
            Some(Picture::Webm(webm)) => (webm.size, webm.duration),
            None => ((0, 0), 0),
        };
        let mut out = start_reply(32);
        put(&mut out, size.0.into());
        put(&mut out, size.1.into());
        put(&mut out, if length > 0 { length } else { self.audio.as_ref().map_or(0, |audio| audio.duration) });
        put(&mut out, self.audio.is_some().into());
        put(&mut out, match &self.picture {
            Some(Picture::Video(video)) => 1 | u64::from(video.is_hd) << 1 | u64::from(video.is_full) << 2 | u64::from(video.turn) << 3,
            _ => 0,
        });
        out
    }

    fn frames(&mut self, store: &Store, from: u64, count: u32) -> Option<Reply> {
        let area = |size: (u32, u32)| size.0 as usize * size.1 as usize;
        let bytes = match self.picture.as_ref()? {
            Picture::Sticker(sticker) => area(sticker.size) * 4,
            Picture::Gif(gif) => area(gif.size) * 4,
            Picture::Video(video) => area(video.size) + area(halves(video.size)) * 2,
            Picture::Webm(webm) => area(webm.size) * 4,
        };
        let count = (count.clamp(1, MAX_FRAMES) as usize).min(MAX_BATCH / bytes.max(1)).max(1);
        let out = match self.picture.as_mut()? {
            Picture::Sticker(sticker) => sticker.write_frames(from, count)?,
            Picture::Gif(gif) => gif.write_frames(from, count, bytes),
            Picture::Webm(webm) => webm.write_frames(from, Batch::new(count.min(webm.remaining(from)).max(1), bytes))?,
            Picture::Video(video) => match video.write_frames(store, from, Batch::new(count, bytes)) {
                video::Step::Frames(out) => out,
                video::Step::Missing => return store.missing().map(Reply::Missing),
                video::Step::Failed => return None,
            },
        };
        store.missing();
        Some(Reply::Done(out))
    }

    fn pcm(&mut self, store: &Store, from: u64, count: u32) -> Option<Reply> {
        let out = match self.audio.as_mut()?.write_chunk(store, from, count.clamp(1, MAX_PCM) as usize) {
            audio::Step::Reply(out) => out,
            audio::Step::Missing => return store.missing().map(Reply::Missing),
            audio::Step::Failed => return None,
        };
        store.missing();
        Some(Reply::Done(out))
    }
}

struct Batch {
    out: Vec<u8>,
    count: usize,
    limit: usize,
    bytes: usize,
}

impl Batch {
    fn new(limit: usize, bytes: usize) -> Self {
        let mut out = start_reply(16 + limit * (bytes + 8));
        out.resize(24 + 8 * limit, 0);
        Self { out, count: 0, limit, bytes }
    }

    fn push(&mut self, start: u64) -> &mut Vec<u8> {
        let at = 24 + self.count * 8;
        self.out[at..at + 8].copy_from_slice(&start.to_le_bytes());
        self.count += 1;
        &mut self.out
    }

    fn finish(mut self, ended: bool) -> Vec<u8> {
        self.out[8..16].copy_from_slice(&u64::from(ended).to_le_bytes());
        self.out[16..24].copy_from_slice(&(self.count as u64).to_le_bytes());
        if self.count == 0 {
            self.out.truncate(24);
        } else if self.count < self.limit {
            self.out.drain(24 + self.count * 8..24 + self.limit * 8);
        }
        self.out
    }
}

#[derive(Default)]
struct Registry {
    players: HashMap<u64, Player>,
    reply: Vec<u8>,
}

static REGISTRY: LazyLock<Mutex<Registry>> = LazyLock::new(Default::default);

impl Registry {
    fn answer(&mut self, request: &[u8]) -> Option<Reply> {
        let mut input = Input(request);
        let (command, id) = (input.u64()?, input.u64()?);
        if command == 7 {
            let size = input.u64()?;
            if !input.0.is_empty() || !(1..=4 << 30).contains(&size) {
                return None;
            }
            if !self.players.contains_key(&id) && self.players.len() >= MAX_PLAYERS {
                return None;
            }
            let player = self.players.entry(id).or_insert_with(|| Player { store: Store::new(size), edge: 320, fps: 1, opened: None, checked: Default::default(), tape: Vec::new() });
            if player.store.size() != size || player.opened.is_some() {
                return None;
            }
            let reply = upload::inspect(&player.store);
            return player.store.missing().map(Reply::Missing).or_else(|| reply.map(Reply::Done));
        }
        if command == 1 {
            let (size, edge, fps) = (input.u64()?, input.u32()?, input.u32()?);
            if size == 0 || !(1..=MAX_EDGE).contains(&edge) || !(1..=60).contains(&fps) || self.players.len() >= MAX_PLAYERS {
                return None;
            }
            self.players.insert(id, Player { store: Store::new(size), edge, fps, opened: None, checked: Default::default(), tape: Vec::new() });
        }
        if command == 6 {
            self.players.remove(&id);
            return Some(Reply::Done(start_reply(0)));
        }
        let player = self.players.get_mut(&id)?;
        if command == 2 {
            let offset = input.u64()?;
            return player.store.provide(offset, input.0).then(|| Reply::Done(start_reply(0)));
        }
        if let Err(missing) = player.open()? {
            return Some(Reply::Missing(missing));
        }
        let opened = player.opened.as_mut()?;
        match command {
            1 | 3 => Some(Reply::Done(opened.info())),
            4 => opened.frames(&player.store, input.u64()?, input.u32()?),
            5 => opened.pcm(&player.store, input.u64()?, input.u32()?),
            _ => None,
        }
    }
}

pub fn answer(request: &[u8]) -> Option<Vec<u8>> {
    let mut registry = REGISTRY.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    let reply = catch_unwind(AssertUnwindSafe(|| registry.answer(request))).ok().flatten()?;
    Some(match reply {
        Reply::Done(out) => out,
        Reply::Missing(missing) => {
            let mut out = Vec::with_capacity(24);
            put(&mut out, 1);
            put(&mut out, missing.offset);
            put(&mut out, missing.length);
            out
        }
    })
}

pub fn inspect(request: &[u8]) -> Option<Vec<u8>> {
    catch_unwind(|| files::inspect(request)).ok().flatten()
}

fn keep(reply: Option<Vec<u8>>) -> u64 {
    let reply = reply.unwrap_or_default();
    let count = reply.len() as u64;
    REGISTRY.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).reply = reply;
    count
}

#[ffi_export]
fn media_playback_answer(request: Option<slice::Ref<'_, u8>>) -> u64 {
    keep(request.and_then(|request| answer(&request)))
}

#[ffi_export]
fn media_playback_inspect(request: Option<slice::Ref<'_, u8>>) -> u64 {
    keep(request.and_then(|request| inspect(&request)))
}

#[ffi_export]
fn media_film_answer(request: Option<slice::Ref<'_, u8>>) -> u64 {
    request.map_or(0, |request| films::keep(&request))
}

#[ffi_export]
fn media_film_take(id: u64, out: Option<slice::Mut<'_, u8>>) -> bool {
    out.is_some_and(|mut out| films::take(id, &mut out))
}

#[ffi_export]
fn media_playback_take(out: Option<slice::Mut<'_, u8>>) -> bool {
    let reply = std::mem::take(&mut REGISTRY.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).reply);
    out.is_some_and(|mut out| {
        let fits = out.len() == reply.len();
        if fits {
            out.copy_from_slice(&reply);
        }
        fits
    })
}
