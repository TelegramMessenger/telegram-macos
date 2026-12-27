use std::{fs, time::Instant};
use telegram_h264_units::{decoder_configuration, sample};
fn result(xs: &[&[u8]]) -> Vec<u8> {
    let mut out = Vec::new();
    fn emit(out: &mut Vec<u8>, v: Option<Vec<u8>>) {
        if let Some(v) = v {
            out.push(1);
            out.extend_from_slice(&(v.len() as u32).to_le_bytes());
            out.extend_from_slice(&v)
        } else {
            out.push(0)
        }
    }
    emit(&mut out, decoder_configuration(xs[0]));
    for x in xs {
        emit(&mut out, Some(sample(x)))
    }
    out
}
fn main() {
    let selected = std::env::args().nth(1);
    for name in ["720", "1080", "2160"] {
        if selected.as_ref().is_some_and(|x| x != name) {
            continue;
        }
        let data = fs::read(format!("{name}.packets")).unwrap();
        let e = fs::read(format!("{name}.expected")).unwrap();
        let mut p = &data[..];
        let mut packets = vec![];
        while !p.is_empty() {
            let n = u32::from_le_bytes(p[..4].try_into().unwrap()) as usize;
            packets.push(&p[4..4 + n]);
            p = &p[4 + n..]
        }
        let mut times = vec![];
        for i in 0..12 {
            let start = Instant::now();
            let got = result(std::hint::black_box(&packets));
            let t = start.elapsed();
            assert_eq!(got, e);
            if i >= 3 {
                times.push(t.as_secs_f64() * 1000.)
            }
        }
        times.sort_by(f64::total_cmp);
        println!(
            "{name} median_ms={} min={} max={}, exact {} bytes",
            times[4],
            times[0],
            times[8],
            e.len()
        );
    }
}
