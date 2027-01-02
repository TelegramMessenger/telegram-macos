#![forbid(unsafe_code)]

use telegram_news_changes::{Identity, Row, changes};

fn album(id: i64) -> Row {
    Row {
        identity: Identity::Album { peer: 0, key: id },
        feedback: false,
    }
}

#[test]
fn the_difference_turns_one_feed_into_the_other() {
    let mut seed: u64 = 7;
    let mut random = |limit: u64| -> usize {
        seed = seed
            .wrapping_mul(6_364_136_223_846_793_005)
            .wrapping_add(1_442_695_040_888_963_407);
        ((seed >> 33) % limit) as usize
    };
    for _ in 0..500 {
        let left: Vec<_> = (0..12i64).filter(|_| random(3) > 0).map(album).collect();
        let mut right: Vec<_> = (0..12i64).filter(|_| random(3) > 0).map(album).collect();
        let swaps = random(4);
        for _ in 0..swaps {
            if right.len() > 1 {
                let a = random(right.len() as u64);
                let b = random(right.len() as u64);
                right.swap(a, b);
            }
        }
        let diff = changes(&left, &right, false);
        let mut result = left;
        let mut deleted = diff.deleted;
        deleted.sort_unstable_by(|a, b| b.cmp(a));
        for index in deleted {
            result.remove(index);
        }
        for index in diff.inserted {
            result.insert(index, right[index]);
        }
        assert_eq!(result, right);
    }
}

#[test]
fn a_moved_post_keeps_the_others_in_place() {
    let left: Vec<_> = (0..5i64).map(album).collect();
    let right = [left[4], left[0], left[1], left[2], left[3]];
    let diff = changes(&left, &right, false);
    assert_eq!(diff.deleted, [4]);
    assert_eq!(diff.inserted, [0]);
    assert_eq!(diff.retained, [(0, 1), (1, 2), (2, 3), (3, 4)]);
}
