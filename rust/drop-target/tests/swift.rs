use telegram_drop_target::{Rect, Row, landing};

fn check(case: &str, expected: &str, fitted: Option<&str>) {
    let mut words = case.split(' ').map(|word| word.parse::<f64>().unwrap());
    let mut next = || words.next().unwrap();
    let horizontal = next() == 1.0;
    let hovered = next();
    let point = (next(), next());
    let rect = |next: &mut dyn FnMut() -> f64| Rect { x: next(), y: next(), width: next(), height: next() };
    let bounds = rect(&mut next);
    let count = next() as usize;
    let rows: Vec<Row> = (0..count)
        .map(|_| {
            let frame = rect(&mut next);
            let parts = next() as usize;
            Row { frame, parts: (0..parts).map(|_| rect(&mut next)).collect() }
        })
        .collect();
    let hovered = (hovered >= 0.0).then_some(hovered as usize);
    let result = landing(&rows, bounds, point, horizontal, hovered).unwrap();
    let backdrops = result.backdrops.iter().flat_map(|r| [r.x, r.y, r.width, r.height]);
    let values = result.scales.iter().copied().chain(result.offsets.iter().copied()).chain(backdrops);
    let written: String = values.map(|value| format!("{:x} ", value.to_bits())).collect();
    if fitted.is_some() {
        assert!(!horizontal, "{case}");
        let mut clipped = false;
        let old_scales = expected.split_whitespace().map(|word| f64::from_bits(u64::from_str_radix(word, 16).unwrap()));
        for ((row, old), &new) in rows.iter().zip(old_scales).zip(&result.scales) {
            let [icon, second, ..] = row.parts.as_slice() else { continue };
            let pivot = icon.x + icon.width;
            let clearance = |scale: f64| {
                let left = pivot + (second.x - pivot) * scale - bounds.x;
                left.min(bounds.width - left - second.width * scale)
            };
            if old > 1.0 && clearance(old) < 2.0 - 1e-9 {
                assert!(clearance(new) >= 2.0 - 1e-9, "{case}");
                clipped = true;
            }
        }
        assert!(clipped, "{case}");
    }
    assert_eq!(written.trim_end(), fitted.unwrap_or(expected).trim_end(), "{case}");
}

#[test]
fn matches_swift_except_where_the_second_part_crossed_the_inset() {
    let mut fitted = include_str!("fitted.txt")
        .lines()
        .map(|line| {
            let (number, answer) = line.split_once('|').unwrap();
            (number.parse::<usize>().unwrap(), answer)
        })
        .peekable();
    for (index, line) in include_str!("swift.txt").lines().enumerate() {
        let (case, expected) = line.split_once('|').unwrap();
        let corrected = fitted.next_if(|&(number, _)| number == index + 1);
        check(case, expected, corrected.map(|(_, answer)| answer));
    }
    assert!(fitted.next().is_none());
}

#[test]
fn refuses_what_is_not_a_place() {
    let bounds = Rect { x: 0.0, y: 0.0, width: 72.0, height: 300.0 };
    for bad in [f64::NAN, f64::INFINITY, 2e6] {
        assert_eq!(landing(&[], bounds, (bad, 0.0), false, None), None);
        let row = Row { frame: Rect { y: bad, ..bounds }, parts: Vec::new() };
        assert_eq!(landing(&[row], bounds, (0.0, 0.0), false, None), None);
    }
    assert_eq!(landing(&[], Rect { width: 3.0, ..bounds }, (0.0, 0.0), false, None), None);
    assert_eq!(landing(&[], Rect { height: -10.0, ..bounds }, (0.0, 0.0), true, None), None);
}
