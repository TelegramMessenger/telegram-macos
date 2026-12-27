use telegram_emoji_glyphs::sequences;

#[test]
fn glyphs_match_swift() {
    let rows: Vec<_> = include_str!("swift.txt")
        .lines()
        .map(|line| {
            let fields: Vec<_> = line.split('\t').collect();
            assert_eq!(fields.len(), 3);
            fields
        })
        .collect();
    let names: Vec<_> = rows.iter().map(|row| row[0]).collect();
    for skip in [false, true] {
        let result = sequences(&names, skip);
        assert_eq!(result.ends.len(), names.len());
        let mut start = 0;
        for (row, end) in rows.iter().zip(result.ends) {
            let expected = row[1 + usize::from(skip)];
            let bytes: Vec<_> = expected
                .split(',')
                .filter(|&s| s != "-")
                .map(|s| u8::from_str_radix(s, 16).unwrap())
                .collect();
            assert_eq!(&result.text.as_bytes()[start..end], bytes, "{}", row[0]);
            start = end;
        }
        assert_eq!(start, result.text.len());
    }
}
