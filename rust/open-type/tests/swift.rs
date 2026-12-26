mod cases;

use std::fs;
use std::path::PathBuf;

const REPO_FONTS: [&str; 6] = [
    "skins/OfficialSkins/Fonts/OpenSans-Regular.ttf",
    "skins/OfficialSkins/Fonts/OpenSans-Italic.ttf",
    "skins/OfficialSkins/Fonts/OpenSans-SemiBold.ttf",
    "skins/OfficialSkins/Fonts/OpenSans-SemiBoldItalic.ttf",
    "Resources/fonts/SFCompactRounded-Semibold.otf",
    "packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf",
];

fn repo_root() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).parent().unwrap().parent().unwrap().to_path_buf()
}

#[test]
fn recorded_swift_answers_match() {
    let root = repo_root();
    let repo_fonts: Vec<Vec<u8>> =
        REPO_FONTS.iter().map(|rel| fs::read(root.join(rel)).unwrap_or_else(|e| panic!("{rel}: {e}"))).collect();
    let answers = include_str!("answers.txt");
    let mut checked = 0usize;
    let mut buf = Vec::new();
    for line in answers.lines() {
        let (case_id, _) = line.rsplit_once(' ').expect("case line");
        buf.clear();
        if let Some(rel) = case_id.strip_prefix("repo:") {
            let idx = REPO_FONTS.iter().position(|&r| r == rel).expect("repo font");
            cases::check_font(case_id, &repo_fonts[idx], true, false, &mut buf).expect("check repo");
        } else if let Some(id) = case_id.strip_prefix("crafted:") {
            let seed: u64 = id.parse().expect("seed");
            let bytes = cases::generate_crafted(seed, &repo_fonts);
            cases::check_font(case_id, &bytes, false, false, &mut buf).expect("check crafted");
        } else {
            panic!("unexpected case id {case_id}");
        }
        let actual = String::from_utf8(buf.clone()).expect("utf8");
        assert_eq!(actual.trim_end(), line, "mismatch on {case_id}");
        checked += 1;
    }
    assert!(checked >= 12_506, "only {checked} cases");
}
