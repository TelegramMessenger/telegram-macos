#[path = "../tests/answers/mod.rs"]
mod answers;
#[path = "../tests/corpus/mod.rs"]
mod corpus;

use std::fs;
use std::hint::black_box;
use std::time::Instant;
use telegram_document_records::*;

fn unpacked(data: &[u8]) -> Vec<(u8, &[u8])> {
    let (mut rest, mut cases) = (data, Vec::new());
    while let [kind, a, b, c, d, more @ ..] = rest {
        let (case, more) = more.split_at(u32::from_le_bytes([*a, *b, *c, *d]) as usize);
        cases.push((*kind, case));
        rest = more;
    }
    cases
}

fn pack(output: &mut Vec<u8>, bytes: &[u8]) {
    output.extend((bytes.len() as u32).to_le_bytes());
    output.extend(bytes);
}

fn peak_memory() -> Option<i64> {
    let status = fs::read_to_string("/proc/self/status").ok()?;
    status.lines().find_map(|line| line.strip_prefix("VmHWM:")?.trim().strip_suffix(" kB")?.parse().ok())
}

fn print_time<T>(mut work: impl FnMut() -> T) {
    let _ = fs::write("/proc/self/clear_refs", "5");
    let before = peak_memory();
    let mut nanoseconds = Vec::new();
    let start = Instant::now();
    while nanoseconds.len() < 5 || start.elapsed().as_millis() < 500 {
        let start = Instant::now();
        drop(black_box(work()));
        nanoseconds.push(start.elapsed().as_nanos() as u64);
    }
    let memory = peak_memory().zip(before).map_or(-1, |(after, before)| after - before);
    nanoseconds.sort_unstable();
    println!("{} {} {memory}", nanoseconds[0], nanoseconds[nanoseconds.len() / 2]);
}

fn time(kind: u8, input: &[u8]) -> Option<()> {
    match kind {
        b'v' => {
            print_time(|| contact(input, |phone| Some(phone.to_owned())).and_then(|contact| contact.write()));
        }
        b'V' => print_time(|| cards(input)),
        b't' => print_time(|| Text::read(input)),
        b'T' => {
            let text = Text::read(input)?;
            print_time(|| text.write());
        }
        b'u' => {
            let text = Text::read(input)?;
            print_time(|| text.spans().count());
        }
        b'z' => {
            let text = Text::read(input)?;
            print_time(|| text.is_sanitized());
        }
        b'i' => print_time(|| Inline::read(input)),
        b'I' => {
            let inline = Inline::read(input)?;
            print_time(|| inline.write());
        }
        b'p' => print_time(|| Page::read(input)),
        b'j' => print_time(|| read_marks(input)),
        b'J' => {
            let marks = read_marks(input)?;
            print_time(|| write_marks(&marks));
        }
        b'x' => print_time(|| WallpaperResult::read(input)),
        b'd' => {
            let (sizes, pixels) = input.split_first_chunk::<12>()?;
            let [width, height, row] =
                [0, 4, 8].map(|at| u32::from_le_bytes([0, 1, 2, 3].map(|byte| sizes[at + byte])));
            print_time(|| crop(pixels, width, height, row as usize));
        }
        b'l' => {
            let links: Vec<_> = str::from_utf8(input).ok()?.lines().collect();
            print_time(|| links.iter().filter(|link| is_safe_link(link)).count());
        }
        _ => return None,
    }
    Some(())
}

fn main() {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    let arguments: Vec<&str> = arguments.iter().map(String::as_str).collect();
    let mut output = Vec::new();
    match arguments[..] {
        ["cases", seed, share, _] => {
            for case in corpus::cases(seed.parse().unwrap(), share.parse().unwrap()) {
                output.push(case.kind);
                pack(&mut output, &case.bytes);
            }
        }
        ["time", input, index] => {
            let input = fs::read(input).unwrap();
            let (kind, case) = unpacked(&input)[index.parse::<usize>().unwrap()];
            return time(kind, case).unwrap();
        }
        [mode @ ("hash" | "dump"), input, _] => {
            for (kind, case) in unpacked(&fs::read(input).unwrap()) {
                let answer = answers::answer(kind, case);
                match mode {
                    "hash" => output.extend(corpus::hash(&answer).to_le_bytes()),
                    _ => pack(&mut output, &answer),
                }
            }
        }
        _ => panic!("cases <seed> <share> <out> | hash <in> <out> | dump <in> <out> | time <in> <index>"),
    }
    fs::write(arguments.last().unwrap(), output).unwrap();
}
