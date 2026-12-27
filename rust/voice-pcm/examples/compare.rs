//! Reads one case a line from standard input and prints the answer, for `compare.py`.
use std::io::{BufRead, Write};
use telegram_voice_pcm::*;

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn unhex(text: &str) -> Vec<u8> {
    (0..text.len() / 2).map(|i| u8::from_str_radix(&text[2 * i..2 * i + 2], 16).unwrap()).collect()
}

fn main() {
    let mut out = std::io::BufWriter::new(std::io::stdout().lock());
    for line in std::io::stdin().lock().lines() {
        let line = line.unwrap();
        let mut words = line.split(' ');
        let kind = words.next().unwrap();
        let first = words.next().unwrap().to_string();
        let second = words.next().unwrap().to_string();
        let chunks: Vec<Vec<u8>> = words.map(unhex).collect();
        let mut answer = String::new();
        match kind {
            "up" => match Upsampler::new(first.parse().unwrap()) {
                None => answer.push_str("nil"),
                Some(mut up) => {
                    for chunk in &chunks {
                        answer += &format!("{};", hex(&up.resample(chunk)));
                    }
                    answer += &format!("{};{}", hex(&up.finish()), hex(&up.finish()));
                }
            },
            "lin" => {
                let mut linear = LinearResampler::new(first.parse().unwrap(), second.parse().unwrap());
                for chunk in &chunks {
                    answer += &format!("{};", hex(&linear.resample_bytes(chunk)));
                }
            }
            "meter" => {
                let mut meter = WaveformMeter::default();
                for chunk in &chunks {
                    for level in meter.consume(chunk) {
                        answer += &format!("{},", level.to_bits());
                    }
                    answer.push(';');
                }
                let bits = |text: &str| f64::from_bits(text.parse().unwrap());
                answer += &format!(
                    "{} {} {} {};",
                    meter.peak, meter.peak_count, meter.mic_level_peak, meter.mic_level_peak_count
                );
                meter.trim(bits(&first), bits(&second));
                answer += &format!("{} {} {}", hex(&pcm16_bytes(&meter.samples)), meter.peak, meter.peak_count);
            }
            "wave" => {
                let source = pcm16_samples(&chunks.concat());
                match display_waveform(&source, first.parse().unwrap()) {
                    None => answer.push_str("nil"),
                    Some((bytes, peak)) => answer += &format!("{} {peak}", hex(&bytes)),
                }
            }
            "packet" => {
                let mut packet = Vec::new();
                for chunk in &chunks {
                    let mut offset = 0;
                    while offset < chunk.len() {
                        if fill_encoder_packet(&mut packet, chunk, &mut offset) {
                            answer += &format!("{}|", hex(&packet));
                            packet.clear();
                        }
                    }
                }
                answer += &hex(&packet);
            }
            _ => panic!("unknown case"),
        }
        writeln!(out, "{answer}").unwrap();
    }
}
