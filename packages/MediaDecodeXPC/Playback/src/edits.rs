use crate::video::micros;
use re_mp4::{Mp4, Sample, TrakBox};
use std::ops::Range;

pub struct Edited {
    pub samples: Vec<Sample>,
    pub visible: Range<i64>,
}

fn is_empty(media_time: u64) -> bool {
    media_time == u64::from(u32::MAX) || media_time == u64::MAX
}

fn origin(trak: &TrakBox, first: &Sample) -> i64 {
    let table = &trak.mdia.minf.stbl;
    let offset = table.ctts.as_ref().and_then(|ctts| ctts.entries.first()).map_or(0, |entry| entry.sample_offset);
    if table.stsz.sample_count == 0 { 0 } else { i64::from(offset) - first.composition_timestamp }
}

pub fn as_written(_: &Mp4, trak: &TrakBox, samples: &[Sample]) -> Edited {
    let shift = samples.first().map_or(0, |first| origin(trak, first));
    let mut samples = samples.to_vec();
    for sample in &mut samples {
        sample.composition_timestamp = sample.composition_timestamp.saturating_add(shift);
        sample.decode_timestamp = sample.decode_timestamp.saturating_add(shift);
    }
    Edited { samples, visible: 0..i64::MAX }
}

pub fn edited_or_as_written(mp4: &Mp4, trak: &TrakBox, samples: &[Sample]) -> Edited {
    apply(mp4, trak, samples).unwrap_or_else(|| as_written(mp4, trak, samples))
}

pub fn edited(mp4: &Mp4, trak: &TrakBox, samples: &[Sample]) -> Edited {
    apply(mp4, trak, samples).unwrap_or_else(|| Edited { samples: samples.to_vec(), visible: 0..i64::MAX })
}

fn apply(mp4: &Mp4, trak: &TrakBox, samples: &[Sample]) -> Option<Edited> {
    let entries = &trak.edts.as_ref()?.elst.as_ref()?.entries;
    let first = samples.first()?;
    let scale = i128::from(first.timescale);
    let units = |duration: u64| i128::from(duration) * scale / i128::from(mp4.moov.mvhd.timescale.max(1));
    let empties = entries.iter().take_while(|entry| is_empty(entry.media_time)).count();
    let edit = entries.get(empties)?;
    let delay = entries[..empties].iter().map(|entry| units(entry.segment_duration)).sum::<i128>();
    let shift = i64::try_from(i128::from(origin(trak, first)) - i128::from(edit.media_time) + delay).ok()?;
    let begin = i64::try_from(delay).ok()?;
    let is_open = edit.segment_duration == 0 || entries.len() > empties + 1;
    let end = if is_open { i64::MAX } else { i64::try_from(delay + units(edit.segment_duration)).ok()? };
    let mut samples = samples.to_vec();
    for sample in &mut samples {
        sample.composition_timestamp = sample.composition_timestamp.checked_add(shift)?;
        sample.decode_timestamp = sample.decode_timestamp.checked_add(shift)?;
    }
    samples.truncate(samples.iter().rposition(|sample| sample.composition_timestamp < end)? + 1);
    if samples.iter().all(|sample| sample.composition_timestamp.saturating_add_unsigned(sample.duration) <= begin) {
        return None;
    }
    if let Some(shown) = samples.iter_mut().filter(|sample| sample.composition_timestamp < begin).max_by_key(|sample| sample.composition_timestamp) {
        let hidden = begin.abs_diff(shown.composition_timestamp);
        if shown.duration > hidden {
            (shown.composition_timestamp, shown.duration) = (begin, shown.duration - hidden);
        }
    }
    let limit = if is_open { i64::MAX } else { micros(end, first.timescale) };
    Some(Edited { samples, visible: micros(begin, first.timescale)..limit })
}
