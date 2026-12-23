use crate::{
    store::{Reader, Store},
    video::micros,
};
use opus_decoder::OpusDecoder;
use re_mp4::{Mp4, Sample, StsdBoxContent};
use symphonia::core::{
    codecs::audio::{AudioCodecParameters, AudioDecoder, well_known},
    errors::Error,
    formats::{FormatReader, SeekMode, SeekTo, TrackType, probe::Hint, well_known::FORMAT_ID_OGG},
    io::{MediaSource, MediaSourceStream},
    packet::Packet,
    units::{Duration, Time, TimeBase, Timestamp},
};

const OPUS_RATE: u32 = 48_000;
const OPUS_FRAME: usize = 5760;
const MAX_SAMPLE: u64 = 1 << 20;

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
    Format { reader: Box<dyn FormatReader>, track: u32, base: TimeBase, opus_start: Option<Timestamp> },
}

enum Coder {
    Plain(Box<dyn AudioDecoder>),
    Opus(Box<OpusDecoder>, usize),
}

pub struct Audio {
    input: Input,
    coder: Coder,
    pub duration: u64,
    position: Option<u64>,
    pending: Vec<i16>,
    rate: u32,
    channels: usize,
    ended: bool,
}

pub struct Chunk {
    pub start: u64,
    pub rate: u32,
    pub channels: usize,
    pub pcm: Vec<i16>,
    pub ended: bool,
}

pub enum Step {
    Chunk(Chunk),
    Missing,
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
            return Some(Self::new(Input::Samples { samples: track.samples.clone(), next: 0 }, Coder::Plain(coder), duration));
        }
        None
    }

    pub fn file(store: &Store) -> Option<Self> {
        let stream = MediaSourceStream::new(Box::new(Reader::new(store)), Default::default());
        let reader = symphonia::default::get_probe().probe(&Hint::new(), stream, Default::default(), Default::default()).ok()?;
        let track = reader.default_track(TrackType::Audio)?;
        let params = track.codec_params.as_ref()?.audio()?;
        let base = track.time_base?;
        let is_opus = params.codec == well_known::CODEC_ID_OPUS;
        let is_ogg_opus = is_opus && reader.format_info().format == FORMAT_ID_OGG && base == TimeBase::try_from_recip(OPUS_RATE)?;
        let opus_start = is_ogg_opus.then(|| track.start_ts.saturating_add(Duration::new(u64::from(track.delay.unwrap_or(0)))));
        let coder = if is_opus {
            let channels = params.channels.as_ref().map_or(1, |channels| channels.count()).clamp(1, 2);
            Coder::Opus(Box::new(OpusDecoder::new(OPUS_RATE, channels).ok()?), channels)
        } else {
            Coder::Plain(symphonia::default::get_codecs().make_audio_decoder(params, &Default::default()).ok()?)
        };
        let length = track.duration.map(|end| {
            if let Some(start) = opus_start { end.saturating_sub(Duration::new(start.get().max(0) as u64)) } else { end }
        }).or(track.num_frames.map(Duration::new)).and_then(|duration| base.calc_duration(duration));
        let id = track.id;
        Some(Self::new(Input::Format { reader, track: id, base, opus_start }, coder, length.map_or(0, |time| (time.as_secs_f64() * 1e6) as u64)))
    }

    fn new(input: Input, coder: Coder, duration: u64) -> Self {
        Self { input, coder, duration, position: Some(0), pending: Vec::new(), rate: OPUS_RATE, channels: 1, ended: false }
    }

    fn seek(&mut self, time: u64) -> bool {
        self.pending.clear();
        self.position = None;
        self.ended = false;
        match &mut self.coder {
            Coder::Plain(decoder) => decoder.reset(),
            Coder::Opus(decoder, _) => decoder.reset(),
        }
        match &mut self.input {
            Input::Samples { samples, next } => {
                *next = samples.partition_point(|sample| micros(sample.decode_timestamp, sample.timescale) <= time).saturating_sub(1);
                true
            }
            Input::Format { reader, track, base, opus_start } => {
                let Some(time) = Time::try_from_secs_f64(time as f64 / 1e6) else { return false };
                let target = if let Some(start) = opus_start {
                    let Some(offset) = base.calc_timestamp(time) else { return false };
                    let ts = start.saturating_add(Duration::new(offset.get().max(0) as u64));
                    SeekTo::Timestamp { ts, track_id: *track }
                } else {
                    SeekTo::Time { time, track_id: Some(*track) }
                };
                reader.seek(SeekMode::Accurate, target).is_ok()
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
            Input::Format { reader, track, base, opus_start } => loop {
                match reader.next_packet() {
                    Ok(Some(mut packet)) if packet.track_id == *track => {
                        let pts = if let Some(start) = opus_start {
                            let pre_skip = Duration::new(start.get().saturating_sub(packet.pts.get()).max(0) as u64);
                            packet.trim_start = packet.trim_start.max(pre_skip);
                            let first = packet.pts.saturating_add(packet.trim_start);
                            Timestamp::new(first.get().saturating_sub(start.get()))
                        } else {
                            packet.pts
                        };
                        let time = base.calc_time_saturating(pts).as_secs_f64().max(0.);
                        return Ok(Some(((time * 1e6) as u64, packet)));
                    }
                    Ok(Some(_)) | Err(Error::DecodeError(_)) => {}
                    Ok(None) | Err(_) => return Ok(None),
                }
            },
        }
    }

    pub fn chunk(&mut self, store: &Store, from: u64, frames: usize) -> Step {
        let near = self.position.is_some_and(|position| position.abs_diff(from) < 2000);
        let mut skip = None;
        if !near {
            if !self.seek(from) {
                self.ended = true;
            }
            skip = Some(from);
        }
        while self.pending.len() < frames * self.channels && !self.ended {
            let (time, packet) = match self.packet(store) {
                Ok(Some(found)) => found,
                Ok(None) => {
                    self.ended = true;
                    break;
                }
                Err(()) if self.pending.is_empty() => {
                    if skip.is_some() {
                        self.position = None;
                    }
                    return Step::Missing;
                }
                Err(()) => break,
            };
            let mut pcm = self.decode(&packet);
            if let Some(target) = skip.take() {
                let early = (target.saturating_sub(time) as usize * self.rate as usize / 1_000_000).min(pcm.len() / self.channels);
                if early * self.channels == pcm.len() {
                    skip = Some(target);
                    continue;
                }
                pcm.drain(..early * self.channels);
                self.position = Some(time.max(target));
            }
            self.pending.append(&mut pcm);
        }
        let start = self.position.unwrap_or(from);
        let count = self.pending.len().min(frames * self.channels);
        let pcm: Vec<i16> = self.pending.drain(..count).collect();
        self.position = Some(start + (count / self.channels) as u64 * 1_000_000 / u64::from(self.rate));
        Step::Chunk(Chunk { start, rate: self.rate, channels: self.channels, pcm, ended: self.ended && self.pending.is_empty() })
    }

    fn decode(&mut self, packet: &Packet) -> Vec<i16> {
        match &mut self.coder {
            Coder::Opus(decoder, channels) => {
                let mut pcm = vec![0; OPUS_FRAME * *channels];
                let count = decoder.decode(&packet.data, &mut pcm, false).unwrap_or(0);
                let start = packet.trim_start.get().min(count as u64) as usize;
                let end = if matches!(self.input, Input::Format { opus_start: Some(_), .. }) {
                    packet.trim_end.get().min((count - start) as u64) as usize
                } else {
                    0
                };
                pcm.truncate((count - end) * *channels);
                pcm.drain(..start * *channels);
                (self.rate, self.channels) = (OPUS_RATE, *channels);
                pcm
            }
            Coder::Plain(decoder) => {
                let Ok(buffer) = decoder.decode(packet) else { return Vec::new() };
                let (rate, channels) = (buffer.spec().rate(), buffer.spec().channels().count());
                if rate == 0 || channels == 0 {
                    return Vec::new();
                }
                let mut all: Vec<i16> = Vec::new();
                buffer.copy_to_vec_interleaved(&mut all);
                (self.rate, self.channels) = (rate, channels.min(2));
                if channels <= 2 { all } else { all.chunks_exact(channels).flat_map(|frame| [frame[0], frame[1]]).collect() }
            }
        }
    }
}
