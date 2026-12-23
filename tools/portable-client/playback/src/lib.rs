#![forbid(unsafe_code)]

mod audio;
mod pictures;
mod store;
mod video;
mod webm;

use audio::Audio;
use pictures::{Gif, Sticker};
use re_mp4::{BoxHeader, BoxType, Error as Mp4Error, Mp4, box_start};
use safer_ffi::{prelude::*, slice};
use std::{
    collections::HashMap,
    io::{ErrorKind, Seek, SeekFrom},
    panic::{AssertUnwindSafe, catch_unwind},
    sync::{LazyLock, Mutex},
};
use store::{Missing, Reader, Store};
use video::{Frame, Video};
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

fn put(out: &mut Vec<u8>, value: u64) {
    out.extend_from_slice(&value.to_le_bytes());
}

fn is_mp4(store: &Store, head: &[u8]) -> Option<bool> {
    match head.get(4..8) {
        Some(b"ftyp") => return Some(true),
        Some(b"free") | Some(b"skip") | Some(b"wide") => {}
        _ => return Some(false),
    }
    const SKIP: u32 = u32::from_be_bytes(*b"skip");
    const MAX_PADDING_BOXES: usize = 8;
    let mut reader = Reader::new(store);
    for padding_count in 0..=MAX_PADDING_BOXES {
        let header = match BoxHeader::read(&mut reader) {
            Ok(header) => header,
            Err(Mp4Error::Io(error)) if error.kind() == ErrorKind::Other => return None,
            Err(_) => return Some(false),
        };
        match header.name {
            BoxType::FtypBox => return Some(true),
            BoxType::FreeBox | BoxType::WideBox | BoxType::UnknownBox(SKIP)
                if padding_count < MAX_PADDING_BOXES && header.size >= 8 => {}
            _ => return Some(false),
        }
        let Some(next) = box_start(&mut reader).ok()?.checked_add(header.size) else { return Some(false) };
        if next > store.size().saturating_sub(8) {
            return Some(false);
        }
        reader.seek(SeekFrom::Start(next)).ok()?;
    }
    Some(false)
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
        self.opened = Some(made?);
        Some(Ok(()))
    }

    fn read(&self) -> Option<Opened> {
        let head = self.store.range(0, self.store.size().min(12) as usize)?;
        let still = |picture| Some(Opened { picture: Some(picture), audio: None });
        if head.starts_with(&[0x1f, 0x8b]) {
            return still(Picture::Sticker(Box::new(Sticker::open(&self.store.whole(1 << 20)?, self.edge, self.fps)?)));
        }
        if head.starts_with(b"GIF8") {
            return still(Picture::Gif(Gif::open(&self.store.whole(MAX_WHOLE)?, self.edge)?));
        }
        if head.starts_with(&[0x1a, 0x45, 0xdf, 0xa3]) {
            return still(Picture::Webm(Box::new(Webm::open(&self.store.whole(webm::MAX_FILE)?, self.edge, self.fps)?)));
        }
        if is_mp4(&self.store, &head)? {
            let mp4 = Mp4::read(Reader::new(&self.store), self.store.size()).ok()?;
            let picture = Video::open(&mp4, self.edge, self.fps).map(|video| Picture::Video(Box::new(video)));
            let audio = Audio::track(&mp4);
            return (picture.is_some() || audio.is_some()).then_some(Opened { picture, audio });
        }
        self.store.whole(MAX_WHOLE)?;
        Some(Opened { picture: None, audio: Some(Audio::file(&self.store)?) })
    }
}

impl Opened {
    fn info(&self) -> Vec<u8> {
        let (size, length) = match &self.picture {
            Some(Picture::Sticker(sticker)) => (sticker.size, sticker.duration()),
            Some(Picture::Gif(gif)) => (gif.size, gif.duration),
            Some(Picture::Video(video)) => (video.size, video.duration),
            Some(Picture::Webm(webm)) => (webm.size, webm.duration),
            None => ((0, 0), 0),
        };
        let mut out = Vec::new();
        put(&mut out, size.0.into());
        put(&mut out, size.1.into());
        put(&mut out, if length > 0 { length } else { self.audio.as_ref().map_or(0, |audio| audio.duration) });
        put(&mut out, self.audio.is_some().into());
        out
    }

    fn frames(&mut self, store: &Store, from: u64, count: u32) -> Option<Reply> {
        let size = match self.picture.as_ref()? {
            Picture::Sticker(sticker) => sticker.size,
            Picture::Gif(gif) => gif.size,
            Picture::Video(video) => video.size,
            Picture::Webm(webm) => webm.size,
        };
        let bytes = size.0 as usize * size.1 as usize * 4;
        let count = (count.clamp(1, MAX_FRAMES) as usize).min(MAX_BATCH / bytes.max(1)).max(1);
        let (frames, ended) = match self.picture.as_mut()? {
            Picture::Sticker(sticker) => sticker.frames(from, count)?,
            Picture::Gif(gif) => gif.frames(from, count),
            Picture::Webm(webm) => webm.frames(from, count)?,
            Picture::Video(video) => match video.frames(store, from, count) {
                video::Step::Frames(frames, ended) => (frames, ended),
                video::Step::Missing => return store.missing().map(Reply::Missing),
                video::Step::Failed => return None,
            },
        };
        store.missing();
        Some(Reply::Done(pack(&frames, ended, bytes)?))
    }

    fn pcm(&mut self, store: &Store, from: u64, count: u32) -> Option<Reply> {
        let chunk = match self.audio.as_mut()?.chunk(store, from, count.clamp(1, MAX_PCM) as usize) {
            audio::Step::Chunk(chunk) => chunk,
            audio::Step::Missing => return store.missing().map(Reply::Missing),
        };
        store.missing();
        let mut out = Vec::with_capacity(32 + chunk.pcm.len() * 2);
        put(&mut out, chunk.start);
        put(&mut out, chunk.ended.into());
        put(&mut out, chunk.rate.into());
        put(&mut out, chunk.channels as u64);
        out.extend(chunk.pcm.iter().flat_map(|sample| sample.to_le_bytes()));
        Some(Reply::Done(out))
    }
}

fn pack(frames: &[Frame], ended: bool, bytes: usize) -> Option<Vec<u8>> {
    let mut out = Vec::with_capacity(16 + frames.len() * (bytes + 8));
    put(&mut out, ended.into());
    put(&mut out, frames.len() as u64);
    for frame in frames {
        put(&mut out, frame.start);
    }
    for frame in frames {
        if frame.pixels.len() != bytes {
            return None;
        }
        out.extend_from_slice(&frame.pixels);
    }
    Some(out)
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
        if command == 1 {
            let (size, edge, fps) = (input.u64()?, input.u32()?, input.u32()?);
            if size == 0 || !(1..=MAX_EDGE).contains(&edge) || !(1..=60).contains(&fps) || self.players.len() >= MAX_PLAYERS {
                return None;
            }
            self.players.insert(id, Player { store: Store::new(size), edge, fps, opened: None });
        }
        if command == 6 {
            self.players.remove(&id);
            return Some(Reply::Done(Vec::new()));
        }
        let player = self.players.get_mut(&id)?;
        if command == 2 {
            let offset = input.u64()?;
            return player.store.provide(offset, input.0).then(|| Reply::Done(Vec::new()));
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
    let mut out = Vec::new();
    match reply {
        Reply::Done(body) => {
            put(&mut out, 0);
            out.extend(body);
        }
        Reply::Missing(missing) => {
            put(&mut out, 1);
            put(&mut out, missing.offset);
            put(&mut out, missing.length);
        }
    }
    Some(out)
}

#[ffi_export]
fn client_playback_answer(request: Option<slice::Ref<'_, u8>>) -> u64 {
    let reply = request.and_then(|request| answer(&request)).unwrap_or_default();
    let count = reply.len() as u64;
    REGISTRY.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).reply = reply;
    count
}

#[ffi_export]
fn client_playback_take(out: Option<slice::Mut<'_, u8>>) -> bool {
    let reply = std::mem::take(&mut REGISTRY.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).reply);
    out.is_some_and(|mut out| {
        let fits = out.len() == reply.len();
        if fits {
            out.copy_from_slice(&reply);
        }
        fits
    })
}


#[cfg(test)]
mod tests {
    use super::*;
    use store::BLOCK;

    #[test]
    fn follows_extended_mp4_padding_without_fetching_its_payload() {
        let padding_size = 2 * BLOCK;
        let ftyp = b"\0\0\0\x10ftypisom\0\0\0\0";
        let store = Store::new(padding_size + ftyp.len() as u64);
        let mut first_block = vec![0; BLOCK as usize];
        first_block[..8].copy_from_slice(b"\0\0\0\x01free");
        first_block[8..16].copy_from_slice(&padding_size.to_be_bytes());
        assert!(store.provide(0, &first_block));
        assert_eq!(is_mp4(&store, &first_block[..12]), None);
        assert_eq!(store.missing(), Some(Missing { offset: padding_size, length: ftyp.len() as u64 }));
        assert!(store.provide(padding_size, ftyp));
        assert_eq!(is_mp4(&store, &first_block[..12]), Some(true));
    }
}
