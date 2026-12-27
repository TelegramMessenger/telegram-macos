#![forbid(unsafe_code)]

use std::{env, error::Error, fs, hint::black_box, path::Path, time::Instant};
use telegram_skin_folder::{Files, Versions, pack, split};

type Result<T> = std::result::Result<T, Box<dyn Error>>;

fn read(root: &Path) -> Result<Files> {
    let mut files = Files::new();
    for dir in ["", "components", "replacements", "icons"] {
        let path = root.join(dir);
        if !path.is_dir() {
            continue;
        }
        for entry in fs::read_dir(path)? {
            let path = entry?.path();
            if path.is_file() {
                let name = path.strip_prefix(root)?.to_str().ok_or("Invalid file name")?.replace('\\', "/");
                files.insert(name, fs::read_to_string(path)?);
            }
        }
    }
    Ok(files)
}

fn run<T: PartialEq>(n: u32, expected: &T, mut body: impl FnMut() -> Result<T>) -> Result<()> {
    let mut last = body()?;
    if last != *expected {
        return Err("Result differs from Swift".into());
    }
    if n == 0 {
        return Ok(());
    }
    let start = Instant::now();
    for _ in 0..n {
        last = black_box(body()?);
    }
    let elapsed = start.elapsed();
    if last != *expected {
        return Err("Result changed during the run".into());
    }
    println!("{}", elapsed.as_nanos() / u128::from(n));
    Ok(())
}

fn main() -> Result<()> {
    let args: Vec<_> = env::args().collect();
    let [_, dir, operation, count] = args.as_slice() else {
        return Err("Expected DIR pack|split COUNT".into());
    };
    let root = Path::new(dir);
    let n = count.parse()?;
    let mut versions = Versions::new();
    for line in fs::read_to_string(root.join("versions"))?.lines() {
        let (key, value) = line.rsplit_once(' ').ok_or("Missing version")?;
        versions.insert(key.into(), value.parse()?);
    }
    let input = read(&root.join("input"))?;
    let skin = fs::read_to_string(root.join("skin"))?;
    match operation.as_str() {
        "pack" => run(n, &skin, || Ok(pack(&input, &versions)?)),
        "split" => run(n, &read(&root.join("output"))?, || Ok(split(&skin, &versions)?)),
        _ => Err("Expected pack or split".into()),
    }
}
