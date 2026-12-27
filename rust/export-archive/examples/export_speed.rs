use std::fs;
use std::hash::{BuildHasher, RandomState};
use std::path::Path;
use std::time::Instant;
use telegram_export_archive::{Error, Host, Settings, write};

struct System;

impl Host for System {
    fn fill_random(&mut self, bytes: &mut [u8]) -> Result<(), Error> {
        bytes.fill_with(|| RandomState::new().hash_one(0) as u8);
        Ok(())
    }

    fn available_capacity(&mut self, _: &Path) -> Option<i64> {
        None
    }

    fn is_cancelled(&mut self) -> bool {
        false
    }

    fn progress(&mut self, _: f64) {}
}

fn peak() -> String {
    let status = fs::read_to_string("/proc/self/status").unwrap_or_default();
    let line = status.lines().find_map(|line| line.strip_prefix("VmHWM:"));
    line.map_or("unknown".into(), |peak| peak.trim().into())
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    let [folder, destination, iterations, rounds] = &arguments[..] else {
        return Err("a folder, a destination, the iterations of the password and the rounds".into());
    };
    let mut settings = Settings::new("bench", "Kp7=mXq2!r");
    (settings.iterations, settings.removes_source_files) = (iterations.parse()?, false);
    let before = peak();
    let mut times = Vec::new();
    for _ in 0..rounds.parse()? {
        let start = Instant::now();
        let export = write(folder.as_ref(), destination.as_ref(), &settings, &mut System)?;
        times.push(start.elapsed().as_millis());
        fs::remove_dir_all(export)?;
    }
    times.sort();
    let (least, middle, most) = (times[0], times[times.len() / 2], times[times.len() - 1]);
    println!("min {least} median {middle} worst {most} ms, peak {}, before {before}", peak());
    Ok(())
}
