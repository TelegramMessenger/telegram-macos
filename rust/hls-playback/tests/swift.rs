mod support;

use support::{part, part_answer, playlist, playlist_answer};

const GROUP: u64 = 250;
const START: u64 = 0xcbf2_9ce4_8422_2325;

fn hash(lines: impl Iterator<Item = String>) -> u64 {
    lines.fold(START, |hash, line| {
        let bytes = line.bytes().chain([b'\n']);
        bytes.fold(hash, |hash, byte| (hash ^ u64::from(byte)).wrapping_mul(0x100_0000_01b3))
    })
}

fn check(kind: &str, answer: impl Fn(u64) -> String) {
    let known = include_str!("swift.txt").lines().filter_map(|line| line.strip_prefix(kind));
    let mut count = 0;
    for (group, known) in (0..).zip(known) {
        let seeds = group * GROUP..(group + 1) * GROUP;
        assert_eq!(format!(" {:016x}", hash(seeds.clone().map(&answer))), known, "{kind}, seeds {seeds:?}");
        count += 1;
    }
    assert_eq!(count, 80);
}

#[test]
fn parts_are_read_as_in_swift() {
    check("parts", |seed| part_answer(&part(seed)));
}

#[test]
fn playlists_are_read_as_in_swift() {
    check("playlists", |seed| playlist_answer(&playlist(seed)));
}
