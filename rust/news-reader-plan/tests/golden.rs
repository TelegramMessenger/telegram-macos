use telegram_news_reader_plan::{cache_stamp, eviction_indices, prepare};

#[test]
fn original_swift_golden() {
    let mut count = 0;
    for line in include_str!("swift.tsv").lines() {
        let (input, expected) = line.split_once('\t').unwrap();
        let mut fields = input.split_whitespace();
        let tag = fields.next().unwrap();
        let a: usize = fields.next().unwrap().parse().unwrap();
        let b: usize = fields.next().unwrap().parse().unwrap();
        let actual = if tag == "p" {
            let flags: Vec<u8> = fields
                .next()
                .unwrap_or("")
                .bytes()
                .map(|v| v - b'0')
                .collect();
            let mut states = vec![0; flags.len()];
            assert!(prepare(&flags, a, b & 1 != 0, b & 2 != 0, b & 4 != 0, &mut states));
            states.into_iter().map(|v| char::from(b'0' + v)).collect::<String>()
        } else {
            let entries: Vec<_> = fields
                .map(|v| {
                    let stamp: u64 = v.parse().unwrap();
                    cache_stamp(stamp >> 1, stamp & 1 != 0).unwrap()
                })
                .collect();
            let mut indices = vec![0; entries.len()];
            let n = eviction_indices(&entries, a, b, &mut indices).unwrap();
            indices[..n].iter().map(usize::to_string).collect::<Vec<_>>().join(",")
        };
        assert_eq!(actual, if expected == "-" { "" } else { expected }, "case {count}");
        count += 1;
    }
    assert_eq!(count, 143);
}
