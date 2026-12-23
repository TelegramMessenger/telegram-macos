use crate::{put, start_reply, store::{Reader, Store}, video::Video};
use image::{DynamicImage, RgbaImage, codecs::jpeg::JpegEncoder};
use re_mp4::{Mp4, StsdBoxContent};
use std::ops::Range;

fn layout(store: &Store) -> Option<(Range<u64>, bool)> {
    let (mut offset, mut moov, mut data) = (0, None, None);
    for _ in 0..64 {
        let header = store.range(offset, 8)?;
        let size = u64::from(u32::from_be_bytes(header[..4].try_into().ok()?));
        let end = offset.checked_add(size)?;
        if size < 8 || end > store.size() {
            return None;
        }
        match &header[4..] {
            b"ftyp" if offset == 0 && size <= 4096 => {}
            b"moov" if offset > 0 && moov.is_none() && size <= 8 << 20 => moov = Some(end),
            b"mdat" if offset > 0 && data.is_none() => data = Some(offset + 8..end),
            b"free" | b"skip" | b"wide" if offset > 0 => {}
            _ => return None,
        }
        if end == store.size() {
            let data = data?;
            let streamable = moov? <= data.start - 8;
            return Some((data, streamable));
        }
        offset = end;
    }
    None
}

pub fn inspect(store: &Store) -> Option<Vec<u8>> {
    let (data, streamable) = layout(store)?;
    let mp4 = Mp4::read(Reader::new(store), store.size()).ok()?;
    let movie = &mp4.moov.mvhd;
    if mp4.is_truncated || mp4.moov.mvex.is_some() || movie.timescale == 0 || !(1..=2).contains(&mp4.moov.traks.len()) || mp4.tracks().len() != mp4.moov.traks.len() {
        return None;
    }
    if !matches!(&mp4.ftyp.major_brand.value, b"isom" | b"iso2" | b"mp41" | b"mp42" | b"avc1") || movie.matrix != Default::default() {
        return None;
    }
    let duration = movie.duration.checked_mul(1_000_000)? / u64::from(movie.timescale);
    if !(1..=7 * 86_400_000_000).contains(&duration) {
        return None;
    }
    let mut original = None;
    for trak in &mp4.moov.traks {
        let track = mp4.tracks().get(&trak.tkhd.track_id)?;
        if track.timescale == 0 || track.samples.is_empty() || !track.samples[0].is_sync {
            return None;
        }
        let edit = if let Some(edits) = &trak.edts {
            let [edit] = edits.elst.as_ref()?.entries.as_slice() else { return None };
            let rounding = (u64::from(movie.timescale) / 1000).min(1);
            if edit.media_rate != 1 || edit.media_rate_fraction != 0 || edit.segment_duration == 0 || trak.tkhd.duration == 0
                || edit.segment_duration.abs_diff(trak.tkhd.duration) > rounding {
                return None;
            }
            edit.media_time
        } else {
            0
        };
        let mut last = data.start;
        for sample in &track.samples {
            if sample.offset < last || !(1..=8 << 20).contains(&sample.size) || sample.duration == 0 {
                return None;
            }
            last = sample.offset.checked_add(sample.size)?;
            if last > data.end {
                return None;
            }
        }
        match &trak.mdia.minf.stbl.stsd.contents {
            StsdBoxContent::Avc1(avc) if original.is_none() => {
                if track.samples[0].decode_timestamp.checked_neg()? != i64::try_from(edit).ok()? || track.samples[0].composition_timestamp != 0
                    || trak.tkhd.width.value() != avc.width || trak.tkhd.height.value() != avc.height || trak.tkhd.duration.abs_diff(movie.duration) > u64::from(movie.timescale) / 10 {
                    return None;
                }
                let config = &avc.avcc.contents;
                if !matches!(config.avc_profile_indication, 66 | 77 | 100) || config.sequence_parameter_sets.is_empty() || config.picture_parameter_sets.is_empty() {
                    return None;
                }
                let m = &trak.tkhd.matrix;
                if m.u != 0 || m.v != 0 || m.w != 0x40000000 || !matches!([m.a, m.b, m.c, m.d], [65536, 0, 0, 65536] | [0, 65536, -65536, 0] | [-65536, 0, 0, -65536] | [0, -65536, 65536, 0]) {
                    return None;
                }
                original = Some((u32::from(avc.width), u32::from(avc.height)));
            }
            StsdBoxContent::Mp4a(audio) => {
                let config = &audio.esds.as_ref()?.es_desc.dec_config;
                if edit > 2048 || config.object_type_indication != 0x40 || config.dec_specific.profile != 2 || !(1..=2).contains(&config.dec_specific.chan_conf) || config.dec_specific.freq_index > 12 {
                    return None;
                }
            }
            _ => return None,
        }
    }
    let (mut width, mut height) = original?;
    let mut video = Video::open(&mp4, 320, 1)?;
    if video.duration.abs_diff(duration) > 100_000 {
        return None;
    }
    let pixels = video.poster(store, (width, height))?;
    let frame = DynamicImage::ImageRgba8(RgbaImage::from_raw(video.size.0, video.size.1, pixels)?);
    let frame = match video.turn {
        1 => frame.rotate90(),
        2 => frame.rotate180(),
        3 => frame.rotate270(),
        _ => frame,
    };
    if video.turn % 2 == 1 {
        std::mem::swap(&mut width, &mut height);
    }
    let mut out = start_reply(48);
    for field in [width.into(), height.into(), duration, streamable.into(), frame.width().into(), frame.height().into()] {
        put(&mut out, field);
    }
    frame.to_rgb8().write_with_encoder(JpegEncoder::new_with_quality(&mut out, 80)).ok()?;
    (out.len() <= 56 + 128 * 1024).then_some(out)
}
