#![forbid(unsafe_code)]

use std::collections::BTreeSet;
use telegram_news_avatars::{Avatar, FeedRuns, Pinned, Row, rebuild};

fn post(channel: Option<i64>, height: f64) -> Row {
    Row {
        height,
        channel,
        gallery_top: 40.0,
        gallery_height: 100.0,
        gallery_offset: 0.0,
    }
}

fn mode(avatar: Option<Avatar>) -> Option<u8> {
    match avatar {
        None => None,
        Some(Avatar::Own(_)) => Some(0),
        Some(Avatar::End(_)) => Some(1),
        Some(Avatar::Hidden) => Some(2),
    }
}

#[test]
fn posts_of_one_channel_share_an_avatar_and_other_rows_split_them() {
    let posts = vec![
        post(Some(7), 200.0),
        post(Some(7), 200.0),
        post(Some(8), 200.0),
        post(Some(8), 200.0),
        post(None, 200.0),
        post(Some(8), 200.0),
    ];
    let placement = rebuild(&posts, 0.0, 0.0, 300.0);
    let modes: Vec<_> = placement.rows.iter().copied().map(mode).collect();
    assert_eq!(modes, [Some(0), Some(2), Some(0), Some(2), None, Some(0)]);
    assert!(placement.pinned.is_empty());
}

#[test]
fn scrolling_reports_only_the_rows_whose_avatar_changes() {
    let posts = vec![
        post(Some(7), 200.0),
        post(Some(7), 200.0),
        post(Some(8), 200.0),
    ];
    let mut runs = FeedRuns::default();
    let initial = runs.rebuild(posts, 0.0, 0.0, 300.0);
    assert_eq!(mode(initial.rows[2]), Some(0));

    let still = runs.scroll(0.0, 0.0, 300.0, &[]);
    assert!(still.updates.iter().all(|u| !u.changed));

    let pinned = runs.scroll(50.0, 0.0, 300.0, &[]);
    let changed: Vec<_> = pinned.updates.iter().filter(|u| u.changed).map(|u| u.index).collect();
    assert_eq!(changed, [0]);
    assert_eq!(pinned.pinned, [Pinned { first: 0, owner: 0, x: 0.0, y: 12.0 }]);

    let ended = runs.scroll(390.0, 0.0, 300.0, &[]);
    let changed: Vec<_> = ended.updates.iter().filter(|u| u.changed).map(|u| u.index).collect();
    assert_eq!(changed, [1]);
    assert_eq!(mode(ended.updates.iter().find(|u| u.index == 1).map(|u| u.avatar)), Some(1));

    let back = runs.scroll(0.0, 0.0, 300.0, &[]);
    let changed: Vec<_> = back.updates.iter().filter(|u| u.changed).map(|u| u.index).collect();
    assert_eq!(changed, [0, 1]);
}

#[test]
fn a_scrolled_gallery_moves_the_pinned_avatar_without_rebuilding() {
    let mut runs = FeedRuns::default();
    let initial = runs.rebuild(vec![post(Some(7), 400.0)], 60.0, 0.0, 300.0);
    assert_eq!(initial.pinned.first().map(|p| p.x), Some(0.0));
    let scrolled = runs.scroll(60.0, 0.0, 300.0, &[(0, 25.0)]);
    assert_eq!(scrolled.pinned.first().map(|p| p.x), Some(-25.0));
    let reset = runs.scroll(60.0, 0.0, 300.0, &[]);
    assert_eq!(reset.pinned.first().map(|p| p.x), Some(0.0));
}

#[test]
fn any_way_of_scrolling_ends_like_a_fresh_placement() {
    let posts: Vec<_> = (0..200)
        .map(|i| {
            let channel = (i % 11 != 0).then_some((i / 3) as i64);
            let height = (120 + (i * 37) % 300) as f64;
            post(channel, height)
        })
        .collect();
    let mut runs = FeedRuns::default();
    let mut state = runs.rebuild(posts.clone(), 0.0, 0.0, 300.0).rows;
    let mut top = 0.0f64;
    for step in 0..400usize {
        top = if step % 40 == 0 {
            ((step * 7919) % 50_000) as f64
        } else {
            (top + ((step * 31) % 260) as f64 - 110.0).max(0.0)
        };
        let scroll = runs.scroll(top, 0.0, 300.0, &[]);
        for update in scroll.updates {
            state[update.index] = Some(update.avatar);
        }
        let fresh = rebuild(&posts, top, 0.0, 300.0);
        let near: BTreeSet<_> = fresh.pinned.iter().map(|p| p.first).collect();
        let kept: Vec<_> = scroll.pinned.into_iter().filter(|p| near.contains(&p.first)).collect();
        assert_eq!(kept, fresh.pinned, "top={top}");
        assert_eq!(state, fresh.rows, "top={top}");
    }
}

#[test]
fn suspending_clears_cached_avatars_and_next_scroll_rebuilds_them() {
    let posts = vec![
        post(Some(7), 200.0),
        post(Some(7), 200.0),
        post(Some(8), 200.0),
    ];
    let mut runs = FeedRuns::default();
    let initial = runs.rebuild(posts.clone(), 50.0, 0.0, 300.0);
    assert_eq!(initial.pinned, [Pinned { first: 0, owner: 0, x: 0.0, y: 12.0 }]);
    runs.suspend();
    let resumed = runs.scroll(50.0, 0.0, 300.0, &[]);
    assert_eq!(resumed.pinned, initial.pinned);
    assert_eq!(resumed.updates.len(), 3);
}
