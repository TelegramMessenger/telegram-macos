use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::sync::{Arc, Mutex};
use telegram_music_beats::{Beats, Features, Frame};

type Sound = Mutex<Features>;
type Music = Mutex<Beats>;

fn numbers<const N: usize>(input: &[u8]) -> Option<[f64; N]> {
    let (words, []) = input.as_chunks::<8>() else { return None };
    let words: [[u8; 8]; N] = words.try_into().ok()?;
    Some(words.map(f64::from_ne_bytes))
}

fn put<const N: usize>(numbers: [f64; N], output: &mut [u8]) -> bool {
    let (words, []) = output.as_chunks_mut::<8>() else { return false };
    let Ok(words) = <&mut [[u8; 8]; N]>::try_from(words) else { return false };
    *words = numbers.map(f64::to_ne_bytes);
    true
}

fn with<T: Send + 'static, R>(id: u64, work: impl FnOnce(&mut T) -> Option<R>) -> Option<R> {
    let kept: Arc<Mutex<T>> = find(id)?;
    let mut kept = kept.lock().ok()?;
    work(&mut kept)
}

fn written(frames: &[Frame]) -> Vec<u8> {
    let words = |frame: &Frame| [frame.time, frame.bass.into(), frame.level.into(), frame.flux.into()];
    frames.iter().flat_map(words).flat_map(f64::to_ne_bytes).collect()
}

pub fn sound_open(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(|_| 0, || {
        let [rate] = numbers(input)?;
        Features::new(rate).map(Sound::new)
    })
}

pub fn sound_whole(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let (samples, []) = input.as_chunks::<2>() else { return None };
        let samples: Vec<i16> = samples.iter().copied().map(i16::from_ne_bytes).collect();
        let (channels, samples) = samples.split_first()?;
        let channels = usize::try_from(*channels).ok()?;
        with(id, |sound: &mut Features| Some(written(&sound.append_whole(samples, channels))))
    })
}

pub fn sound_samples(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let (samples, []) = input.as_chunks::<4>() else { return None };
        let samples: Vec<f32> = samples.iter().copied().map(f32::from_ne_bytes).collect();
        with(id, |sound: &mut Features| Some(written(&sound.append(&samples))))
    })
}

pub fn sound_reset(id: u64, input: &[u8], _: &mut [u8]) -> bool {
    let Some([time]) = numbers(input) else { return false };
    with(id, |sound: &mut Features| Some(sound.reset(time))).is_some()
}

pub fn sound_place(id: u64, _: &[u8], output: &mut [u8]) -> bool {
    let place = with(id, |sound: &mut Features| Some([sound.buffered() as f64, sound.next_time()]));
    place.is_some_and(|place| put(place, output))
}

pub fn music_open(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(|_| 0, || {
        let [rate] = numbers(input)?;
        (rate > 0.0).then(|| Music::new(Beats::new(rate)))
    })
}

pub fn music_append(id: u64, input: &[u8], _: &mut [u8]) -> bool {
    let (words, []) = input.as_chunks::<8>() else { return false };
    let (frames, []) = words.as_chunks::<4>() else { return false };
    let frame = |words: &[[u8; 8]; 4]| {
        let [time, bass, level, flux] = words.map(f64::from_ne_bytes);
        Frame { time, bass: bass as f32, level: level as f32, flux: flux as f32 }
    };
    let frames: Vec<Frame> = frames.iter().map(frame).collect();
    with(id, |music: &mut Beats| Some(music.append(&frames))).is_some()
}

pub fn music_reset(id: u64, _: &[u8], _: &mut [u8]) -> bool {
    with(id, |music: &mut Beats| Some(music.reset())).is_some()
}

pub fn music_tempo(id: u64, _: &[u8], output: &mut [u8]) -> bool {
    with(id, |music: &mut Beats| music.tempo()).is_some_and(|tempo| put([tempo], output))
}

pub fn music_sample(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some([time]) = numbers(input) else { return false };
    let Some(pulse) = with(id, |music: &mut Beats| music.sample(time)) else { return false };
    let [first, second, third] = pulse.recent.map(|hit| hit.map_or([f64::NAN; 2], |hit| [hit.since, hit.accent]));
    let now = [pulse.beat, pulse.surge, pulse.bass, pulse.energy, pulse.since, pulse.accent, pulse.step];
    let mut numbers = [0.0; 13];
    numbers[..7].copy_from_slice(&now);
    numbers[7..].copy_from_slice([first, second, third].as_flattened());
    put(numbers, output)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok();
        id.filter(|_| text.ends_with("state: 0 }"))
    }

    fn words(numbers: &[f64]) -> Vec<u8> {
        numbers.iter().copied().flat_map(f64::to_ne_bytes).collect()
    }

    fn click(index: usize) -> i16 {
        let since = (index % 22050) as f64 / 44100.0;
        ((1.0 - since / 0.035).max(0.0) * (since * 502.0).sin() * 26000.0) as i16
    }

    #[test]
    fn music_passes_the_border_unchanged_and_wrong_input_is_refused() {
        assert!(id(sound_open(0, &words(&[0.0]))).is_none());
        assert!(id(sound_open(0, &[0; 7])).is_none());
        assert!(id(music_open(0, &words(&[f64::NAN]))).is_none());
        let sound = id(sound_open(0, &words(&[44100.0]))).unwrap();
        let rate = 44100.0 / 512.0;
        let music = id(music_open(0, &words(&[rate]))).unwrap();
        assert!(id(sound_whole(sound, &[1])).is_none());
        assert!(id(sound_whole(sound, &(-1i16).to_ne_bytes())).is_none());
        assert!(id(sound_samples(sound, &[0; 3])).is_none());
        assert!(id(sound_whole(music, &1i16.to_ne_bytes())).is_none());
        assert!(!music_append(music, &[0; 31], &mut []));

        let (mut features, mut beats) = (Features::new(44100.0).unwrap(), Beats::new(rate));
        let samples: Vec<i16> = (0..44100 * 7).map(click).collect();
        for part in samples.chunks(8192) {
            let input: Vec<u8> = [&[1][..], part].concat().into_iter().flat_map(i16::to_ne_bytes).collect();
            let expected = features.append_whole(part, 1);
            let frames = written(&expected);
            let answer = id(sound_whole(sound, &input)).unwrap();
            let read = find::<Vec<u8>>(answer).unwrap();
            assert_eq!(*read, frames);
            assert!(music_append(music, &read, &mut []));
            beats.append(&expected);
        }
        let mut place = [0; 16];
        assert!(sound_place(sound, &[], &mut place));
        assert_eq!(place[..], words(&[features.buffered() as f64, features.next_time()]));
        let mut tempo = [0; 8];
        assert!(music_tempo(music, &[], &mut tempo));
        assert_eq!(f64::from_ne_bytes(tempo), beats.tempo().unwrap());
        let mut output = [0; 104];
        assert!(!music_sample(music, &words(&[3.0]), &mut [0; 96]));
        assert!(!music_sample(music, &words(&[99.0]), &mut output));
        assert!(music_sample(music, &words(&[3.0]), &mut output));
        let pulse = beats.sample(3.0).unwrap();
        assert_eq!(output[..56], words(&[pulse.beat, pulse.surge, pulse.bass, pulse.energy, pulse.since, pulse.accent, pulse.step]));
        let last = pulse.recent[2].unwrap();
        assert_eq!(output[88..], words(&[last.since, last.accent]));

        assert!(music_reset(music, &[], &mut []) && sound_reset(sound, &words(&[3.0]), &mut []));
        assert!(!music_tempo(music, &[], &mut tempo) && !music_sample(music, &words(&[3.0]), &mut output));
        assert!(sound_place(sound, &[], &mut place));
        assert_eq!(place[..], words(&[0.0, 3.0]));
        assert!(!sound_place(music, &[], &mut place));
    }
}
