use crate::{
    edits::edited,
    opus::{self, Opus},
    put, start_reply,
    store::{Reader, Store},
    video::micros,
};
use re_mp4::{Mp4, Sample, StsdBoxContent, TrakBox};
use symphonia::core::{
    audio::{Channels, Position as Speaker},
    codecs::audio::{AudioCodecId, AudioCodecParameters, AudioDecoder, well_known},
    errors::Error,
    formats::{FormatReader, SeekMode, SeekTo, TrackType, probe::Hint, well_known::FORMAT_ID_ISOMP4},
    io::{MediaSource, MediaSourceStream},
    packet::Packet,
    units::{Duration, Time, TimeBase, Timestamp},
};
use std::{f32::consts::FRAC_1_SQRT_2, ops::Range};

const OTHER_CODECS: [AudioCodecId; 4] = [well_known::CODEC_ID_ALAC, well_known::CODEC_ID_FLAC, well_known::CODEC_ID_MP3, well_known::CODEC_ID_OPUS];
const MP3_PREROLL: u64 = 250_000;
const OPUS_PREROLL: u64 = 80_000;
const READ_AHEAD: u64 = 128 << 10;
const MAX_SAMPLE: u64 = 1 << 20;
const COMPACT_THRESHOLD: usize = 4096;
const MAX_GAP: i64 = 60_000_000;
const MAX_TRACK_RATE: u32 = 192_000;

impl MediaSource for Reader {
    fn is_seekable(&self) -> bool {
        true
    }

    fn byte_len(&self) -> Option<u64> {
        Some(self.size())
    }
}

enum Input {
    Samples { samples: Vec<Sample>, visible: Range<i64>, next: usize },
    Format { source: Reader, reader: Box<dyn FormatReader>, track: u32, base: TimeBase, mp3: bool },
}

enum Coder {
    Plain { decoder: Box<dyn AudioDecoder>, scratch: Vec<i16>, weights: Option<(usize, Vec<[f32; 2]>)> },
    Opus(Opus),
}

impl Coder {
    fn open(params: &AudioCodecParameters) -> Option<Self> {
        if params.codec == well_known::CODEC_ID_OPUS {
            return Some(Coder::Opus(Opus::open(params.extra_data.as_deref()?)?));
        }
        Some(Coder::Plain { decoder: symphonia::default::get_codecs().make_audio_decoder(params, &Default::default()).ok()?, scratch: Vec::new(), weights: None })
    }

    fn preroll(&self) -> u64 {
        match self {
            Coder::Opus(_) => OPUS_PREROLL,
            Coder::Plain { decoder, .. } if decoder.codec_params().codec == well_known::CODEC_ID_MP3 => MP3_PREROLL,
            _ => 0,
        }
    }

    fn delay(&self) -> u64 {
        if let Coder::Opus(decoder) = self { decoder.delay } else { 0 }
    }
}

enum Position {
    Playing(u64),
    Seeking(u64),
    Unknown,
}

pub struct Audio {
    input: Input,
    coder: Coder,
    pub duration: u64,
    position: Position,
    pending: Vec<i16>,
    offset: usize,
    rate: u32,
    channels: usize,
    ended: bool,
}

pub enum Step {
    Reply(Vec<u8>),
    Missing,
    Failed,
}

impl Audio {
    pub fn track(mp4: &Mp4) -> Option<Self> {
        for id in mp4.tracks().keys() {
            let Some(trak) = mp4.moov.traks.iter().find(|trak| trak.tkhd.track_id == *id) else { continue };
            let StsdBoxContent::Mp4a(sound) = &trak.mdia.minf.stbl.stsd.contents else { continue };
            let Some(config) = sound.esds.as_ref().map(|esds| &esds.es_desc.dec_config.dec_specific) else { continue };
            let bits = 2u16 << 11 | u16::from(config.freq_index & 15) << 7 | u16::from(config.chan_conf & 15) << 3;
            let mut params = AudioCodecParameters::new();
            params.for_codec(well_known::CODEC_ID_AAC).with_extra_data(Box::new(bits.to_be_bytes()));
            if let Some(audio) = Self::samples(mp4, trak, &params) {
                return Some(audio);
            }
        }
        None
    }

    fn samples(mp4: &Mp4, trak: &TrakBox, params: &AudioCodecParameters) -> Option<Self> {
        if params.sample_rate.is_some_and(|rate| rate > MAX_TRACK_RATE) {
            return None;
        }
        let coder = Coder::open(params)?;
        let track = edited(mp4, trak, &mp4.tracks().get(&trak.tkhd.track_id)?.samples);
        let end = track.samples.last().map_or(0, |last| micros(last.decode_timestamp.saturating_add_unsigned(last.duration), last.timescale));
        let visible = track.visible.start..end.min(track.visible.end);
        if visible.is_empty() {
            return None;
        }
        let duration = visible.end as u64;
        Some(Self::new(Input::Samples { samples: track.samples, visible, next: 0 }, coder, duration))
    }

    pub fn other(mp4: &Mp4, store: &Store) -> Option<Self> {
        let mut traks = mp4.moov.traks.iter().filter(|trak| trak.mdia.hdlr.handler_type == (*b"soun").into()).peekable();
        traks.peek()?;
        let (_, reader) = Self::probe(store)?;
        traks.find_map(|trak| {
            let track = reader.tracks().iter().find(|track| track.id == trak.tkhd.track_id)?;
            let params = track.codec_params.as_ref()?.audio()?;
            if !OTHER_CODECS.contains(&params.codec) {
                return None;
            }
            Self::samples(mp4, trak, params)
        })
    }

    pub fn probe(store: &Store) -> Option<(Reader, Box<dyn FormatReader>)> {
        let source = Reader::new(store);
        let stream = MediaSourceStream::new(Box::new(source.clone()), Default::default());
        let reader = symphonia::default::get_probe().probe(&Hint::new(), stream, Default::default(), Default::default()).ok()?;
        Some((source, reader))
    }

    pub fn file(store: &Store) -> Option<Self> {
        let (source, reader) = Self::probe(store)?;
        if reader.format_info().format == FORMAT_ID_ISOMP4 {
            return None;
        }
        let track = reader.default_track(TrackType::Audio)?;
        let params = track.codec_params.as_ref()?.audio()?;
        let base = track.time_base?;
        let coder = Coder::open(params)?;
        let length = track.duration.or(track.num_frames.map(Duration::new)).and_then(|duration| base.calc_duration(duration));
        let id = track.id;
        let mp3 = params.codec == well_known::CODEC_ID_MP3;
        let length = length.map_or(0, |time| (time.as_secs_f64() * 1e6) as u64);
        let delay = coder.delay();
        Some(Self::new(Input::Format { source, reader, track: id, base, mp3 }, coder, length.saturating_sub(delay)))
    }

    fn new(input: Input, coder: Coder, duration: u64) -> Self {
        let position = match (&input, &coder) {
            (Input::Samples { .. }, _) => Position::Unknown,
            (_, Coder::Opus(_)) => Position::Seeking(0),
            _ => Position::Playing(0),
        };
        Self { input, coder, duration, position, pending: Vec::new(), offset: 0, rate: opus::RATE, channels: 1, ended: false }
    }

    fn available(&self) -> usize {
        self.pending.len() - self.offset
    }

    fn seek(&mut self, time: u64) -> bool {
        let buffered = (self.available() / self.channels) as u64 * 1_000_000 / u64::from(self.rate);
        let forward = matches!(self.position, Position::Playing(at) if time.saturating_sub(at) > buffered + MP3_PREROLL);
        self.pending.clear();
        self.offset = 0;
        self.position = Position::Unknown;
        self.ended = false;
        match &mut self.coder {
            Coder::Plain { decoder, .. } => decoder.reset(),
            Coder::Opus(decoder) => decoder.reset(),
        }
        match &mut self.input {
            Input::Samples { samples, next, .. } => {
                let target = i64::try_from(time.saturating_sub(self.coder.preroll())).unwrap_or(i64::MAX);
                *next = samples.partition_point(|sample| micros(sample.decode_timestamp, sample.timescale) <= target).saturating_sub(2);
                true
            }
            Input::Format { reader, track, mp3, .. } => {
                if *mp3 && forward {
                    return true;
                }
                let target = match &self.coder {
                    Coder::Opus(decoder) => time.saturating_add(decoder.delay).saturating_sub(OPUS_PREROLL),
                    _ if *mp3 => 0,
                    _ => time,
                };
                let Some(time) = Time::try_from_secs_f64(target as f64 / 1e6) else { return false };
                reader.seek(SeekMode::Accurate, SeekTo::Time { time, track_id: Some(*track) }).is_ok()
            }
        }
    }

    fn packet(&mut self, store: &Store) -> Result<Option<(i64, Packet)>, ()> {
        match &mut self.input {
            Input::Samples { samples, next, .. } => {
                let Some(sample) = samples.get(*next) else { return Ok(None) };
                let data = if sample.size > MAX_SAMPLE { Vec::new() } else { store.range(sample.offset, sample.size as usize).ok_or(())? };
                *next += 1;
                Ok(Some((micros(sample.decode_timestamp, sample.timescale), Packet::new(0, Timestamp::new(sample.decode_timestamp), Duration::new(sample.duration), data))))
            }
            Input::Format { source, reader, track, base, .. } => loop {
                if !source.ready(READ_AHEAD) {
                    return Err(());
                }
                let result = reader.next_packet();
                if store.has_missing() {
                    self.position = Position::Unknown;
                    return Err(());
                }
                match result {
                    Ok(Some(packet)) if packet.track_id == *track => {
                        let time = base.calc_time_saturating(packet.pts).as_secs_f64().max(0.);
                        return Ok(Some(((time * 1e6) as i64 - self.coder.delay() as i64, packet)));
                    }
                    Ok(Some(_)) | Err(Error::DecodeError(_)) => {}
                    Ok(None) => return Ok(None),
                    Err(_) => return Err(()),
                }
            },
        }
    }

    pub fn write_chunk(&mut self, store: &Store, from: u64, frames: usize) -> Step {
        let resume = match self.position {
            Position::Playing(at) if at.abs_diff(from) < 2000 => true,
            Position::Playing(at) if from > at && self.available() > 0 => {
                let skip_frames = usize::try_from((from - at) as u128 * u128::from(self.rate) / 1_000_000).ok();
                if let Some(skip_samples) = skip_frames.and_then(|n| n.checked_mul(self.channels))
                    && skip_samples < self.available()
                {
                    self.offset += skip_samples;
                    self.position = Position::Playing(from);
                    true
                } else {
                    false
                }
            }
            Position::Seeking(at) => at == from,
            _ => false,
        };
        if !resume {
            let found = self.seek(from);
            if store.has_missing() {
                return Step::Missing;
            }
            self.ended = !found;
            self.position = Position::Seeking(from);
        }
        while self.available() < frames * self.channels && !self.ended {
            let (time, packet) = match self.packet(store) {
                Ok(Some(found)) => found,
                Ok(None) => {
                    self.ended = true;
                    break;
                }
                Err(()) if !store.has_missing() => return Step::Failed,
                Err(()) if matches!(self.input, Input::Samples { .. }) && self.available() != 0 => break,
                Err(()) => return Step::Missing,
            };
            if matches!(self.input, Input::Format { mp3: true, .. })
                && matches!(self.position, Position::Seeking(target) if target.saturating_sub(time as u64) > MP3_PREROLL)
            {
                continue;
            }
            self.decode_packet(&packet, time);
        }
        let start = if let Position::Playing(at) = self.position { at } else { from };
        let count = self.available().min(frames * self.channels);
        let remaining = self.available() - count;
        let ended = self.ended && remaining == 0;
        self.position = Position::Playing(start.saturating_add((count / self.channels) as u64 * 1_000_000 / u64::from(self.rate)));
        let mut out = start_reply(32 + count * 2);
        put(&mut out, start);
        put(&mut out, ended.into());
        put(&mut out, self.rate.into());
        put(&mut out, self.channels as u64);
        let samples = &self.pending[self.offset..self.offset + count];
        if cfg!(target_endian = "little") {
            out.extend_from_slice(bytemuck::cast_slice(samples));
        } else {
            let start_byte = out.len();
            out.resize(start_byte + count * 2, 0);
            for (dst, sample) in out[start_byte..].as_chunks_mut::<2>().0.iter_mut().zip(samples) {
                *dst = sample.to_le_bytes();
            }
        }
        self.offset += count;
        if remaining == 0 {
            self.pending.clear();
            self.offset = 0;
        } else if self.offset >= COMPACT_THRESHOLD && self.offset >= remaining {
            self.pending.copy_within(self.offset.., 0);
            self.pending.truncate(remaining);
            self.offset = 0;
        }
        Step::Reply(out)
    }

    fn decode_packet(&mut self, packet: &Packet, time: i64) {
        let visible = if let Input::Samples { visible, .. } = &self.input { Some(visible) } else { None };
        match &mut self.coder {
            Coder::Opus(decoder) => {
                decoder.decode(&packet.data);
                let padding = packet.trim_end.get() as usize * decoder.channels;
                decoder.samples.truncate(decoder.samples.len().saturating_sub(padding));
                (self.rate, self.channels) = (opus::RATE, decoder.channels);
                append_decoded(&mut self.pending, &mut self.position, self.rate, self.channels, &decoder.samples, time, visible);
            }
            Coder::Plain { decoder, scratch, weights } => {
                let Ok(buffer) = decoder.decode(packet) else { return };
                let (rate, raw_channels) = (buffer.spec().rate(), buffer.spec().channels().count());
                if rate == 0 || raw_channels == 0 || (visible.is_some() && rate > MAX_TRACK_RATE) {
                    return;
                }
                let out_channels = raw_channels.min(2);
                (self.rate, self.channels) = (rate, out_channels);
                let is_whole = visible.is_none_or(|visible| to_frames(visible.end.saturating_sub(time), rate) >= buffer.frames());
                if raw_channels <= 2 && is_whole && matches!(self.position, Position::Playing(_)) {
                    let count = buffer.samples_interleaved();
                    let old_len = self.pending.len();
                    self.pending.resize(old_len + count, 0);
                    buffer.copy_to_slice_interleaved(&mut self.pending[old_len..]);
                    return;
                }
                buffer.copy_to_vec_interleaved(scratch);
                if raw_channels > 2 {
                    let frame_count = scratch.len() / raw_channels;
                    let cached = match weights {
                        Some((cached_channels, list)) if *cached_channels == raw_channels => list.as_slice(),
                        _ => {
                            let computed = match buffer.spec().channels() {
                                Channels::Positioned(speakers) => stereo_weights(speakers.iter()),
                                _ => vec![[1., 0.], [0., 1.]],
                            };
                            &weights.insert((raw_channels, computed)).1
                        }
                    };
                    for index in 0..frame_count {
                        let frame = &scratch[index * raw_channels..][..raw_channels];
                        let mixed = [0, 1].map(|side| frame.iter().zip(cached).map(|(sample, weight)| f32::from(*sample) * weight[side]).sum::<f32>().round() as i16);
                        scratch[index * 2..index * 2 + 2].copy_from_slice(&mixed);
                    }
                    scratch.truncate(frame_count * 2);
                }
                append_decoded(&mut self.pending, &mut self.position, self.rate, out_channels, scratch, time, visible);
            }
        }
    }
}

pub fn stereo_weights(speakers: impl Iterator<Item = Speaker>) -> Vec<[f32; 2]> {
    let mut weights: Vec<[f32; 2]> = speakers.map(|speaker| match speaker {
        Speaker::FRONT_LEFT => [1., 0.],
        Speaker::FRONT_RIGHT => [0., 1.],
        Speaker::FRONT_CENTER => [FRAC_1_SQRT_2; 2],
        Speaker::REAR_LEFT | Speaker::SIDE_LEFT => [FRAC_1_SQRT_2, 0.],
        Speaker::REAR_RIGHT | Speaker::SIDE_RIGHT => [0., FRAC_1_SQRT_2],
        Speaker::REAR_CENTER => [0.5; 2],
        _ => [0.; 2],
    }).collect();
    let loudest = [0, 1].map(|side| weights.iter().map(|weight| weight[side]).sum::<f32>()).into_iter().fold(1., f32::max);
    weights.iter_mut().flatten().for_each(|weight| *weight /= loudest);
    weights
}

fn to_frames(micros: i64, rate: u32) -> usize {
    (micros.max(0).saturating_mul(i64::from(rate)).saturating_add(500_000) / 1_000_000) as usize
}

fn append_decoded(pending: &mut Vec<i16>, position: &mut Position, rate: u32, channels: usize, samples: &[i16], time: i64, visible: Option<&Range<i64>>) {
    let kept = visible.map_or(usize::MAX, |visible| to_frames(visible.end.saturating_sub(time), rate).saturating_mul(channels));
    let samples = &samples[..kept.min(samples.len())];
    if let Position::Seeking(target) = *position {
        let target_i64 = i64::try_from(target).unwrap_or(i64::MAX);
        let first = visible.map_or(target_i64, |visible| visible.start.max(target_i64));
        let early = to_frames(first.saturating_sub(time).min(MAX_GAP), rate).min(samples.len() / channels);
        if early * channels == samples.len() {
            return;
        }
        let silence = visible.map_or(0, |_| time.max(first).saturating_sub(target_i64).clamp(0, MAX_GAP));
        pending.resize(pending.len() + to_frames(silence, rate) * channels, 0);
        *position = Position::Playing(time.max(first).saturating_sub(silence).max(0) as u64);
        pending.extend_from_slice(&samples[early * channels..]);
    } else {
        pending.extend_from_slice(samples);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn store_for(bytes: &[u8]) -> Store {
        let store = Store::new(bytes.len() as u64);
        assert!(store.provide(0, bytes));
        store
    }

    #[test]
    fn forward_micro_seek_within_pending_matches_full_seek_without_reset() {
        let data = include_bytes!("../tests/media/voice.ogg");
        let store = store_for(data);
        let mut fast = Audio::file(&store).unwrap();
        let Step::Reply(first) = fast.write_chunk(&store, 0, 120) else { panic!("expected reply") };
        assert_eq!(first.len(), 40 + 120 * 2);
        assert!(fast.available() > 480);
        let before_offset = fast.offset;
        let jump_us = 5_000u64;
        let Step::Reply(jumped) = fast.write_chunk(&store, jump_us, 240) else { panic!("expected reply") };
        assert!(fast.offset > before_offset);
        assert_eq!(u64::from_le_bytes(jumped[8..16].try_into().unwrap()), jump_us);

        let mut fresh = Audio::file(&store).unwrap();
        let Step::Reply(reference) = fresh.write_chunk(&store, jump_us, 240) else { panic!("expected reply") };
        assert_eq!(jumped, reference);

        let Step::Reply(huge) = fast.write_chunk(&store, u64::MAX / 2, 120) else { panic!("expected reply") };
        assert_eq!(u64::from_le_bytes(huge[16..24].try_into().unwrap()), 1);
    }

    #[test]
    fn bulk_pcm_serialization_matches_le_bytes() {
        let data = include_bytes!("../tests/media/tone.mp4");
        let store = store_for(data);
        let mp4 = crate::store::movie(&store, &mut Default::default(), &mut Vec::new()).unwrap();
        let mut audio = Audio::track(&mp4).unwrap();
        let Step::Reply(reply) = audio.write_chunk(&store, 0, 513) else { panic!("expected reply") };
        let channels = u64::from_le_bytes(reply[32..40].try_into().unwrap()) as usize;
        assert_eq!(reply.len(), 40 + 513 * channels * 2);
        let samples: Vec<i16> = reply[40..].as_chunks::<2>().0.iter().map(|&b| i16::from_le_bytes(b)).collect();
        let expected: Vec<u8> = samples.iter().flat_map(|s| s.to_le_bytes()).collect();
        assert_eq!(&reply[40..], expected.as_slice());
    }
}
