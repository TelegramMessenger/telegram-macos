use crate::file::{MovieFile, Packet};
use crate::format::TrackFormat;
use crate::timeline::{REORDER_PROBE_COUNT, Timeline};
use std::collections::VecDeque;
use std::path::{Path, PathBuf};

const SOUND_PACKET: i64 = 1024;
const HELD_SOUNDS: usize = 3;
const BASELINE_PROFILE: u8 = 66;
const REORDERED_PICTURES: i64 = 2;
const LONGEST_RESERVE: f64 = 3600.0;
const RESERVED_RATE: f64 = 60.0;
const GROWING_RESERVED_RATE: f64 = 240.0;

#[derive(Clone, Copy, Debug)]
pub struct Settings {
    pub width: i64,
    pub height: i64,
    pub timescale: i32,
    pub frame_rate: f64,
    pub seconds: f64,
    pub grows: bool,
    pub sound_rate: i64,
    pub channels: i64,
    pub bit_rate: i64,
}

#[derive(Clone, Copy, Debug)]
pub enum Item<'a> {
    Configuration(&'a [u8]),
    Picture { time: i64, is_keyframe: bool, data: &'a [u8] },
    Sound { time: i64, until: i64, data: &'a [u8] },
    SoundEnd { time: i64 },
}

#[derive(Debug)]
struct Picture {
    time: i64,
    is_keyframe: bool,
    data: Vec<u8>,
}

#[derive(Debug)]
struct Sound {
    time: i64,
    duration: i64,
    data: Vec<u8>,
}

#[derive(Debug)]
pub struct MovieWriter {
    path: PathBuf,
    settings: Settings,
    timeline: Timeline,
    configuration: Vec<u8>,
    file: Option<MovieFile>,
    pictures: Vec<Picture>,
    last_picture: Option<Picture>,
    sounds: Vec<Sound>,
    tail: VecDeque<Sound>,
    is_failed: bool,
}

impl MovieWriter {
    pub fn new(path: PathBuf, settings: Settings) -> Self {
        Self {
            path,
            settings,
            timeline: Timeline::new(settings.timescale, settings.frame_rate),
            configuration: Vec::new(),
            file: None,
            pictures: Vec::new(),
            last_picture: None,
            sounds: Vec::new(),
            tail: VecDeque::new(),
            is_failed: false,
        }
    }

    pub fn sizes(&self) -> Option<(i64, i64)> {
        self.file.as_ref().map(|file| (file.written_size(), file.header_size()))
    }

    pub fn add(&mut self, item: Item) -> bool {
        self.is_failed = self.is_failed || self.take(item).is_none();
        !self.is_failed
    }

    pub fn finish(&mut self, end: i64, destination: Option<&Path>) -> bool {
        let is_finished = !self.is_failed && self.close(end, destination).is_some();
        self.is_failed = true;
        is_finished
    }

    fn take(&mut self, item: Item) -> Option<()> {
        match item {
            Item::Configuration(configuration) => self.configuration = configuration.to_vec(),
            Item::Picture { time, is_keyframe, data } => {
                let picture = Picture { time, is_keyframe, data: data.to_vec() };
                if self.file.is_some() {
                    return self.show(picture);
                }
                self.pictures.push(picture);
                if self.pictures.len() >= REORDER_PROBE_COUNT {
                    return self.open();
                }
            }
            Item::Sound { time, until, data } => {
                self.tail.push_back(Sound { time, duration: SOUND_PACKET, data: data.to_vec() });
                while self.tail.len() > HELD_SOUNDS && self.tail[0].time.saturating_add(SOUND_PACKET) <= until {
                    let sound = self.tail.pop_front()?;
                    self.hear(sound)?;
                }
            }
            Item::SoundEnd { time } => {
                for mut sound in std::mem::take(&mut self.tail).into_iter().filter(|sound| sound.time < time) {
                    sound.duration = SOUND_PACKET.min(time.saturating_sub(sound.time));
                    self.hear(sound)?;
                }
            }
        }
        Some(())
    }

    fn close(&mut self, end: i64, destination: Option<&Path>) -> Option<()> {
        if self.file.is_none() {
            self.open()?;
        }
        let last = self.last_picture.take()?;
        let duration = end.saturating_sub(last.time).max(1);
        self.write(&last, duration)?;
        self.file.as_mut()?.finish(destination).then_some(())
    }

    fn open(&mut self) -> Option<()> {
        let Settings { width, height, timescale, seconds, grows, sound_rate, channels, bit_rate, .. } = self.settings;
        let depth = if self.configuration.get(1) == Some(&BASELINE_PROFILE) { 0 } else { REORDERED_PICTURES };
        let times = self.pictures.iter().map(|picture| picture.time).collect::<Vec<_>>();
        self.timeline.resolve(&times, depth);
        let seconds = if seconds.is_finite() { seconds.clamp(0.0, LONGEST_RESERVE) } else { 0.0 };
        let rate = if grows { GROWING_RESERVED_RATE } else { RESERVED_RATE };
        let reserved = Timeline::reserved_header_size(seconds, rate, sound_rate);
        let video = TrackFormat::h264(width, height, timescale.into(), &self.configuration)?;
        let configuration = Timeline::aac_decoder_configuration(sound_rate, channels);
        let audio = match channels {
            0 => None,
            _ => Some(TrackFormat::aac(sound_rate, channels, bit_rate, &configuration)?),
        };
        self.file = Some(MovieFile::create(&self.path, reserved, video, audio)?);
        for picture in std::mem::take(&mut self.pictures) {
            self.show(picture)?;
        }
        for sound in std::mem::take(&mut self.sounds) {
            self.hear(sound)?;
        }
        Some(())
    }

    fn show(&mut self, picture: Picture) -> Option<()> {
        match self.last_picture.replace(picture) {
            Some(previous) => self.write(&previous, 0),
            None => Some(()),
        }
    }

    fn write(&mut self, picture: &Picture, duration: i64) -> Option<()> {
        let &Picture { time, is_keyframe, ref data } = picture;
        let decode_time = self.timeline.decode_time(time);
        self.file.as_mut()?.add_picture(&Packet { data, time, decode_time, duration, is_keyframe }).then_some(())
    }

    fn hear(&mut self, sound: Sound) -> Option<()> {
        let Some(file) = &mut self.file else {
            self.sounds.push(sound);
            return Some(());
        };
        let Sound { time, duration, ref data } = sound;
        file.add_sound(&Packet { data, time, decode_time: time, duration, is_keyframe: true }).then_some(())
    }
}
