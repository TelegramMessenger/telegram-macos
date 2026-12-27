use video_captions::{
    AudioWindow, CaptionWord, Chunks, Pcm, PcmBlock, cut, kept, line_phrases, recognized,
};

struct Random(u64);

impl Random {
    fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9e3779b97f4a7c15);
        let mut value = self.0;
        value = (value ^ (value >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
        value = (value ^ (value >> 27)).wrapping_mul(0x94d049bb133111eb);
        value ^ (value >> 31)
    }

    fn below(&mut self, limit: usize) -> usize {
        (self.next() % limit as u64) as usize
    }

    fn offset(&mut self, limit: usize, zero: i32) -> f64 {
        f64::from(self.below(limit) as i32 - zero)
    }
}

pub struct Answer {
    raw: bool,
    pub hash: u64,
    pub bytes: Vec<u8>,
}

impl Answer {
    fn new(raw: bool) -> Self {
        Self {
            raw,
            hash: 0xcbf29ce484222325,
            bytes: Vec::new(),
        }
    }

    fn digest(&mut self, value: u64) {
        self.hash = (self.hash ^ value).wrapping_mul(0x100000001b3);
    }

    fn add(&mut self, value: u64) {
        self.digest(value);
        if self.raw {
            self.bytes.extend(value.to_le_bytes());
        }
    }

    fn count(&mut self, count: usize) {
        self.add(count as u64);
    }

    fn double(&mut self, value: f64) {
        self.add(value.to_bits());
    }

    fn text(&mut self, value: &str) {
        self.count(value.len());
        for byte in value.bytes() {
            self.digest(u64::from(byte));
        }
        if self.raw {
            self.bytes.extend_from_slice(value.as_bytes());
        }
    }

    fn time(&mut self, value: Option<f64>) {
        self.add(u64::from(value.is_some()));
        if let Some(value) = value {
            self.double(value);
        }
    }

    fn window(&mut self, window: Option<&AudioWindow>) {
        self.add(u64::from(window.is_some()));
        if let Some(window) = window {
            self.double(window.range().start);
            self.double(window.range().end);
            self.double(window.origin());
            self.count(window.sample_range().start);
            self.count(window.sample_range().end);
            self.time(window.seek_seconds());
        }
    }

    fn samples(&mut self, samples: &[f32]) {
        self.count(samples.len());
        for &sample in samples {
            self.add(u64::from(sample.to_bits()));
        }
    }

    fn words(&mut self, words: &[CaptionWord<'_>]) {
        self.count(words.len());
        for word in words {
            self.text(word.text);
            self.double(word.start);
            self.double(word.end);
        }
    }
}

const TOKENS: [&str; 32] = [
    "I",
    "a",
    "yes.",
    "small,",
    "head",
    "thing",
    "stop!",
    "(go?)",
    "「またね。」",
    "手",
    "資料",
    "然后、",
    "مرحبًا",
    "حسنًا،",
    "حقًا؟»",
    "বাংলা",
    "👩🏽‍🔬",
    "🧭!",
    "🇺🇦",
    "e\u{0301}",
    "…",
    "\u{037e}",
    "hi.\u{0301}",
    "hi.\u{fe0f}",
    "hi.\u{0600}»",
    "hi.\u{0600}”",
    "။",
    "。』」",
    "foo—",
    "emoji\u{200d}👩",
    "",
    " ",
];
const TOKEN_WIDTHS: [u16; 32] = [
    1, 1, 4, 6, 4, 5, 5, 5, 6, 1, 2, 3, 5, 5, 5, 2, 1, 2, 1, 1, 1, 1, 3, 3, 4, 4, 1, 3, 4, 6, 0, 1,
];

pub fn evaluate(suite: &str, seed: u64, raw: bool) -> Option<Answer> {
    let run = match suite {
        "windows" => windows,
        "pcm" => pcm,
        "chunks" => chunks,
        "lines" => lines,
        _ => return None,
    };
    let mut answer = Answer::new(raw);
    answer.add(seed);
    run(seed, &mut answer);
    Some(answer)
}

fn windows(seed: u64, answer: &mut Answer) {
    let mut random = Random(seed);
    let origin = [0.0, 0.2, 10.0, 3600.0, -1.0, 1e8][random.below(6)];
    let lower = origin + random.offset(64, 8) / 16000.0;
    let duration: f64 = [0.0, 0.00001, 0.2, 4.0, 63.5, 90.0, 91.0, 92.0][random.below(8)];
    let range = lower..lower + duration;
    let window = AudioWindow::new(range, (seed & 1 == 0).then_some(origin));
    answer.window(window.as_ref());
    if let Some(window) = window {
        for _ in 0..4 {
            let first = lower + random.offset(32, 8) / 16.0 * duration.max(1.0);
            let end = first + random.offset(24, 4) / 16.0 * duration.max(1.0);
            answer.window(window.segment(first, end).as_ref());
        }
    }
}

fn pcm(seed: u64, answer: &mut Answer) {
    let mut random = Random(seed);
    let rates = [
        8000, 11025, 12000, 15999, 16000, 16001, 22050, 24000, 44100, 48000, 96000, 192000,
    ];
    let base = [0.0, 0.25, 10.0, 3600.0, 1e8][random.below(5)];
    let origin = base + random.offset(32, 0) / 16000.0;
    let window = (seed.is_multiple_of(3))
        .then(|| AudioWindow::new(origin..origin + 1.0, Some(base)))
        .flatten();
    let mut mixer = Pcm::new(window.as_ref());
    let mut rate = rates[random.below(rates.len())];
    let mut channels = 1 + random.below(8);
    let mut time = random.offset(33, 16) / f64::from(rate);
    let mut samples =
        vec![if seed.is_multiple_of(7) { -0.125 } else { 0.0 }; 16 + random.below(369)];
    let blocks = 2 + random.below(6);
    answer.count(blocks);
    for index in 0..blocks {
        if index == 2 && seed.is_multiple_of(5) {
            rate = rates[random.below(rates.len())];
        }
        if index == 3 && seed.is_multiple_of(9) {
            channels = 1 + random.below(8);
        }
        if index > 0 && seed.is_multiple_of(11) {
            time += random.offset(7, 3) / f64::from(rate);
        }
        let frames = 1 + random.below(514);
        let prefix = random.below(7);
        let mut data = vec![127; prefix];
        for _ in 0..frames * channels {
            data.extend((random.next() as u16).to_le_bytes());
        }
        let bad_length = usize::from(index == 1 && seed.is_multiple_of(17));
        let block = PcmBlock {
            data: &data[prefix..data.len() - bad_length],
            sample_count: frames,
            pts: if index == 1 && seed.is_multiple_of(19) {
                f64::NAN
            } else {
                base + time
            },
            channels: if index == 1 && seed.is_multiple_of(23) {
                0
            } else {
                channels
            },
            sample_rate: if index == 1 && seed.is_multiple_of(29) {
                192001
            } else {
                rate
            },
        };
        answer.add(u64::from(mixer.mix(block, base, &mut samples)));
        answer.samples(&samples);
        time += frames as f64 / f64::from(rate);
    }
}

fn chunks(seed: u64, answer: &mut Answer) {
    let mut random = Random(seed);
    let duration = random.offset(2049, 32) / 16.0;
    let layout = Chunks::new(duration);
    answer.count(layout.count());
    answer.double(layout.duration());
    for index in -1..=layout.count() as i64 {
        answer.double(layout.boundary(index));
        let range = layout.audio_range(index);
        answer.double(range.start);
        answer.double(range.end);
        answer.count(layout.index(random.offset(2049, 64) / 16.0));
    }
    answer.count(layout.index(f64::NAN));
    let sample_rate = [100.0, 250.0, 800.0, 1000.0, 16000.0][if seed.is_multiple_of(41) {
        4
    } else {
        random.below(4)
    }];
    let boundary = 30.0 + random.offset(129, 64) / 16.0;
    let start = boundary - random.offset(97, 0) / 16.0;
    let count = random.below((sample_rate * 6.0) as usize + 1);
    let mut samples = Vec::with_capacity(count);
    for index in 0..count {
        let mut value = random.offset(4097, 2048) as f32
            / if seed.is_multiple_of(5) {
                16384.0
            } else {
                2048.0
            };
        if seed.is_multiple_of(7) && index % 113 < 37 {
            value = 0.0;
        }
        if seed.is_multiple_of(29) && index == count / 2 {
            value = f32::INFINITY;
        }
        if seed.is_multiple_of(31) && index == count / 3 {
            value = f32::NAN;
        }
        samples.push(value);
    }
    let cut = cut(boundary, &samples, start, sample_rate);
    answer.double(cut);
    let lower = (!seed.is_multiple_of(4)).then(|| cut + random.offset(17, 8) / 16.0);
    let upper = (seed % 4 != 1).then(|| cut + random.offset(49, 8) / 16.0);
    let part = recognized(&samples, start, lower, upper, sample_rate);
    answer.double(part.start);
    answer.samples(part.samples);
    let count = random.below(31);
    let mut words = Vec::with_capacity(count + 1);
    for index in 0..count {
        let at = cut + f64::from(index as i32 - 15) / 8.0;
        let span = random.offset(5, 0) / 8.0;
        words.push(CaptionWord {
            text: TOKENS[random.below(TOKENS.len())],
            start: at,
            end: at + span,
        });
    }
    words.push(CaptionWord {
        text: "edge",
        start: cut - 1.0 / 16000.0,
        end: cut + 1.0 / 16000.0,
    });
    answer.words(&kept(&words, lower, upper).copied().collect::<Vec<_>>());
}

fn lines(seed: u64, answer: &mut Answer) {
    let mut random = Random(seed);
    let count = if seed.is_multiple_of(13) {
        130 + random.below(31)
    } else {
        random.below(49)
    };
    let mut words = Vec::with_capacity(count);
    let mut widths = Vec::with_capacity(count);
    let mut time = random.offset(16, 0) / 8.0;
    let long = "ع界".repeat(191);
    for index in 0..count {
        let (text, glyphs) = if seed.is_multiple_of(13) {
            if index.is_multiple_of(29) {
                ("then,", 5)
            } else {
                ("word", 4)
            }
        } else if seed.is_multiple_of(17) && index == count / 2 {
            (long.as_str(), 382)
        } else {
            let token = random.below(TOKENS.len());
            (TOKENS[token], TOKEN_WIDTHS[token])
        };
        let step = if seed.is_multiple_of(13) {
            0.0625
        } else {
            random.offset(13, 0) / 16.0
        };
        let length = random.offset(9, 0) / 16.0;
        time += step;
        words.push(CaptionWord {
            text,
            start: time,
            end: time + length,
        });
        widths.push(f64::from(glyphs * 9) + random.offset(17, 0) / 8.0);
        time += length;
    }
    let width = 20.0 + random.offset(367, 0) + random.offset(7, 0) / 8.0;
    let space = random.offset(81, 0) / 8.0;
    let phrases = line_phrases(&words, &widths, space, width);
    answer.count(phrases.len());
    for phrase in phrases {
        answer.count(phrase.words.start);
        answer.count(phrase.words.end);
        answer.double(phrase.start);
        answer.double(phrase.end);
        answer.text(
            &words[phrase.words]
                .iter()
                .map(|word| word.text)
                .collect::<Vec<_>>()
                .join(" "),
        );
    }
}
