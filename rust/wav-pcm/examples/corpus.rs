#[path = "../tests/support/mod.rs"]
mod cases;
use telegram_wav_pcm::{Failure, decode_wav};
fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}
fn main() {
    let mode = std::env::args().nth(1).unwrap();
    let corpus = if mode.starts_with("extra-") {
        cases::extra_corpus()
    } else if mode.starts_with("cap-") {
        cases::standard_file_cap_corpus()
    } else if mode.starts_with("invalid-") {
        cases::directed_invalid_corpus()
    } else if mode.starts_with("boundary-") {
        cases::boundary_corpus()
    } else {
        cases::corpus()
    };
    for c in corpus {
        if mode.ends_with("input") {
            let l = c.limits;
            println!(
                "{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}",
                c.extension,
                hex(&c.data),
                l.max_file_bytes,
                l.max_seconds,
                l.max_payload_bytes,
                l.min_sample_rate,
                l.max_sample_rate,
                l.max_channels
            );
        } else {
            match decode_wav(&c.data, c.extension, c.limits) {
                Ok(v) => println!("ok {}", hex(&v)),
                Err(Failure::Unsupported) => println!("unsupported"),
                Err(Failure::Malformed) => println!("malformed"),
                Err(Failure::TooLarge) => println!("tooLarge"),
                Err(Failure::TooLong) => println!("tooLong"),
            }
        }
    }
}
