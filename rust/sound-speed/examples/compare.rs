#[path = "../tests/corpus/mod.rs"]
mod corpus;

use corpus::Dice;
use std::error::Error;
use std::fs::{File, read, write};
use std::io::{BufWriter, Write};
use std::time::Instant;
use telegram_sound_speed::SoundSpeed;

const SILENCE: usize = 1 << 20;

fn main() -> Result<(), Box<dyn Error>> {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    let words: Vec<&str> = arguments.iter().map(String::as_str).collect();
    match words[..] {
        ["cases", seed, count, cases, answers] => {
            let (mut cases, mut answers) = (BufWriter::new(File::create(cases)?), BufWriter::new(File::create(answers)?));
            for case in corpus::cases(seed.parse()?, count.parse()?) {
                cases.write_all(&case.bytes())?;
                answers.write_all(&case.answer())?;
            }
            cases.flush()?;
            answers.flush()?;
        }
        ["speech", sample_rate, channels, seconds, path] => {
            let (sample_rate, channels) = (sample_rate.parse()?, channels.parse()?);
            let sound = corpus::speech(&mut Dice::new(1), sample_rate, sample_rate * seconds.parse::<usize>()?);
            let samples = sound.iter().flat_map(|sample| std::iter::repeat_n(sample.to_le_bytes(), channels));
            write(path, samples.flatten().collect::<Vec<u8>>())?;
        }
        ["time", sound, sample_rate, channels, frames, speed, gain, times] => {
            let mut sound = read(sound)?;
            let length = sound.len();
            sound.resize(length + SILENCE, 0);
            let channels = channels.parse()?;
            let mut sound_speed = SoundSpeed::new(sample_rate.parse()?, channels).ok_or("a wrong format")?;
            let mut output = vec![0; frames.parse::<usize>()? * channels * 2];
            let (speed, gain) = (speed.parse()?, gain.parse()?);
            let (mut place, mut measured, mut hash) = (0, Vec::new(), 0);
            while place < length {
                let start = Instant::now();
                let wanted = sound_speed.input_len(output.len(), speed);
                place += sound_speed.render(&sound[place..][..wanted], &mut output, speed, gain).taken;
                measured.extend((start.elapsed().as_nanos() as u32).to_le_bytes());
                hash ^= corpus::fingerprint(&output).rotate_left(measured.len() as u32 / 4 % 64);
            }
            write(times, measured)?;
            println!("{hash:x}");
        }
        _ => return Err("cases SEED COUNT CASES ANSWERS, speech RATE CHANNELS SECONDS FILE, time SOUND RATE CHANNELS FRAMES SPEED GAIN TIMES".into()),
    }
    Ok(())
}
