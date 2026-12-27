#[path = "../tests/cases/mod.rs"]
mod cases;

use std::env;
use std::fs;
use std::io::{self, BufRead, BufWriter, Write};
use std::path::Path;

const REPO_FONTS: [&str; 6] = [
    "skins/OfficialSkins/Fonts/OpenSans-Regular.ttf",
    "skins/OfficialSkins/Fonts/OpenSans-Italic.ttf",
    "skins/OfficialSkins/Fonts/OpenSans-SemiBold.ttf",
    "skins/OfficialSkins/Fonts/OpenSans-SemiBoldItalic.ttf",
    "Resources/fonts/SFCompactRounded-Semibold.otf",
    "packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf",
];

fn load_repo_fonts(repo: &Path) -> Vec<Vec<u8>> {
    REPO_FONTS.iter().map(|rel| fs::read(repo.join(rel)).unwrap_or_else(|e| panic!("{rel}: {e}"))).collect()
}

fn main() -> io::Result<()> {
    let args: Vec<String> = env::args().collect();
    let repo = Path::new(args.get(1).map(String::as_str).unwrap_or("."));
    let mode = args.get(2).map(String::as_str).unwrap_or("all");
    let stdout = io::stdout();
    let mut out = BufWriter::new(stdout.lock());
    match mode {
        "files" => {
            let stdin = io::stdin();
            for line in stdin.lock().lines() {
                let path = line?;
                if path.is_empty() {
                    continue;
                }
                let bytes = fs::read(&path)?;
                let label = format!("file:{path}");
                cases::check_font(&label, &bytes, true, false, &mut out)?;
                out.flush()?;
            }
        }
        "crafted" => {
            let start: u64 = args.get(3).and_then(|s| s.parse().ok()).unwrap_or(0);
            let end: u64 = args.get(4).and_then(|s| s.parse().ok()).unwrap_or(200_000);
            let repo_fonts = load_repo_fonts(repo);
            for seed in start..end {
                let bytes = cases::generate_crafted(seed, &repo_fonts);
                let label = format!("crafted:{seed}");
                cases::check_font(&label, &bytes, false, false, &mut out)?;
            }
        }
        "detail" => {
            let case = args.get(3).map(String::as_str).unwrap_or("");
            if let Some(path) = case.strip_prefix("file:") {
                let bytes = fs::read(path)?;
                cases::check_font(case, &bytes, true, true, &mut out)?;
            } else if let Some(id) = case.strip_prefix("crafted:") {
                let seed: u64 = id.parse().unwrap_or(0);
                let repo_fonts = load_repo_fonts(repo);
                let bytes = cases::generate_crafted(seed, &repo_fonts);
                cases::check_font(case, &bytes, false, true, &mut out)?;
            }
        }
        _ => {
            let repo_fonts = load_repo_fonts(repo);
            for (rel, bytes) in REPO_FONTS.iter().zip(&repo_fonts) {
                let label = format!("repo:{rel}");
                cases::check_font(&label, bytes, true, false, &mut out)?;
            }
            for seed in 0..200_000u64 {
                let bytes = cases::generate_crafted(seed, &repo_fonts);
                let label = format!("crafted:{seed}");
                cases::check_font(&label, &bytes, false, false, &mut out)?;
            }
        }
    }
    out.flush()
}
