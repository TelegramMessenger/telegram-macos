use crate::boxes::{file_type, free_space, media_prefix, movie};
use crate::format::TrackFormat;
use crate::output::Output;
use crate::track::{Sample, Track};
use std::collections::VecDeque;
use std::path::Path;

const CHUNK_SECONDS: f64 = 0.5;
const LONGEST_WAIT: f64 = 10.0;
const BUFFER_SIZE: usize = 64 * 1024;
const LATEST_TIME: u64 = 1 << 46;
const LARGEST_FILE: i64 = 1 << 40;
const LARGEST_NUMBER: i64 = i32::MAX as i64;
const LATEST_END: i64 = u32::MAX as i64;
const BOX_SIZE: i64 = 8;

#[derive(Clone, Copy, Debug)]
pub struct Packet<'a> {
    pub data: &'a [u8],
    pub time: i64,
    pub decode_time: i64,
    pub duration: i64,
    pub is_keyframe: bool,
}

#[derive(Clone, Copy, Debug)]
struct Timing {
    seconds: f64,
    decode_time: i64,
    display_delay: i32,
    duration: i64,
    size: usize,
    is_keyframe: bool,
}

#[derive(Debug)]
struct Lane {
    track: Track,
    tick: f64,
    last_time: Option<i64>,
    timings: VecDeque<Timing>,
    bytes: Vec<u8>,
}

impl Lane {
    fn new(format: TrackFormat) -> Self {
        let tick = 1.0 / f64::from(format.timescale());
        Self { track: Track::new(format), tick, last_time: None, timings: VecDeque::new(), bytes: Vec::new() }
    }

    fn take(&mut self, packet: &Packet) -> Option<()> {
        let is_early = |time: i64| time.unsigned_abs() < LATEST_TIME;
        let numbers = 0..=LARGEST_NUMBER;
        let delay = packet.time.checked_sub(packet.decode_time).filter(|delay| numbers.contains(delay))?;
        let follows = self.last_time.is_none_or(|last| {
            packet.decode_time.checked_sub(last).is_some_and(|gap| (1..=LARGEST_NUMBER).contains(&gap))
        });
        let fits = packet.duration <= LARGEST_NUMBER && packet.data.len() <= i32::MAX as usize;
        if !is_early(packet.time) || !is_early(packet.decode_time) || !follows || !fits {
            return None;
        }
        self.last_time = Some(packet.decode_time);
        self.bytes.extend_from_slice(packet.data);
        self.timings.push_back(Timing {
            seconds: packet.decode_time as f64 * self.tick,
            decode_time: packet.decode_time,
            display_delay: delay as i32,
            duration: packet.duration.max(0),
            size: packet.data.len(),
            is_keyframe: packet.is_keyframe,
        });
        Some(())
    }
}

#[derive(Debug)]
pub struct MovieFile {
    output: Output,
    start: i64,
    reserved: i64,
    header_size: i64,
    written: i64,
    lanes: Vec<Lane>,
    chunk_end: f64,
    buffer: Vec<u8>,
    is_open: bool,
    is_saved: bool,
}

impl MovieFile {
    pub fn create(path: &Path, reserved: i64, video: TrackFormat, audio: Option<TrackFormat>) -> Option<Self> {
        let (file_type, prefix) = (file_type(), media_prefix(0));
        if !(0..=LARGEST_NUMBER).contains(&reserved)
            || !video.is_video()
            || audio.as_ref().is_some_and(TrackFormat::is_video)
        {
            return None;
        }
        let start = file_type.len() as i64;
        let header_size = start + reserved + prefix.len() as i64;
        let mut file = Self {
            output: Output::create(path)?,
            start,
            reserved,
            header_size,
            written: header_size,
            lanes: [Some(video), audio].into_iter().flatten().map(Lane::new).collect(),
            chunk_end: CHUNK_SECONDS,
            buffer: Vec::new(),
            is_open: true,
            is_saved: false,
        };
        (file.put(&file_type, 0) && file.put(&prefix, start + reserved)).then_some(file)
    }

    pub fn header_size(&self) -> i64 {
        self.header_size
    }

    pub fn written_size(&self) -> i64 {
        self.written
    }

    pub fn add_picture(&mut self, packet: &Packet) -> bool {
        self.add(0, packet)
    }

    pub fn add_sound(&mut self, packet: &Packet) -> bool {
        self.add(1, packet)
    }

    pub fn finish(&mut self, destination: Option<&Path>) -> bool {
        if !self.is_open {
            return false;
        }
        self.is_saved = self.is_open && self.write_rest() && self.output.save(destination);
        self.is_open = false;
        self.is_saved
    }

    fn add(&mut self, lane: usize, packet: &Packet) -> bool {
        self.is_open = self.is_open
            && self.lanes.get_mut(lane).and_then(|lane| lane.take(packet)).is_some()
            && self.write_chunks(false);
        self.is_open
    }

    fn write_rest(&mut self) -> bool {
        if !self.write_chunks(true) || !self.flush() {
            return false;
        }
        let tracks = self.lanes.iter().map(|lane| &lane.track).collect::<Vec<_>>();
        if !tracks.iter().all(|track| (0..=LATEST_END).contains(&track.end_milliseconds())) {
            return false;
        }
        let movie = movie(&tracks);
        let size = movie.len() as i64;
        let (header, taken) = if size + BOX_SIZE <= self.reserved { (self.start, size) } else { (self.written, 0) };
        self.reserved >= BOX_SIZE
            && self.put(&media_prefix(self.written - self.header_size), self.start + self.reserved)
            && self.put(&free_space(self.reserved - taken), self.start + taken)
            && self.put(&movie, header)
    }

    fn write_chunks(&mut self, is_last: bool) -> bool {
        loop {
            let firsts = self.lanes.iter().filter_map(|lane| lane.timings.front()).map(|timing| timing.seconds);
            let lasts = self.lanes.iter().filter_map(|lane| lane.timings.back()).map(|timing| timing.seconds);
            let (Some(oldest), Some(newest)) = (firsts.reduce(f64::min), lasts.clone().reduce(f64::max)) else {
                return true;
            };
            let is_complete =
                lasts.clone().count() == self.lanes.len() && lasts.clone().all(|time| time >= self.chunk_end);
            if !is_complete && !is_last && newest - oldest < LONGEST_WAIT {
                return true;
            }
            if oldest >= self.chunk_end {
                self.chunk_end += ((oldest - self.chunk_end) / CHUNK_SECONDS).ceil() * CHUNK_SECONDS;
                if oldest >= self.chunk_end {
                    self.chunk_end += CHUNK_SECONDS;
                }
            }
            if !(0..self.lanes.len()).all(|lane| self.write_chunk(lane)) {
                return false;
            }
            self.chunk_end += CHUNK_SECONDS;
        }
    }

    fn write_chunk(&mut self, lane: usize) -> bool {
        let lane = &mut self.lanes[lane];
        let mut size = 0;
        while let Some(&timing) = lane.timings.front()
            && timing.seconds < self.chunk_end
        {
            lane.timings.pop_front();
            if timing.size == 0 {
                continue;
            }
            let position = self.written + (self.buffer.len() + size) as i64;
            if position >= LARGEST_FILE {
                return false;
            }
            let sample = Sample {
                decode_time: timing.decode_time,
                display_delay: timing.display_delay,
                size: timing.size as i32,
                position,
                is_keyframe: timing.is_keyframe,
            };
            lane.track.add(sample, timing.duration);
            size += timing.size;
        }
        self.buffer.extend_from_slice(&lane.bytes[..size]);
        lane.bytes.drain(..size);
        self.buffer.len() < BUFFER_SIZE || self.flush()
    }

    fn flush(&mut self) -> bool {
        if !self.output.write(&self.buffer, self.written as u64) {
            return false;
        }
        self.written += self.buffer.len() as i64;
        self.buffer.clear();
        true
    }

    fn put(&mut self, bytes: &[u8], position: i64) -> bool {
        self.output.write(bytes, position as u64)
    }
}

impl Drop for MovieFile {
    fn drop(&mut self) {
        if !self.is_saved {
            self.output.discard();
        }
    }
}
