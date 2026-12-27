#![forbid(unsafe_code)]

use telegram_news_changes::rows::{Edit, Source};

fn compare(line: &str) {
    let mut fields = line.split_whitespace().map(|s| s.parse::<i64>().unwrap());
    let mut next = || fields.next().unwrap();
    let heights: Vec<_> = (0..next()).map(|_| next() as f64 / 4.0).collect();
    let deleted: Vec<_> = (0..next()).map(|_| next() as usize).collect();
    let mut pairs = || {
        (0..next())
            .map(|_| (next() as usize, next() as f64 / 4.0))
            .collect::<Vec<_>>()
    };
    let inserted = pairs();
    let updated = pairs();
    let shown = usize::try_from(next()).ok().map(|n| 0..n);
    let viewport = next() as f64 / 4.0..next() as f64 / 4.0;
    let mut total = 0.0;
    let offsets: Vec<_> = heights
        .iter()
        .map(|h| {
            let y = total;
            total += h;
            y
        })
        .collect();
    let layout = Edit {
        deleted: &deleted,
        inserted: &inserted,
        updated: &updated,
    }
    .apply(&heights, &offsets, total, shown, viewport);
    assert_eq!(layout.touches, next() == 1, "{line}");
    assert_eq!(layout.changes_heights, next() == 1, "{line}");
    assert_eq!(layout.placement_changed, next() == 1, "{line}");
    assert_eq!(layout.visible, next() as usize..next() as usize, "{line}");
    assert_eq!(layout.total_height, next() as f64 / 4.0, "{line}");
    assert_eq!(layout.sources.len(), layout.offsets.len());
    for (source, y) in layout.sources.into_iter().zip(layout.offsets) {
        let index = match source {
            Source::Previous(i) => i,
            Source::Inserted(i) => heights.len() + i,
            Source::Updated(i) => heights.len() + inserted.len() + i,
        };
        assert_eq!(index, next() as usize, "{line}");
        assert_eq!(y, next() as f64 / 4.0, "{line}");
    }
    assert!(fields.next().is_none());
}

#[test]
fn swift() {
    for line in include_str!("rows.txt").lines() {
        compare(line);
    }
    if let Some(path) = std::env::var_os("NEWS_ROWS_CASES") {
        for line in std::fs::read_to_string(path).unwrap().lines() {
            compare(line);
        }
    }
}

#[test]
fn stale_offsets_and_unusable_indices() {
    let edit = Edit {
        deleted: &[usize::MAX],
        inserted: &[(usize::MAX, 10.0)],
        updated: &[(usize::MAX, 20.0)],
    };
    let layout = edit.apply(&[2.0], &[], 2.0, None, 2.0..12.0);
    assert_eq!(layout.sources, [Source::Previous(0), Source::Inserted(0)]);
    assert_eq!(layout.offsets, [0.0, 2.0]);
    assert!(layout.placement_changed);
    assert_eq!(layout.visible, 1..2);
    assert!(!layout.touches);
}

#[test]
fn non_finite_heights() {
    let edit = Edit {
        deleted: &[],
        inserted: &[],
        updated: &[(0, f64::NAN)],
    };
    let layout = edit.apply(&[2.0, 1.0], &[0.0, 2.0], 3.0, Some(0..1), 0.0..2.0);
    assert!(layout.total_height.is_nan());
    assert_eq!(layout.visible, 0..1);
    assert!(layout.placement_changed);
    assert!(!layout.touches);
    assert!(!layout.changes_heights);
}

#[test]
fn repeated_deletions_cross_the_last_insertion() {
    let edit = Edit {
        deleted: &[5, 1, 1, usize::MAX],
        inserted: &[(1, 2.0), (1, 3.0), (3, 4.0), (23, 5.0)],
        updated: &[(4, 6.0)],
    };
    let layout = edit.apply(&[1.0; 20], &[], 20.0, None, 0.0..20.0);
    let mut expected = vec![
        Source::Previous(0),
        Source::Inserted(1),
        Source::Inserted(0),
        Source::Inserted(2),
        Source::Updated(0),
        Source::Previous(4),
    ];
    expected.extend((6..20).map(Source::Previous));
    expected.push(Source::Inserted(3));
    assert_eq!(layout.sources, expected);
    assert_eq!(layout.total_height, 36.0);
}

#[test]
fn equal_indices_at_the_old_end_can_still_displace_an_insert() {
    let edit = Edit {
        deleted: &[],
        inserted: &[(2, 1.0), (2, 2.0), (4, 3.0), (usize::MAX, 4.0)],
        updated: &[],
    };
    let layout = edit.apply(&[8.0, 9.0], &[], 0.0, None, 0.0..30.0);
    assert_eq!(
        layout.sources,
        [
            Source::Previous(0),
            Source::Previous(1),
            Source::Inserted(1),
            Source::Inserted(0),
            Source::Inserted(2),
            Source::Inserted(3),
        ]
    );
}
