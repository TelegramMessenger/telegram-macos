#![cfg(test)]

use loom_motion::{FrameAsk, FrameInfo, FrameShown, FrameStore, MediaEvent, frame_key};
use std::collections::BTreeSet;
use telegram_frame_source::parse_named_key;

const ICON: &str = "frames:menu.menu_smile:once:end=first:tint:rate=60:play=";

#[derive(Default)]
struct Menu {
    store: FrameStore,
    opens: usize,
    requested: BTreeSet<usize>,
}

impl Menu {
    fn draw(&mut self, time: f64, play: usize) -> [FrameShown; 2] {
        self.store.begin(1, time, true, false);
        let rows = [play, 0].map(|count| format!("{ICON}{count}"));
        let shown = [
            self.store.show(1, 1, &rows[0], 36, 36, true),
            self.store.show(1, 2, &rows[1], 36, 36, true),
        ];
        self.store.end(1);
        while let Some(ask) = self.store.take_ask() {
            match ask {
                FrameAsk::Open { key } => {
                    self.opens += 1;
                    let named = parse_named_key(&key).unwrap();
                    assert_eq!(
                        (named.prefix.as_str(), named.name.as_str()),
                        ("menu", "menu_smile")
                    );
                    self.store.opened(
                        &key,
                        FrameInfo {
                            width: 36,
                            height: 36,
                            frames: 12,
                            rate: 60,
                            tintable: true,
                        },
                    );
                }
                FrameAsk::Frames {
                    request,
                    frame,
                    first,
                    count,
                    step,
                } => {
                    assert_eq!((frame.width, frame.height), (36, 36));
                    let mut pixels = Vec::new();
                    for i in 0..count {
                        let index = first + i * step;
                        self.requested.insert(index);
                        pixels.extend(std::iter::repeat_n(index as u8, 36 * 36 * 4));
                    }
                    assert!(self.store.deliver(request, 36 * 4, &pixels));
                }
                FrameAsk::Close { .. } => panic!("a visible icon was closed"),
            }
        }
        shown
    }
}

#[test]
fn the_icon_rests_on_its_first_frame_and_plays_once_on_each_entry() {
    let mut menu = Menu::default();
    for tick in 0..60 {
        menu.draw(tick as f64 / 60., 0);
    }
    assert_eq!(menu.requested, BTreeSet::from([0]));
    for play in 1..=2 {
        let mut frames = BTreeSet::new();
        let mut ends = 0;
        for tick in 0..60 {
            let [active, idle] = menu.draw(play as f64 + tick as f64 / 60., play);
            assert!(active.tintable && idle.tintable);
            assert_eq!(idle.index, Some(0));
            assert!(!idle.moves && idle.events.is_empty());
            frames.insert(active.index.unwrap());
            ends += active
                .events
                .iter()
                .filter(|event| matches!(event, MediaEvent::Ended { frame: 11 }))
                .count();
            if tick > 12 {
                assert_eq!(active.index, Some(0));
                assert!(!active.moves);
            }
        }
        assert!(frames.len() > 3);
        assert_eq!(ends, 1);
    }
    assert_eq!(menu.opens, 1);
    assert_eq!(menu.requested.len(), 12);
}

#[test]
fn disabled_menu_animations_request_only_the_tintable_first_frame() {
    let mut menu = Menu::default();
    for tick in 0..120 {
        let rows = menu.draw(tick as f64 / 60., 0);
        if tick > 2 {
            assert!(rows.iter().all(|row| row.tintable
                && !row.moves
                && row.index == Some(0)
                && row.events.is_empty()));
        }
    }
    assert_eq!(menu.opens, 1);
    assert_eq!(menu.requested, BTreeSet::from([0]));
}

#[test]
fn only_the_menu_frame_key_goes_to_the_menu_resolver() {
    assert_eq!(frame_key(&format!("{ICON}0")), Some("menu.menu_smile"));
    for other in [
        "lottie:menu_smile",
        "lottie:menu_smile:menu",
        "lottie:menu_smile:menu:hot",
        "lottie:menu_lighting:once",
    ] {
        assert_eq!(frame_key(other), None);
    }
}
