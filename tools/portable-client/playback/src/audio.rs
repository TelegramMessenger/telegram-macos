use crate::{
    put, start_reply,
    store::{Reader, Store},
    video::micros,
};
use opus_decoder::OpusDecoder;
use re_mp4::{Mp4, Sample, StsdBoxContent};
use symphonia::core::{
    codecs::audio::{AudioCodecParameters, AudioDecoder, well_known},
    formats::{FormatReader, SeekMode, SeekTo, TrackType, probe::Hint},
    io::{MediaSource, MediaSourceStream},
    packet::Packet,
    units::{Duration, Time, TimeBase, Timestamp},
};

const MP3_PREROLL: u64 = 250_000;
const READ_AHEAD: u64 = 128 << 10;
const OPUS_RATE: u32 = 48_000;
const OPUS_FRAME: usize = 5760;
const MAX_SAMPLE: u64 = 1 << 20;
const COMPACT_THRESHOLD: usize = 4096;

impl MediaSource for Reader {
    fn is_seekable(&self) -> bool {
        true
    }

    fn byte_len(&self) -> Option<u64> {
        Some(self.size())
    }
}

enum Input {
    Samples { samples: Vec<Sample>, next: usize },
    Format { source: Reader, reader: Box<dyn FormatReader>, track: u32, base: TimeBase, mp3: bool },
}

enum Coder {
    Plain(Box<dyn AudioDecoder>, Vec<i16>),
    Opus(Box<OpusDecoder>, usize, Vec<i16>),
}

pub struct Audio {
    input: Input,
    coder: Coder,
    pub duration: u64,
    position: Option<u64>,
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
        for (id, track) in mp4.tracks() {
            let Some(trak) = mp4.moov.traks.iter().find(|trak| trak.tkhd.track_id == *id) else { continue };
            let StsdBoxContent::Mp4a(sound) = &trak.mdia.minf.stbl.stsd.contents else { continue };
            let Some(config) = sound.esds.as_ref().map(|esds| &esds.es_desc.dec_config.dec_specific) else { continue };
            let bits = 2u16 << 11 | u16::from(config.freq_index & 15) << 7 | u16::from(config.chan_conf & 15) << 3;
            let mut params = AudioCodecParameters::new();
            params.for_codec(well_known::CODEC_ID_AAC).with_extra_data(Box::new(bits.to_be_bytes()));
            let Ok(coder) = symphonia::default::get_codecs().make_audio_decoder(&params, &Default::default()) else { continue };
            let duration = track.samples.last().map_or(0, |last| micros(last.decode_timestamp.saturating_add_unsigned(last.duration), last.timescale));
            return Some(Self::new(Input::Samples { samples: track.samples.clone(), next: 0 }, Coder::Plain(coder, Vec::new()), duration));
        }
        None
    }

    pub fn file(store: &Store) -> Option<Self> {
        let source = Reader::new(store);
        let stream = MediaSourceStream::new(Box::new(source.clone()), Default::default());
        let reader = symphonia::default::get_probe().probe(&Hint::new(), stream, Default::default(), Default::default()).ok()?;
        let track = reader.default_track(TrackType::Audio)?;
        let params = track.codec_params.as_ref()?.audio()?;
        let base = track.time_base?;
        let coder = if params.codec == well_known::CODEC_ID_OPUS {
            let channels = params.channels.as_ref().map_or(1, |channels| channels.count()).clamp(1, 2);
            Coder::Opus(Box::new(OpusDecoder::new(OPUS_RATE, channels).ok()?), channels, vec![0; OPUS_FRAME * channels])
        } else {
            Coder::Plain(symphonia::default::get_codecs().make_audio_decoder(params, &Default::default()).ok()?, Vec::new())
        };
        let length = track.duration.or(track.num_frames.map(Duration::new)).and_then(|duration| base.calc_duration(duration));
        let id = track.id;
        let mp3 = params.codec == well_known::CODEC_ID_MP3;
        Some(Self::new(Input::Format { source, reader, track: id, base, mp3 }, coder, length.map_or(0, |time| (time.as_secs_f64() * 1e6) as u64)))
    }

    fn new(input: Input, coder: Coder, duration: u64) -> Self {
        Self { input, coder, duration, position: Some(0), pending: Vec::new(), offset: 0, rate: OPUS_RATE, channels: 1, ended: false }
    }

    fn available(&self) -> usize {
        self.pending.len() - self.offset
    }

    fn seek(&mut self, store: &Store, time: u64) -> bool {
        self.pending.clear();
        self.offset = 0;
        self.position = None;
        self.ended = false;
        match &mut self.coder {
            Coder::Plain(decoder, _) => decoder.reset(),
            Coder::Opus(decoder, _, _) => decoder.reset(),
        }
        match &mut self.input {
            Input::Samples { samples, next } => {
                *next = samples.partition_point(|sample| micros(sample.decode_timestamp, sample.timescale) <= time).saturating_sub(1);
                true
            }
            Input::Format { reader, track, mp3, .. } => {
                let target = if *mp3 { time.saturating_sub(MP3_PREROLL) } else { time };
                let Some(time) = Time::try_from_secs_f64(target as f64 / 1e6) else { return false };
                let mode = if *mp3 && self.duration > 0 && store.size() > crate::MAX_WHOLE { SeekMode::Coarse } else { SeekMode::Accurate };
                let result = reader.seek(mode, SeekTo::Time { time, track_id: Some(*track) });
                if *mp3 && matches!(mode, SeekMode::Accurate) && store.has_missing() {
                    let _ = reader.seek(mode, SeekTo::Time { time: Time::ZERO, track_id: Some(*track) });
                }
                result.is_ok()
            }
        }
    }

    fn packet(&mut self, store: &Store) -> Result<Option<(u64, Packet)>, ()> {
        match &mut self.input {
            Input::Samples { samples, next } => {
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
                    self.position = None;
                    return Err(());
                }
                match result {
                    Ok(Some(packet)) if packet.track_id == *track => {
                        let time = base.calc_time_saturating(packet.pts).as_secs_f64().max(0.);
                        return Ok(Some(((time * 1e6) as u64, packet)));
                    }
                    Ok(Some(_)) => {}
                    Ok(None) => return Ok(None),
                    Err(_) => return Err(()),
                }
            },
        }
    }

    pub fn write_chunk(&mut self, store: &Store, from: u64, frames: usize) -> Step {
        let near = self.position.is_some_and(|position| position.abs_diff(from) < 2000);
        let mut skip = None;
        if !near {
            let found = self.seek(store, from);
            if store.has_missing() {
                return Step::Missing;
            }
            self.ended = !found;
            skip = Some(from);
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
            self.decode_packet(&packet, time, &mut skip);
        }
        let start = self.position.unwrap_or(from);
        let count = self.available().min(frames * self.channels);
        let remaining = self.available() - count;
        let ended = self.ended && remaining == 0;
        self.position = Some(start + (count / self.channels) as u64 * 1_000_000 / u64::from(self.rate));
        let mut out = start_reply(32 + count * 2);
        put(&mut out, start);
        put(&mut out, ended.into());
        put(&mut out, self.rate.into());
        put(&mut out, self.channels as u64);
        out.extend(self.pending[self.offset..self.offset + count].iter().flat_map(|sample| sample.to_le_bytes()));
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

    fn decode_packet(&mut self, packet: &Packet, time: u64, skip: &mut Option<u64>) {
        match &mut self.coder {
            Coder::Opus(decoder, channels, scratch) => {
                let ch = *channels;
                let count = decoder.decode(&packet.data, scratch, false).unwrap_or(0);
                let trimmed = (packet.trim_start.get() as usize).min(count);
                (self.rate, self.channels) = (OPUS_RATE, ch);
                append_decoded(&mut self.pending, &mut self.position, self.rate, ch, &scratch[trimmed * ch..count * ch], time, skip);
            }
            Coder::Plain(decoder, scratch) => {
                let Ok(buffer) = decoder.decode(packet) else { return };
                let (rate, raw_channels) = (buffer.spec().rate(), buffer.spec().channels().count());
                if rate == 0 || raw_channels == 0 {
                    return;
                }
                let out_channels = raw_channels.min(2);
                (self.rate, self.channels) = (rate, out_channels);
                if raw_channels <= 2 && skip.is_none() {
                    let count = buffer.samples_interleaved();
                    let old_len = self.pending.len();
                    self.pending.resize(old_len + count, 0);
                    buffer.copy_to_slice_interleaved(&mut self.pending[old_len..]);
                    return;
                }
                buffer.copy_to_vec_interleaved(scratch);
                if raw_channels > 2 {
                    let frame_count = scratch.len() / raw_channels;
                    for index in 0..frame_count {
                        scratch[index * 2] = scratch[index * raw_channels];
                        scratch[index * 2 + 1] = scratch[index * raw_channels + 1];
                    }
                    scratch.truncate(frame_count * 2);
                }
                append_decoded(&mut self.pending, &mut self.position, self.rate, out_channels, scratch, time, skip);
            }
        }
    }
}

fn append_decoded(pending: &mut Vec<i16>, position: &mut Option<u64>, rate: u32, channels: usize, samples: &[i16], time: u64, skip: &mut Option<u64>) {
    if let Some(target) = skip.take() {
        let early = (target.saturating_sub(time) as usize * rate as usize / 1_000_000).min(samples.len() / channels);
        if early * channels == samples.len() {
            *skip = Some(target);
            return;
        }
        *position = Some(time.max(target));
        pending.extend_from_slice(&samples[early * channels..]);
    } else {
        pending.extend_from_slice(samples);
    }
}
