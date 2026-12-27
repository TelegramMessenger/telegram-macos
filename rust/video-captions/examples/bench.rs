use std::{collections::BTreeMap, time::Instant};
use video_captions::{
    AudioWindow, CaptionWord, Chunks, Pcm, PcmBlock, cut, kept, line_phrases, recognized,
};

const RATE: usize = video_captions::SAMPLE_RATE as usize;
const FRAME_BLOCK: usize = 1024;
const WINDOW: usize = 30;
const BLOCKS: usize = 128;

struct Digest(u64);

impl Digest {
    fn new() -> Self {
        Self(14695981039346656037)
    }

    fn add(&mut self, value: u64) {
        self.0 = (self.0 ^ value).wrapping_mul(1099511628211);
    }
}

fn pcm_block(frames: usize, channels: usize, mut seed: u64) -> Vec<u8> {
    let mut bytes = Vec::with_capacity(frames * channels * 2);
    for _ in 0..frames * channels {
        seed = seed
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        bytes.extend(((seed >> 32) as u16).to_le_bytes());
    }
    bytes
}

#[inline(never)]
fn sample_digest(samples: &[f32], digest: &mut Digest) {
    digest.add(samples.len() as u64);
    for &sample in samples.iter().step_by(4093) {
        digest.add(u64::from(sample.to_bits()));
    }
    if let Some(sample) = samples.last() {
        digest.add(u64::from(sample.to_bits()));
    }
}

fn pcm(rate: usize, channels: usize, seconds: usize) -> (f64, u64, usize) {
    let blocks: Vec<_> = (0..BLOCKS)
        .map(|index| pcm_block(FRAME_BLOCK, channels, index as u64 + 1))
        .collect();
    let tail = pcm_block(WINDOW * rate % FRAME_BLOCK, channels, 233);
    let mut digest = Digest::new();
    let mut calls = 0;
    let mut mixed_frames = 0;
    let started = Instant::now();
    for lower in (0..seconds).step_by(WINDOW) {
        let origin = lower as f64;
        let window = AudioWindow::new(origin..(lower + WINDOW) as f64, None).unwrap();
        let mut mixer = Pcm::new(Some(&window));
        let mut samples = vec![0.0; window.sample_range().len()];
        for frame in (0..WINDOW * rate).step_by(FRAME_BLOCK) {
            let length = FRAME_BLOCK.min(WINDOW * rate - frame);
            let data = if length == FRAME_BLOCK {
                &blocks[calls % BLOCKS]
            } else {
                &tail
            };
            let pts = origin + frame as f64 / rate as f64;
            let block = PcmBlock {
                data,
                channels,
                sample_count: length,
                sample_rate: rate as u32,
                pts,
            };
            digest.add(u64::from(mixer.mix(block, origin, &mut samples)));
            calls += 1;
            mixed_frames += length;
        }
        sample_digest(&samples, &mut digest);
    }
    let elapsed = started.elapsed().as_secs_f64() * 1000.0;
    assert_eq!(mixed_frames, seconds * rate);
    (elapsed, digest.0, calls)
}

const VOCABULARY: [&str; 30] = [
    "I",
    "can",
    "bring",
    "the",
    "small",
    "notebook",
    "tomorrow",
    "if",
    "that",
    "helps",
    "然后",
    "谢谢",
    "مرحبا",
    "حسنًا",
    "資料",
    "данные",
    "εδώ",
    "e\u{301}",
    "👩🏽‍🔬",
    "🧭",
    "🇺🇦",
    "between",
    "the",
    "reading",
    "and",
    "the",
    "answer",
    "we",
    "can",
    "wait",
];
const WIDTHS: [u16; 30] = [
    1, 3, 5, 3, 5, 8, 8, 2, 4, 5, 2, 2, 5, 4, 2, 6, 3, 1, 1, 1, 1, 7, 3, 7, 3, 3, 6, 2, 3, 4,
];
const ENDINGS: [&str; 8] = [".", "؟", "。", "！」", "?\"", "!”", "…", "؟»"];
const ENDING_WIDTHS: [u16; 8] = [1, 1, 1, 2, 2, 2, 1, 2];
const CLAUSES: [&str; 6] = [",", "،", "、", ";", "—", ":"];

struct FixtureWord {
    text: String,
    start: f64,
    end: f64,
    width: f64,
}

impl FixtureWord {
    fn borrowed(&self) -> CaptionWord<'_> {
        CaptionWord {
            text: &self.text,
            start: self.start,
            end: self.end,
        }
    }
}

fn speech(seconds: usize) -> Vec<FixtureWord> {
    (0..seconds * 5 / 2)
        .map(|index| {
            let turn = index % 31;
            let token = (index.wrapping_mul(19).wrapping_add(index / 11)) % VOCABULARY.len();
            let mut text = VOCABULARY[token].to_owned();
            let mut cells = WIDTHS[token];
            if turn == 30 {
                let ending = (index / 31) % ENDINGS.len();
                text.push_str(ENDINGS[ending]);
                cells += ENDING_WIDTHS[ending];
            }
            if turn == 9 || turn == 19 {
                text.push_str(CLAUSES[(index / 7) % CLAUSES.len()]);
                cells += 1;
            }
            if index % 419 == 91 {
                text = "wide".repeat(27);
                cells = 108;
            }
            let cadence = turn.min(4) as f64 * 0.075;
            let start = 0.4 * index as f64 + cadence;
            let end =
                (seconds as f64).min(start + if index.is_multiple_of(97) { 0.0 } else { 0.27 });
            FixtureWord {
                text,
                start: start.min(end),
                end,
                width: f64::from(cells * 9) + (index % 5) as f64 * 0.125,
            }
        })
        .collect()
}

fn lines(width: usize, seconds: usize) -> (f64, u64, usize) {
    let fixture = speech(seconds);
    let words: Vec<_> = fixture.iter().map(FixtureWord::borrowed).collect();
    let widths: Vec<_> = fixture.iter().map(|word| word.width).collect();
    let started = Instant::now();
    let lines = line_phrases(&words, &widths, 4.5, width as f64);
    let elapsed = started.elapsed().as_secs_f64() * 1000.0;
    let mut covered = 0;
    let mut digest = Digest::new();
    for line in &lines {
        assert_eq!(line.words.start, covered);
        covered = line.words.end;
        digest.add(covered as u64);
        digest.add(line.start.to_bits());
        digest.add(line.end.to_bits());
    }
    assert_eq!(covered, words.len());
    (elapsed, digest.0, lines.len())
}

fn cut_samples(length: usize) -> Vec<f32> {
    (0..length)
        .map(|index| {
            let position = index % (30 * RATE);
            let near_boundary = position.abs_diff(3 * RATE + RATE / 2) < RATE / 12;
            let value =
                ((index.wrapping_mul(31337).wrapping_add(1237)) & 65535) as f32 / 32768.0 - 1.0;
            value * if near_boundary { 0.002 } else { 0.35 }
        })
        .collect()
}

fn chunks(seconds: usize, part: &str) -> (f64, u64, usize) {
    let chunks = Chunks::new(seconds as f64);
    let ranges: Vec<_> = (0..chunks.count())
        .map(|index| chunks.audio_range(index as i64))
        .collect();
    let lengths: Vec<_> = ranges
        .iter()
        .map(|range| ((range.end - range.start) * RATE as f64).round() as usize)
        .collect();
    let mut buffers = BTreeMap::new();
    for &length in &lengths {
        buffers.entry(length).or_insert_with(|| cut_samples(length));
    }
    let words = speech(seconds);
    let recognized_words: Vec<Vec<_>> = ranges
        .iter()
        .map(|range| {
            words
                .iter()
                .filter(|word| range.start <= word.start && word.start < range.end)
                .map(FixtureWord::borrowed)
                .collect()
        })
        .collect();
    let baseline_cuts: Vec<_> = (0..=chunks.count())
        .map(|index| {
            (index != 0 && index != chunks.count())
                .then(|| chunks.boundary(index as i64) + f64::from((index % 9) as i32 - 4) * 0.025)
        })
        .collect();
    let mut cuts = vec![None; chunks.count() + 1];
    let mut digest = Digest::new();
    let mut results = 0;
    let started = Instant::now();
    for (index, range) in ranges.iter().enumerate() {
        let samples = &buffers[&lengths[index]];
        if part != "trim" && index + 1 < chunks.count() {
            let boundary = chunks.boundary(index as i64 + 1);
            let found = cut(boundary, samples, range.start, RATE as f64);
            cuts[index + 1] = Some(found);
            digest.add(found.to_bits());
            results += 1;
        }
        if part != "cut" {
            let active = if part == "trim" {
                &baseline_cuts
            } else {
                &cuts
            };
            let (lower, upper) = (active[index], active[index + 1]);
            let recognized = recognized(samples, range.start, lower, upper, RATE as f64);
            digest.add(recognized.start.to_bits());
            sample_digest(recognized.samples, &mut digest);
            let (mut count, mut last) = (0, None);
            for word in kept(&recognized_words[index], lower, upper) {
                count += 1;
                last = Some(word.end);
            }
            digest.add(count as u64);
            if let Some(last) = last {
                digest.add(last.to_bits());
            }
            results += count;
        }
    }
    let elapsed = started.elapsed().as_secs_f64() * 1000.0;
    (elapsed, digest.0, results)
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let arguments: Vec<_> = std::env::args().skip(1).collect();
    let seconds = if arguments.last().is_some_and(|arg| arg == "smoke") {
        60
    } else {
        3600
    };
    let Some(mode) = arguments.first() else {
        return Err("Expected pcm RATE CHANNELS, lines WIDTH, or chunks PART".into());
    };
    let value = arguments.get(1).ok_or("Missing mode argument")?;
    let (elapsed, digest, count) = match mode.as_str() {
        "pcm" => pcm(
            value.parse()?,
            arguments.get(2).ok_or("Missing channel count")?.parse()?,
            seconds,
        ),
        "lines" => lines(value.parse()?, seconds),
        "chunks" if matches!(value.as_str(), "cut" | "trim" | "combined") => chunks(seconds, value),
        _ => {
            return Err(
                "Expected pcm RATE CHANNELS, lines WIDTH, or chunks cut|trim|combined".into(),
            );
        }
    };
    println!("{elapsed} {digest:x} {count}");
    Ok(())
}
