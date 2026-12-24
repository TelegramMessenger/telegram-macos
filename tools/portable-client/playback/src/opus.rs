use crate::audio::stereo_weights;
use opus_decoder::OpusDecoder;
use symphonia::core::audio::Position as Speaker;

pub const RATE: u32 = 48_000;
const LONGEST_PACKET: usize = 5760;

struct Stream {
    decoder: OpusDecoder,
    weights: Vec<[f32; 2]>,
}

pub struct Opus {
    pub channels: usize,
    pub delay: u64,
    passthrough: bool,
    streams: Vec<Stream>,
    delimited: Vec<u8>,
    scratch: Vec<i16>,
    mix: Vec<f32>,
    pub samples: Vec<i16>,
}

fn speakers(channels: usize) -> Option<&'static [Speaker]> {
    const ORDERS: [&[Speaker]; 6] = [
        &[Speaker::FRONT_LEFT, Speaker::FRONT_CENTER, Speaker::FRONT_RIGHT],
        &[Speaker::FRONT_LEFT, Speaker::FRONT_RIGHT, Speaker::REAR_LEFT, Speaker::REAR_RIGHT],
        &[Speaker::FRONT_LEFT, Speaker::FRONT_CENTER, Speaker::FRONT_RIGHT, Speaker::REAR_LEFT, Speaker::REAR_RIGHT],
        &[Speaker::FRONT_LEFT, Speaker::FRONT_CENTER, Speaker::FRONT_RIGHT, Speaker::REAR_LEFT, Speaker::REAR_RIGHT, Speaker::LFE1],
        &[Speaker::FRONT_LEFT, Speaker::FRONT_CENTER, Speaker::FRONT_RIGHT, Speaker::SIDE_LEFT, Speaker::SIDE_RIGHT, Speaker::REAR_CENTER, Speaker::LFE1],
        &[Speaker::FRONT_LEFT, Speaker::FRONT_CENTER, Speaker::FRONT_RIGHT, Speaker::SIDE_LEFT, Speaker::SIDE_RIGHT, Speaker::REAR_LEFT, Speaker::REAR_RIGHT, Speaker::LFE1],
    ];
    ORDERS.get(channels.checked_sub(3)?).copied()
}

fn length(data: &mut &[u8]) -> Option<usize> {
    let first = usize::from(*data.split_off_first()?);
    Some(if first < 252 { first } else { first + 4 * usize::from(*data.split_off_first()?) })
}

fn split_delimited<'a>(packet: &'a [u8], plain: &mut Vec<u8>) -> Option<&'a [u8]> {
    let mut rest = packet;
    let kind = *rest.split_off_first()?;
    plain.clear();
    plain.push(kind);
    let mut size = 0usize;
    let (frames, is_variable) = match kind & 3 {
        0 => (1, false),
        1 => (2, false),
        2 => (2, true),
        _ => {
            let count = *rest.split_off_first()?;
            plain.push(count);
            while count & 64 != 0 {
                let padding = *rest.split_off_first()?;
                plain.push(padding);
                size = size.checked_add(usize::from(padding.min(254)))?;
                if padding != 255 {
                    break;
                }
            }
            let frames = usize::from(count & 63);
            if frames == 0 {
                return None;
            }
            (frames, count & 128 != 0)
        }
    };
    if is_variable {
        for frame in 1..=frames {
            let before = rest;
            size = size.checked_add(length(&mut rest)?)?;
            if frame < frames {
                plain.extend_from_slice(&before[..before.len() - rest.len()]);
            }
        }
    } else {
        size = size.checked_add(frames.checked_mul(length(&mut rest)?)?)?;
    }
    let (body, rest) = rest.split_at_checked(size)?;
    plain.extend_from_slice(body);
    Some(rest)
}

impl Opus {
    pub fn open(header: &[u8]) -> Option<Self> {
        let channels = usize::from(*header.get(9)?);
        let delay = u64::from(u16::from_le_bytes([*header.get(10)?, *header.get(11)?])) * 1_000_000 / u64::from(RATE);
        let (count, coupled, mapping) = match *header.get(18)? {
            0 => {
                if !(1..=2).contains(&channels) {
                    return None;
                }
                (1, channels - 1, &[0, 1][..channels])
            }
            _ => {
                let count = usize::from(*header.get(19)?);
                let coupled = usize::from(*header.get(20)?);
                if count == 0 || coupled > count {
                    return None;
                }
                (count, coupled, header.get(21..21 + channels)?)
            }
        };
        let weights = speakers(channels).map_or(vec![[1., 0.], [0., 1.]], |speakers| stereo_weights(speakers.iter().copied()));
        let mut streams = Vec::new();
        for index in 0..count {
            let sides = if index < coupled { 2 } else { 1 };
            let first = index + index.min(coupled);
            let shares = (first..first + sides).map(|slot| {
                let heard = mapping.iter().zip(&weights).filter(|(from, _)| usize::from(**from) == slot);
                heard.fold([0.; 2], |sum, (_, weight)| [sum[0] + weight[0], sum[1] + weight[1]])
            });
            streams.push(Stream { weights: shares.collect(), decoder: OpusDecoder::new(RATE, sides).ok()? });
        }
        let output_channels = channels.min(2);
        let passthrough = streams.len() == 1
            && ((output_channels == 1 && streams[0].weights.as_slice() == [[1., 0.]])
                || (output_channels == 2 && streams[0].weights.as_slice() == [[1., 0.], [0., 1.]]));
        (!streams.is_empty()).then(|| Self {
            channels: output_channels,
            delay,
            passthrough,
            streams,
            delimited: Vec::new(),
            scratch: if passthrough { Vec::new() } else { vec![0; LONGEST_PACKET * 2] },
            mix: Vec::new(),
            samples: if passthrough { Vec::with_capacity(LONGEST_PACKET * output_channels) } else { Vec::new() },
        })
    }

    pub fn reset(&mut self) {
        self.streams.iter_mut().for_each(|stream| stream.decoder.reset());
    }

    pub fn decode(&mut self, packet: &[u8]) {
        if self.passthrough {
            self.samples.resize(LONGEST_PACKET * self.channels, 0);
            let count = self.streams[0].decoder.decode(packet, &mut self.samples, false).unwrap_or(0);
            self.samples.truncate(count * self.channels);
            return;
        }
        self.samples.clear();
        self.mix.clear();
        if self.add_streams(packet).is_some() {
            self.samples.reserve(self.mix.len());
            self.samples.extend(self.mix.iter().map(|sample| sample.round() as i16));
        }
    }

    fn add_streams(&mut self, packet: &[u8]) -> Option<()> {
        let (mut rest, last) = (packet, self.streams.len() - 1);
        for (index, stream) in self.streams.iter_mut().enumerate() {
            let packet = if index < last {
                rest = split_delimited(rest, &mut self.delimited)?;
                self.delimited.as_slice()
            } else {
                rest
            };
            let Ok(count) = stream.decoder.decode(packet, &mut self.scratch, false) else { continue };
            self.mix.resize(self.mix.len().max(count * self.channels), 0.);
            let frames = self.scratch[..count * stream.weights.len()].chunks_exact(stream.weights.len());
            for (mixed, frame) in self.mix.chunks_exact_mut(self.channels).zip(frames) {
                for (sample, weight) in frame.iter().zip(&stream.weights) {
                    mixed.iter_mut().zip(weight).for_each(|(sum, share)| *sum += f32::from(*sample) * share);
                }
            }
        }
        Some(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn opus_head(channels: u8) -> [u8; 19] {
        let mut head = [0u8; 19];
        head[..8].copy_from_slice(b"OpusHead");
        head[8] = 1;
        head[9] = channels;
        head[12..16].copy_from_slice(&48_000u32.to_le_bytes());
        head
    }

    #[test]
    fn passthrough_matches_mix_path_for_mono_and_stereo() {
        let packet = [0xf8u8, 0xff, 0xfe];
        for channels in [1u8, 2u8] {
            let head = opus_head(channels);
            let mut fast = Opus::open(&head).unwrap();
            let mut slow = Opus::open(&head).unwrap();
            assert!(fast.passthrough);
            slow.passthrough = false;
            slow.scratch = vec![0; LONGEST_PACKET * 2];
            for _ in 0..4 {
                fast.decode(&packet);
                slow.decode(&packet);
                assert_eq!(fast.samples, slow.samples, "channels={channels}");
            }
        }
    }

    #[test]
    fn split_delimited_reuses_buffer_and_rejects_zero_frame_code3() {
        let mut scratch = Vec::with_capacity(64);
        let ptr = scratch.as_ptr();
        let pkt_code0 = [0xf8u8, 2, 0xaa, 0xbb, 0xcc];
        let rest = split_delimited(&pkt_code0, &mut scratch).unwrap();
        assert_eq!(scratch, [0xf8, 0xaa, 0xbb]);
        assert_eq!(rest, [0xcc]);
        assert_eq!(scratch.as_ptr(), ptr);

        let pkt_code2 = [0xfau8, 2, 3, 1, 2, 3, 4, 5, 9];
        let rest = split_delimited(&pkt_code2, &mut scratch).unwrap();
        assert_eq!(scratch, [0xfa, 2, 1, 2, 3, 4, 5]);
        assert_eq!(rest, [9]);
        assert_eq!(scratch.as_ptr(), ptr);

        let invalid_code3_zero = [0xfbu8, 0x00, 0x00];
        assert!(split_delimited(&invalid_code3_zero, &mut scratch).is_none());
    }

    #[test]
    fn open_rejects_invalid_channel_mapping_headers() {
        let bad_family0 = opus_head(3);
        assert!(Opus::open(&bad_family0).is_none());

        let mut bad_coupled = [0u8; 24];
        bad_coupled[..8].copy_from_slice(b"OpusHead");
        bad_coupled[8] = 1;
        bad_coupled[9] = 3;
        bad_coupled[18] = 1;
        bad_coupled[19] = 1;
        bad_coupled[20] = 2;
        assert!(Opus::open(&bad_coupled).is_none());
    }
}
