use std::{
    env, fs, panic, process,
    sync::atomic::{AtomicU64, Ordering::Relaxed},
    thread,
    time::{Duration, Instant},
};
use telegram_pdf::{Dict, File, Object, Unpack, budget::Budget};

const WORDS: &str = "obj endobj stream endstream xref trailer startxref R << >> [ ] ( ) < > % \\ # /Type /Page /Pages /Kids /Count /Root /Prev /Size /W /Index /Length /ObjStm /XRef /N /First /Extends /Encrypt /Filter /MediaBox /Rotate /XRefStm null true";
const NUMBERS: &str = "0 1 -1 2 3 4 5 9 255 256 65535 65536 4194303 4194304 2147483647 4294967296 68719476735 68719476736 999999999999999999999999 0.0000001 1e9 +-3";

struct Random(u64);

impl Random {
    fn below(&mut self, limit: usize) -> usize {
        self.0 = self.0.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mut mixed = self.0;
        mixed = (mixed ^ mixed >> 30).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        mixed = (mixed ^ mixed >> 27).wrapping_mul(0x94d0_49bb_1331_11eb);
        ((mixed ^ mixed >> 31) % limit as u64) as usize
    }
    fn word(&mut self, words: &'static str) -> &'static [u8] {
        let count = words.split(' ').count();
        words.split(' ').nth(self.below(count)).unwrap_or_default().as_bytes()
    }
    fn piece<'a>(&mut self, data: &'a [u8], longest: usize) -> &'a [u8] {
        let start = self.below(data.len());
        &data[start..data.len().min(start + 1 + self.below(longest))]
    }
}

struct Unchanged;

impl Unpack for Unchanged {
    fn unpack(&self, _: &str, input: &[u8], _: &Dict<'_>, limit: usize, budget: &mut Budget<'_>) -> Option<Vec<u8>> {
        budget.spend(input.len()).then(|| input[..input.len().min(limit)].to_vec())
    }
}

fn damage(random: &mut Random, data: &mut Vec<u8>, samples: &[Vec<u8>]) {
    let at = random.below(data.len());
    match random.below(9) {
        0 => data[at] = random.below(256) as u8,
        1 => data[at] ^= 1 << random.below(8),
        2 => {
            let end = data.len().min(at + 1 + random.below(40));
            data.drain(at..end);
        }
        3 => {
            let piece = random.piece(data, 200).to_vec();
            data.splice(at..at, piece);
        }
        4 => {
            let other = &samples[random.below(samples.len())];
            data.splice(at..at, random.piece(other, 400).iter().copied());
        }
        5 => {
            data.splice(at..at, random.word(WORDS).iter().copied());
        }
        6 | 7 => {
            let Some(start) = (at..data.len()).find(|&i| data[i].is_ascii_digit()) else { return };
            let end = (start..data.len()).find(|&i| !data[i].is_ascii_digit()).unwrap_or(data.len());
            let place = random.below(data.len() + 3).to_string().into_bytes();
            let number = if random.below(3) == 0 { place } else { random.word(NUMBERS).to_vec() };
            data.splice(start..end, number);
        }
        _ => data.truncate(at + 1),
    }
}

fn open(data: &[u8]) -> bool {
    let Some(mut file) = File::with_options(data, &|| false, &Unchanged) else { return false };
    for page in &file.pages {
        let (width, height) = page.size();
        assert!(page.turns < 4 && width.is_finite() && height.is_finite() && width >= 0. && height >= 0.);
    }
    for number in 0..24 {
        if let Object::Stream(stream) = file.load(number) {
            file.data(&stream);
        }
    }
    true
}

fn main() {
    let args: Vec<String> = env::args().skip(1).collect();
    let [folder, seconds, threads] = args.as_slice() else { panic!("attack FOLDER SECONDS THREADS") };
    let mut samples: Vec<Vec<u8>> =
        fs::read_dir(folder).unwrap().map(|file| fs::read(file.unwrap().path()).unwrap()).collect();
    samples.retain(|sample| !sample.is_empty());
    samples.sort();
    let end = Instant::now() + Duration::from_secs(seconds.parse().unwrap());
    let (tried, opened, slowest) = (AtomicU64::new(0), AtomicU64::new(0), AtomicU64::new(0));
    thread::scope(|scope| {
        for seed in 0..threads.parse().unwrap() {
            let (samples, tried, opened, slowest) = (&samples, &tried, &opened, &slowest);
            scope.spawn(move || {
                let mut random = Random(seed);
                while Instant::now() < end {
                    let mut data = samples[random.below(samples.len())].clone();
                    for _ in 0..=random.below(10) {
                        damage(&mut random, &mut data, samples);
                        if data.is_empty() {
                            break;
                        }
                    }
                    let start = Instant::now();
                    match panic::catch_unwind(|| open(&data)) {
                        Ok(result) => opened.fetch_add(u64::from(result), Relaxed),
                        Err(_) => {
                            let place = env::temp_dir().join("telegram-pdf-attack.pdf");
                            fs::write(&place, &data).unwrap();
                            println!("The file that failed is {}", place.display());
                            process::exit(1)
                        }
                    };
                    slowest.fetch_max(start.elapsed().as_millis() as u64, Relaxed);
                    tried.fetch_add(1, Relaxed);
                }
            });
        }
    });
    let [tried, opened, slowest] = [tried, opened, slowest].map(AtomicU64::into_inner);
    println!("{} files, {tried} damaged copies, {opened} still opened, the slowest took {slowest} ms", samples.len());
}
