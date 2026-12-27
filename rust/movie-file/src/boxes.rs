use crate::format::Media;
use crate::track::Track;
use std::borrow::Borrow;

const IDENTITY_MATRIX: [u32; 9] = [0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x4000_0000];

pub fn file_type() -> Vec<u8> {
    let mut writer = Writer::with_capacity(32);
    writer.box_with(b"ftyp", |w| {
        w.bytes(b"isom");
        w.u32(0x200);
        w.bytes(b"isomiso2avc1mp41");
    });
    writer.bytes
}

pub fn media_prefix(byte_count: i64) -> Vec<u8> {
    let mut writer = Writer::with_capacity(16);
    if i128::from(byte_count) + 8 <= i128::from(u32::MAX) {
        writer.box_with(b"free", |_| {});
        writer.u32(byte_count.wrapping_add(8) as u32);
        writer.bytes(b"mdat");
    } else {
        writer.u32(1);
        writer.bytes(b"mdat");
        writer.u64(byte_count.wrapping_add(16) as u64);
    }
    writer.bytes
}

pub fn free_space(size: i64) -> Vec<u8> {
    let mut writer = Writer::with_capacity(8);
    writer.u32(size as u32);
    writer.bytes(b"free");
    writer.bytes
}

fn pair(first: u32, second: u32) -> [u8; 8] {
    (u64::from(first) << 32 | u64::from(second)).to_be_bytes()
}

fn stts_count(track: &Track) -> usize {
    let runs = track.stts_runs();
    let last_dur = track.last_sample_duration();
    match runs.last() {
        Some(&(c, d)) if d == last_dur && c != u32::MAX => runs.len(),
        _ => runs.len() + 1,
    }
}

fn stsc_count(track: &Track) -> usize {
    let chunks = track.chunks();
    let mut count = 0usize;
    let mut prev = 0usize;
    for (index, chunk) in chunks.iter().enumerate() {
        if index == 0 || chunk.sample_count != prev {
            count += 1;
            prev = chunk.sample_count;
        }
    }
    count
}

fn exact_movie_size(tracks: &[impl Borrow<Track>]) -> usize {
    let mut total = 8 + 108;
    for track in tracks.iter().map(Borrow::borrow) {
        if track.is_empty() {
            continue;
        }
        let edits = track.edits().len();
        let wide = track.duration() > i64::from(i32::MAX);
        let chunks = track.chunks();
        let is_far = chunks.last().is_some_and(|c| c.position > i64::from(u32::MAX));
        let average_rate = track.bit_rate();
        let (stsd_entry, media_extra) = match track.format().media() {
            Media::Video { .. } => {
                let btrt = if average_rate > 0 { 20 } else { 0 };
                (86 + 8 + track.format().configuration().len() + btrt, 20)
            }
            Media::Audio { bit_rate, .. } => {
                let btrt = if average_rate.max(bit_rate) > 0 { 20 } else { 0 };
                let esds = 12 + 5 + 3 + 5 + 13 + 5 + track.format().configuration().len() + 6;
                (36 + esds + btrt, 16 + 26 + 28)
            }
        };
        let stts = 16 + stts_count(track) * 8;
        let stss = track.sync_samples().map_or(0, |s| 16 + s.len() * 4);
        let ctts = track.ctts_runs().map_or(0, |r| 16 + r.len() * 8);
        let stsc = 16 + stsc_count(track) * 12;
        let stsz = 20 + track.sample_sizes().len() * 4;
        let stco = 16 + chunks.len() * if is_far { 8 } else { 4 };
        let stbl = 8 + (16 + stsd_entry) + stts + stss + ctts + stsc + stsz + stco;
        let minf = 8 + media_extra + 36 + stbl;
        let mdhd = if wide { 44 } else { 32 };
        let hdlr = 45;
        let mdia = 8 + mdhd + hdlr + minf;
        let edts = 8 + 16 + edits * 12;
        let trak = 8 + 92 + edts + mdia;
        total += trak;
    }
    total
}

pub fn movie(tracks: &[impl Borrow<Track>]) -> Vec<u8> {
    let mut out = Vec::with_capacity(exact_movie_size(tracks));
    movie_into(tracks, &mut out);
    out
}

pub fn movie_into(tracks: &[impl Borrow<Track>], out: &mut Vec<u8>) {
    out.clear();
    let needed = exact_movie_size(tracks);
    if out.capacity() < needed {
        out.reserve_exact(needed - out.len());
    }
    let mut writer = Writer { bytes: std::mem::take(out) };
    writer.box_with(b"moov", |w| {
        let duration = tracks.iter().map(|track| track.borrow().end_milliseconds()).max().unwrap_or(0);
        let next_id = tracks.iter().rposition(|t| !t.borrow().is_empty()).unwrap_or(0) + 2;
        w.full_box(b"mvhd", 0, 0, |w| {
            w.zeros(8);
            w.u32(1000);
            w.i64_4(duration);
            w.u32(0x10000);
            w.u16(0x100);
            w.zeros(10);
            w.matrix();
            w.zeros(24);
            w.u32(next_id as u32);
        });
        for (index, track) in tracks.iter().map(Borrow::borrow).enumerate() {
            if !track.is_empty() {
                w.track(track, (index + 1) as i64);
            }
        }
    });
    *out = writer.bytes;
}

struct Writer {
    bytes: Vec<u8>,
}

impl Writer {
    fn with_capacity(capacity: usize) -> Self {
        Self { bytes: Vec::with_capacity(capacity) }
    }

    fn track(&mut self, track: &Track, id: i64) {
        self.box_with(b"trak", |w| {
            w.full_box(b"tkhd", 0, 3, |w| {
                w.zeros(8);
                w.i64_4(id);
                w.zeros(4);
                w.i64_4(track.end_milliseconds());
                w.zeros(10);
                match track.format().media() {
                    Media::Video { width, height } => {
                        w.zeros(6);
                        w.matrix();
                        w.u32(u32::from(width) << 16);
                        w.u32(u32::from(height) << 16);
                    }
                    Media::Audio { .. } => {
                        w.u16(1);
                        w.u16(0x100);
                        w.zeros(2);
                        w.matrix();
                        w.zeros(8);
                    }
                }
            });
            w.box_with(b"edts", |w| {
                let edits = track.edits();
                w.full_box(b"elst", 0, 0, |w| {
                    w.u32(edits.len() as u32);
                    for edit in &edits {
                        w.i64_4(edit.duration);
                        w.i64_4(edit.media_time);
                        w.u32(0x10000);
                    }
                });
            });
            w.box_with(b"mdia", |w| {
                let duration = track.duration();
                let wide = duration > i64::from(i32::MAX);
                w.full_box(b"mdhd", u8::from(wide), 0, |w| {
                    w.zeros(if wide { 16 } else { 8 });
                    w.u32(track.format().timescale());
                    if wide {
                        w.u64(duration as u64);
                    } else {
                        w.i64_4(duration);
                    }
                    w.u16(0x55c4);
                    w.zeros(2);
                });
                w.full_box(b"hdlr", 0, 0, |w| {
                    w.zeros(4);
                    w.bytes(if track.format().is_video() { b"vide" } else { b"soun" });
                    w.zeros(12);
                    w.bytes(if track.format().is_video() { b"VideoHandler\0" } else { b"SoundHandler\0" });
                });
                w.box_with(b"minf", |w| {
                    if track.format().is_video() {
                        w.full_box(b"vmhd", 0, 1, |w| w.zeros(8));
                    } else {
                        w.full_box(b"smhd", 0, 0, |w| w.zeros(4));
                    }
                    w.box_with(b"dinf", |w| {
                        w.full_box(b"dref", 0, 0, |w| {
                            w.u32(1);
                            w.full_box(b"url ", 0, 1, |_| {});
                        });
                    });
                    w.sample_tables(track, id);
                });
            });
        });
    }

    fn sample_tables(&mut self, track: &Track, id: i64) {
        let chunks = track.chunks();
        self.box_with(b"stbl", |w| {
            w.full_box(b"stsd", 0, 0, |w| {
                w.u32(1);
                w.sample_description(track, id);
            });
            w.full_box(b"stts", 0, 0, |w| {
                let runs = track.stts_runs();
                let last_dur = track.last_sample_duration();
                let merged = matches!(runs.last(), Some(&(c, d)) if d == last_dur && c != u32::MAX);
                let total_runs = if merged { runs.len() } else { runs.len() + 1 };
                w.u32(total_runs as u32);
                if merged {
                    let split = runs.len() - 1;
                    w.table(runs[..split].iter().map(|&(count, delta)| pair(count, delta as u32)));
                    let (last_count, last_delta) = runs[split];
                    w.u32(last_count.wrapping_add(1));
                    w.i64_4(last_delta);
                } else {
                    w.table(runs.iter().map(|&(count, delta)| pair(count, delta as u32)));
                    w.u32(1);
                    w.i64_4(last_dur);
                }
            });
            if let Some(keyframes) = track.sync_samples() {
                w.full_box(b"stss", 0, 0, |w| {
                    w.u32(keyframes.len() as u32);
                    w.table(keyframes.iter().map(|index| index.to_be_bytes()));
                });
            }
            if let Some(ctts) = track.ctts_runs() {
                w.full_box(b"ctts", 0, 0, |w| {
                    w.u32(ctts.len() as u32);
                    w.table(ctts.iter().map(|&(count, delay)| pair(count, delay as u32)));
                });
            }
            w.full_box(b"stsc", 0, 0, |w| {
                let count_at = w.bytes.len();
                w.zeros(4);
                let mut count = 0u32;
                let mut prev = 0usize;
                for (index, chunk) in chunks.iter().enumerate() {
                    if index == 0 || chunk.sample_count != prev {
                        w.u32((index + 1) as u32);
                        w.u32(chunk.sample_count as u32);
                        w.u32(1);
                        count = count.wrapping_add(1);
                        prev = chunk.sample_count;
                    }
                }
                w.patch_u32(count_at, count);
            });
            w.full_box(b"stsz", 0, 0, |w| {
                if let Some(uniform) = track.uniform_size() {
                    w.u32(uniform as u32);
                    w.u32(track.sample_count() as u32);
                } else {
                    w.u32(0);
                    w.u32(track.sample_count() as u32);
                    w.table(track.sample_sizes().iter().map(|&size| size.to_be_bytes()));
                }
            });
            let is_far = chunks.last().is_some_and(|chunk| chunk.position > i64::from(u32::MAX));
            w.full_box(if is_far { b"co64" } else { b"stco" }, 0, 0, |w| {
                w.u32(chunks.len() as u32);
                if is_far {
                    w.table(chunks.iter().map(|chunk| chunk.position.to_be_bytes()));
                } else {
                    w.table(chunks.iter().map(|chunk| (chunk.position as u32).to_be_bytes()));
                }
            });
            if !track.format().is_video() {
                w.full_box(b"sgpd", 1, 0, |w| {
                    w.bytes(b"roll");
                    w.u32(2);
                    w.u32(1);
                    w.u16((-1i16) as u16);
                });
                w.full_box(b"sbgp", 0, 0, |w| {
                    w.bytes(b"roll");
                    w.u32(1);
                    w.u32(track.sample_count() as u32);
                    w.u32(1);
                });
            }
        });
    }

    fn sample_description(&mut self, track: &Track, id: i64) {
        let configuration = track.format().configuration();
        let average_rate = track.bit_rate();
        match track.format().media() {
            Media::Video { width, height } => {
                self.box_with(b"avc1", |w| {
                    w.zeros(6);
                    w.u16(1);
                    w.zeros(16);
                    w.u16(width);
                    w.u16(height);
                    w.u32(0x480000);
                    w.u32(0x480000);
                    w.zeros(4);
                    w.u16(1);
                    w.zeros(32);
                    w.u16(24);
                    w.u16((-1i16) as u16);
                    w.box_with(b"avcC", |w| w.bytes(configuration));
                    w.bit_rate(average_rate, average_rate);
                });
            }
            Media::Audio { channels, bit_rate } => {
                let maximum_rate = average_rate.max(bit_rate);
                self.box_with(b"mp4a", |w| {
                    w.zeros(6);
                    w.u16(1);
                    w.zeros(8);
                    w.u16(channels);
                    w.u16(16);
                    w.zeros(4);
                    w.u32(track.format().timescale() << 16);
                    w.full_box(b"esds", 0, 0, |w| {
                        w.descriptor(3, |w| {
                            w.u16(id as u16);
                            w.zeros(1);
                            w.descriptor(4, |w| {
                                w.u16(0x4015);
                                w.zeros(3);
                                w.i64_4(maximum_rate);
                                w.i64_4(average_rate);
                                w.descriptor(5, |w| w.bytes(configuration));
                            });
                            w.descriptor(6, |w| w.u8(2));
                        });
                    });
                    w.bit_rate(average_rate, maximum_rate);
                });
            }
        }
    }

    fn bit_rate(&mut self, average: i64, maximum: i64) {
        if maximum <= 0 {
            return;
        }
        self.box_with(b"btrt", |w| {
            w.zeros(4);
            w.i64_4(maximum);
            w.i64_4(average);
        });
    }

    fn full_box(&mut self, kind: &[u8; 4], version: u8, flags: u32, content: impl FnOnce(&mut Self)) {
        self.box_with(kind, |w| {
            w.u32((u32::from(version) << 24) | flags);
            content(w);
        });
    }

    fn box_with(&mut self, kind: &[u8; 4], content: impl FnOnce(&mut Self)) {
        let start = self.bytes.len();
        self.zeros(4);
        self.bytes(kind);
        content(self);
        let size = (self.bytes.len() - start) as u32;
        self.patch_u32(start, size);
    }

    fn descriptor(&mut self, tag: u8, content: impl FnOnce(&mut Self)) {
        self.u8(tag);
        let start = self.bytes.len();
        self.zeros(4);
        content(self);
        let size = self.bytes.len() - start - 4;
        self.bytes[start] = ((size >> 21) as u8 & 0x7f) | 0x80;
        self.bytes[start + 1] = ((size >> 14) as u8 & 0x7f) | 0x80;
        self.bytes[start + 2] = ((size >> 7) as u8 & 0x7f) | 0x80;
        self.bytes[start + 3] = (size as u8) & 0x7f;
    }

    fn table<const N: usize>(&mut self, entries: impl ExactSizeIterator<Item = [u8; N]>) {
        let start = self.bytes.len();
        self.zeros(entries.len() * N);
        for (place, entry) in self.bytes[start..].as_chunks_mut().0.iter_mut().zip(entries) {
            *place = entry;
        }
    }

    fn patch_u32(&mut self, start: usize, value: u32) {
        self.bytes[start..start + 4].copy_from_slice(&value.to_be_bytes());
    }

    fn u8(&mut self, value: u8) {
        self.bytes.push(value);
    }

    fn u16(&mut self, value: u16) {
        self.bytes.extend_from_slice(&value.to_be_bytes());
    }

    fn u32(&mut self, value: u32) {
        self.bytes.extend_from_slice(&value.to_be_bytes());
    }

    fn u64(&mut self, value: u64) {
        self.bytes.extend_from_slice(&value.to_be_bytes());
    }

    fn i64_4(&mut self, value: i64) {
        self.u32(value as u32);
    }

    fn bytes(&mut self, slice: &[u8]) {
        self.bytes.extend_from_slice(slice);
    }

    fn zeros(&mut self, count: usize) {
        self.bytes.resize(self.bytes.len() + count, 0);
    }

    fn matrix(&mut self) {
        for value in IDENTITY_MATRIX {
            self.u32(value);
        }
    }
}
