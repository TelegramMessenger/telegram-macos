use telegram_jpeg_2000::{Image, Limits, Options};

struct Free;
impl Limits for Free {
    fn spend(&mut self, _: usize) -> bool {
        true
    }
    fn hold(&mut self, _: usize) -> bool {
        true
    }
}

struct Few {
    work: usize,
    bytes: usize,
}
impl Limits for Few {
    fn spend(&mut self, work: usize) -> bool {
        self.work = self.work.saturating_sub(work);
        self.work > 0
    }
    fn hold(&mut self, bytes: usize) -> bool {
        bytes <= self.bytes
    }
}

struct Sample {
    allowed: u16,
    stream: &'static [u8],
    answers: Vec<(usize, &'static [u8])>,
}

fn samples() -> Vec<Sample> {
    let mut input = &include_bytes!("openjpeg.bin")[..];
    let mut samples = Vec::new();
    while !input.is_empty() {
        let mut take = |size: usize| input.split_off(..size).unwrap();
        let mut size = || u32::from_le_bytes(take(4).try_into().unwrap()) as usize;
        let allowed = size() as u16;
        let length = size();
        let stream = take(length);
        let answers = (0..3).map(|_| {
            let count = u32::from_le_bytes(take(4).try_into().unwrap()) as usize;
            (count, take(if allowed == 0 { 8 } else { count * 2 }))
        });
        let answers = answers.collect();
        samples.push(Sample { allowed, stream, answers });
    }
    samples
}

fn checksum(values: &[u16]) -> u64 {
    let bytes = values.iter().flat_map(|value| value.to_le_bytes());
    bytes.fold(0xcbf29ce484222325, |sum, byte| (sum ^ u64::from(byte)).wrapping_mul(0x100000001b3))
}

#[test]
fn pictures_are_like_those_of_openjpeg() {
    for (index, sample) in samples().iter().enumerate() {
        let image = Image::open(sample.stream).unwrap();
        for (halvings, &(count, answer)) in sample.answers.iter().enumerate().filter(|(_, answer)| answer.0 > 0) {
            let planes = image.planes(halvings, &mut Free).unwrap();
            let values: Vec<_> = planes.iter().flat_map(|plane| &plane.samples).copied().collect();
            assert_eq!(values.len(), count, "sample {index}");
            if sample.allowed == 0 {
                assert_eq!(checksum(&values).to_le_bytes(), answer, "sample {index}");
            } else {
                let answer = answer.as_chunks().0.iter().map(|&bytes| u16::from_le_bytes(bytes));
                assert!(values.iter().zip(answer).all(|(a, b)| a.abs_diff(b) <= sample.allowed), "sample {index}");
            }
        }
    }
}

#[test]
fn damaged_pictures_end_without_harm() {
    let mut state = 4493u32;
    let mut random = |limit: usize| {
        state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
        (state >> 8) as usize % limit
    };
    let samples = samples();
    let mut drawn = 0;
    for _ in 0..4_000 {
        let mut bytes = samples[random(samples.len())].stream.to_vec();
        for _ in 0..1 + random(4) {
            let at = if random(2) == 0 { random(bytes.len().min(150)) } else { random(bytes.len()) };
            match random(4) {
                0 => bytes.truncate(at.max(1)),
                1 => drop(bytes.drain(at..(at + random(9)).min(bytes.len() - 1).max(at))),
                _ => bytes[at] = random(256) as u8,
            }
        }
        let mut limits = Few { work: 1 << (10 + random(16)), bytes: 1 << (12 + random(13)) };
        let options = Options { halvings: random(4), indices: random(8) == 0, channels: Some(random(5)) };
        if let Some(picture) = Image::open(&bytes).and_then(|image| image.decode(options, &mut limits)) {
            assert_eq!(picture.samples.len(), picture.width * picture.height * picture.channels);
            drawn += 1;
        }
    }
    assert!(drawn > 400, "{drawn}");
}

#[test]
fn work_and_memory_are_counted_before_they_are_used() {
    for sample in samples() {
        let image = Image::open(sample.stream).unwrap();
        let decode = |work, bytes| image.decode(Options::default(), &mut Few { work, bytes });
        let (width, height) = image.size();
        assert!(decode(usize::MAX, usize::MAX).is_some());
        assert!(decode(width * height, usize::MAX).is_none());
        assert!(decode(usize::MAX, width * height).is_none());
    }
}
