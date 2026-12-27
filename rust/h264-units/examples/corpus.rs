#[path = "../tests/support/mod.rs"]
mod support;
use telegram_h264_units::{decoder_configuration, sample};
fn hex(x: &[u8]) -> String {
    x.iter().map(|b| format!("{b:02x}")).collect()
}
fn main() {
    let mode = std::env::args().nth(1).unwrap();
    let input = mode.ends_with("input");
    let cases = if mode.starts_with("edges-") {
        support::block_edges()
    } else {
        support::cases()
    };
    for v in cases {
        if input {
            println!("{}", hex(&v));
        } else {
            println!(
                "{}\t{}",
                decoder_configuration(&v)
                    .map(|d| hex(&d))
                    .unwrap_or_else(|| "-".into()),
                hex(&sample(&v))
            );
        }
    }
}
