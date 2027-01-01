use std::io::{BufReader, Read, Seek, SeekFrom};
use std::num::NonZeroUsize;
use std::time::Instant;
use telegram_zip_archive::Writer;

fn number(bytes: &[u8], place: usize, size: usize) -> u64 {
    bytes[place..place + size]
        .iter()
        .rev()
        .fold(0, |value, byte| value << 8 | u64::from(*byte))
}

fn counts(rounds: &str, threads: &str) -> Result<(usize, usize), &'static str> {
    let rounds = rounds
        .parse::<NonZeroUsize>()
        .map_err(|_| "rounds must be positive")?;
    let threads = threads.parse().map_err(|_| "invalid thread count")?;
    Ok((rounds.get(), threads))
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    let [archive, folder, output, rounds, threads] = &arguments[..] else {
        return Err("rewrite <archive> <folder> <output> <rounds> <threads>".into());
    };
    let (rounds, threads) = counts(rounds, threads)?;
    let mut expected = std::fs::File::open(archive)?;
    let size = expected.seek(SeekFrom::End(0))?;
    let mut end = [0; 22];
    expected.seek(SeekFrom::Start(size - 22))?;
    expected.read_exact(&mut end)?;
    let mut directory = Vec::new();
    expected.seek(SeekFrom::Start(number(&end, 16, 4)))?;
    expected.read_to_end(&mut directory)?;
    let mut members = Vec::new();
    let mut place = 0;
    while number(&directory, place, 4) == 0x0201_4b50 {
        let name_end = place + 46 + number(&directory, place + 28, 2) as usize;
        members.push((
            String::from_utf8(directory[place + 46..name_end].to_vec())?,
            number(&directory, place + 12, 4) as u32,
        ));
        place = name_end;
    }
    drop(directory);
    let mut buffer = vec![0; 1 << 16];
    for _ in 0..rounds {
        let start = Instant::now();
        let mut writer = Writer::new(std::fs::File::create(output)?, threads);
        for (name, modified) in &members {
            writer
                .begin(name, *modified)
                .map_err(|error| format!("{error:?}"))?;
            let mut file = std::fs::File::open(format!("{folder}/{name}"))?;
            loop {
                let count = file.read(&mut buffer)?;
                if count == 0 {
                    break;
                }
                writer
                    .write(&buffer[..count])
                    .map_err(|error| format!("{error:?}"))?;
            }
        }
        writer.finish().map_err(|error| format!("{error:?}"))?;
        println!("{} ms", start.elapsed().as_micros() as f64 / 1000.0);
    }
    let ours = BufReader::new(std::fs::File::open(output)?);
    let theirs = BufReader::new(std::fs::File::open(archive)?);
    let bytes = compare(ours, theirs)?;
    println!("{} members, {bytes} bytes, same", members.len());
    Ok(())
}

fn compare(
    mut ours: impl Read,
    mut theirs: impl Read,
) -> Result<usize, Box<dyn std::error::Error>> {
    let (mut one, mut other) = (vec![0; 1 << 16], vec![0; 1 << 16]);
    let mut place = 0;
    loop {
        let count = ours.read(&mut one)?;
        if count == 0 {
            break;
        }
        theirs.read_exact(&mut other[..count])?;
        if let Some(index) = (0..count).find(|index| one[*index] != other[*index]) {
            return Err(format!("differs at {}", place + index).into());
        }
        place += count;
    }
    if theirs.read(&mut one[..1])? != 0 {
        return Err(format!("too short at {place}").into());
    }
    Ok(place)
}

#[test]
fn require_a_rewrite_before_comparing() {
    assert_eq!(counts("2", "0"), Ok((2, 0)));
    assert!(counts("0", "1").is_err());
    assert!(counts("-1", "1").is_err());
    assert!(counts("1", "bad").is_err());
}

#[test]
fn compare_through_the_last_byte() {
    let bytes = vec![1; (1 << 16) + 1];
    let full = bytes.as_slice();
    let short = &full[..full.len() - 1];
    assert_eq!(compare(full, full).unwrap(), full.len());
    assert!(compare(short, full).is_err());
    assert!(compare(full, short).is_err());
    assert!(compare(&b"a"[..], &b"b"[..]).is_err());
}
