use crate::avatar_video::{words, write};
use loom_bridge::{LoomBridgeAnswer, border, find, keep};
use std::sync::Mutex;
use telegram_particles::emoji_pattern::Set;
use telegram_qr_placement::{Export, Page, Picture, Rect, View, card};

border! {
    answer telegram_qr_page_open = open;
}
border! {
    fill telegram_qr_page_frame = frame;
    fill telegram_qr_page_pattern = pattern;
    fill telegram_qr_export = export;
    fill telegram_qr_card = place_card;
}

const SYMBOL: u32 = 0;
const MODEL: u32 = 1;
const EMOJI: u32 = 2;
const NOTHING: u32 = 3;

#[repr(C)]
#[derive(Clone, Copy, Default)]
struct Sprite {
    key: i64,
    center: [f64; 2],
    scale: f64,
    degrees: f64,
    opacity: f32,
    light: f32,
    kind: u32,
    set: u32,
    index: u32,
    group: u32,
}

const ENTRY: usize = size_of::<Sprite>();

impl Sprite {
    fn bytes(&self) -> [u8; ENTRY] {
        let pair = |first: u32, second: u32| {
            let mut bytes = [0; 8];
            let (left, right) = bytes.split_at_mut(4);
            left.copy_from_slice(&first.to_ne_bytes());
            right.copy_from_slice(&second.to_ne_bytes());
            bytes
        };
        let mut bytes = [0; ENTRY];
        let words = [
            self.key.to_ne_bytes(),
            self.center[0].to_ne_bytes(),
            self.center[1].to_ne_bytes(),
            self.scale.to_ne_bytes(),
            self.degrees.to_ne_bytes(),
            pair(self.opacity.to_bits(), self.light.to_bits()),
            pair(self.kind, self.set),
            pair(self.index, self.group),
        ];
        bytes.copy_from_slice(words.as_flattened());
        bytes
    }
}

fn hand_over(
    card: [f64; 7],
    count: usize,
    sprites: impl Iterator<Item = Sprite>,
    output: &mut [u8],
) -> Option<()> {
    let (head, room) = output.split_first_chunk_mut::<ENTRY>()?;
    let (entries, []) = room.as_chunks_mut::<ENTRY>() else {
        return None;
    };
    let [x, y, width, height, scale, center_x, center_y] = card.map(f64::to_bits);
    let count_word = u64::try_from(count).ok()?;
    let words = [x, y, width, height, scale, center_x, center_y, count_word];
    head.copy_from_slice(words.map(u64::to_ne_bytes).as_flattened());
    if let Some(entries) = entries.get_mut(..count) {
        for (entry, sprite) in entries.iter_mut().zip(sprites) {
            *entry = sprite.bytes();
        }
    }
    Some(())
}

fn open(_: u64, _: &[u8]) -> LoomBridgeAnswer {
    keep(|_| 0, || Some(Mutex::new(Page::default())))
}

fn with<T>(id: u64, work: impl FnOnce(&mut Page) -> Option<T>) -> Option<T> {
    let page = find::<Mutex<Page>>(id)?;
    let mut page = page.lock().ok()?;
    work(&mut page)
}

fn frame(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let answer = with(id, |page| {
        let (words, []) = input.as_chunks::<8>() else {
            return None;
        };
        let (now, drags) = words.split_first_chunk::<7>()?;
        let (drags, []) = drags.as_chunks::<4>() else {
            return None;
        };
        for drag in drags {
            let [x, y, ended, time] = drag.map(f64::from_ne_bytes);
            page.drag([x, y], ended != 0.0, time);
        }
        let [time, width, height, x, y, across, along] = now.map(f64::from_ne_bytes);
        page.tilt.point(Some([x, y]), [across, along]);
        page.tilt.step();
        let mesh = page.mesh([width, height], time).map_or([0.0; 4], numbers);
        let active = f64::from(u8::from(page.is_active(time)));
        Some([active, mesh[0], mesh[1], mesh[2], mesh[3]])
    });
    answer.is_some_and(|answer| write(output, answer.map(f64::to_bits)))
}

fn place_card(shows_username: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(screen) = words(input).map(|screen: [u64; 2]| screen.map(f64::from_bits)) else {
        return false;
    };
    write(
        output,
        numbers(card(screen, shows_username != 0)).map(f64::to_bits),
    )
}

fn numbers(
    Rect {
        origin: [x, y],
        size: [width, height],
    }: Rect,
) -> [f64; 4] {
    [x, y, width, height]
}

fn pattern(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    live_sprites(id, input, output).is_some()
}

fn live_sprites(id: u64, input: &[u8], output: &mut [u8]) -> Option<()> {
    let (words, []) = input.as_chunks::<8>() else {
        return None;
    };
    let (view, mut rest) = words.split_first_chunk::<7>()?;
    let [width, height, x, y, time, born_at, shown_at] = view.map(f64::from_ne_bytes);
    let view = View {
        size: [width, height],
        reveal_center: [x, y],
        time,
        born_at,
    };
    let mut sets = Vec::new();
    while let Some(([at, count], files)) = rest.split_first_chunk::<2>() {
        let count = usize::try_from(u64::from_ne_bytes(*count)).ok()?;
        let (files, later) = files.split_at_checked(count)?;
        let files = files.iter().map(|file| i64::from_ne_bytes(*file)).collect();
        sets.push(Set {
            at: f64::from_ne_bytes(*at),
            files,
        });
        rest = later;
    }
    if !rest.is_empty() {
        return None;
    }
    with(id, |page| {
        if sets.is_empty() {
            gifts(
                page,
                &view,
                (!shown_at.is_nan()).then_some(shown_at),
                output,
            )
        } else {
            emoji(page, &view, &sets, output)
        }
    })
}

fn gifts(page: &mut Page, view: &View, shown_at: Option<f64>, output: &mut [u8]) -> Option<()> {
    let placed = page.gifts(view, shown_at)?;
    let symbols = placed.symbols.iter().map(|symbol| Sprite {
        kind: SYMBOL,
        key: symbol.key,
        center: symbol.point,
        scale: symbol.scale,
        degrees: symbol.degrees,
        opacity: symbol.opacity,
        light: symbol.shine.unwrap_or(0.0),
        ..Sprite::default()
    });
    let models = placed.models.iter().map(|model| Sprite {
        kind: MODEL,
        key: model.key,
        center: model.point,
        scale: model.scale,
        degrees: model.degrees,
        opacity: model.opacity,
        group: model.group.into(),
        ..Sprite::default()
    });
    let count = symbols.len() + models.len();
    hand_over([0.0; 7], count, symbols.chain(models), output)
}

fn emoji(page: &mut Page, view: &View, sets: &[Set], output: &mut [u8]) -> Option<()> {
    let placed = page.emoji(view, sets)?;
    let sprites = placed.iter().map(|emoji| {
        let [set, index] = emoji.file.unwrap_or_default();
        Sprite {
            key: emoji.key,
            center: emoji.point,
            scale: emoji.scale,
            degrees: emoji.degrees,
            opacity: emoji.opacity,
            light: 0.0,
            kind: if emoji.file.is_some() { EMOJI } else { NOTHING },
            set,
            index,
            group: emoji.group.into(),
        }
    });
    hand_over([0.0; 7], sprites.len(), sprites, output)
}

fn export(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    export_scene(input, output).is_some()
}

fn export_scene(input: &[u8], output: &mut [u8]) -> Option<()> {
    let [numbers_in @ .., pattern, files] = words::<10>(input)?;
    let [
        width,
        height,
        screen_width,
        screen_height,
        x,
        y,
        card_width,
        card_height,
    ] = numbers_in.map(f64::from_bits);
    let screen_card = Rect {
        origin: [x, y],
        size: [card_width, card_height],
    };
    let export = Export::new([width, height], [screen_width, screen_height], screen_card);
    let sprites = match pattern {
        0 => Vec::new(),
        1 => export.gifts()?,
        2 => export.emoji(usize::try_from(files).ok()?)?,
        _ => return None,
    };
    let sprites = sprites.iter().map(|sprite| {
        let (kind, index) = match sprite.picture {
            Picture::Symbol => (SYMBOL, 0),
            Picture::Model => (MODEL, 0),
            Picture::Emoji(index) => (EMOJI, index),
        };
        Sprite {
            kind,
            index,
            center: sprite.center,
            scale: sprite.side,
            degrees: sprite.degrees,
            opacity: sprite.opacity as f32,
            group: sprite.group.into(),
            ..Sprite::default()
        }
    });
    let [x, y, width, height] = numbers(export.card);
    let [center_x, center_y] = export.center;
    let card = [x, y, width, height, export.scale, center_x, center_y];
    hand_over(card, sprites.len(), sprites, output)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn packed_words(words: &[u64]) -> Vec<u8> {
        words.iter().flat_map(|word| word.to_ne_bytes()).collect()
    }

    const ROOM: usize = 1024 * ENTRY;

    fn read(entry: &[u8; ENTRY]) -> Sprite {
        let word = |at: usize| <[u8; 8]>::try_from(&entry[at * 8..][..8]).unwrap();
        let half = |at: usize| <[u8; 4]>::try_from(&entry[at * 4..][..4]).unwrap();
        Sprite {
            key: i64::from_ne_bytes(word(0)),
            center: [1, 2].map(|at| f64::from_ne_bytes(word(at))),
            scale: f64::from_ne_bytes(word(3)),
            degrees: f64::from_ne_bytes(word(4)),
            opacity: f32::from_ne_bytes(half(10)),
            light: f32::from_ne_bytes(half(11)),
            kind: u32::from_ne_bytes(half(12)),
            set: u32::from_ne_bytes(half(13)),
            index: u32::from_ne_bytes(half(14)),
            group: u32::from_ne_bytes(half(15)),
        }
    }

    fn take_list(output: &[u8]) -> ([f64; 7], Vec<Sprite>) {
        let (entries, []) = output.as_chunks::<ENTRY>() else {
            panic!("{}", output.len());
        };
        let [card @ .., count] = words::<8>(&entries[0]).unwrap();
        let (sprites, unused) = entries[1..].split_at(count as usize);
        assert!(unused.as_flattened().iter().all(|byte| *byte == 0));
        (card.map(f64::from_bits), sprites.iter().map(read).collect())
    }

    fn live(id: u64, input: &[u8]) -> Option<Vec<Sprite>> {
        let mut output = vec![0; ROOM];
        pattern(id, input, &mut output).then(|| take_list(&output).1)
    }

    fn saved(input: &[u8]) -> Option<([f64; 7], Vec<Sprite>)> {
        let mut output = vec![0; ROOM];
        export(0, input, &mut output).then(|| take_list(&output))
    }

    fn framed(id: u64, now: [f64; 7], drags: &[[f64; 4]]) -> Option<[f64; 5]> {
        let input = [&now[..], drags.as_flattened()].concat();
        let mut answer = [0; 40];
        frame(
            id,
            &packed_words(
                &input
                    .iter()
                    .map(|number| number.to_bits())
                    .collect::<Vec<_>>(),
            ),
            &mut answer,
        )
        .then(|| words(&answer).unwrap().map(f64::from_bits))
    }

    fn known(page: &Page, time: f64) -> [f64; 5] {
        let [x, y, width, height] = numbers(page.mesh([400.0, 740.0], time).unwrap());
        [
            f64::from(u8::from(page.is_active(time))),
            x,
            y,
            width,
            height,
        ]
    }

    fn twins() -> (u64, Page) {
        let (opened, mut page) = (open(0, &[]).id, Page::default());
        let drags = [
            [0.0, 0.0, 0.0, 7.0],
            [30.0, -20.0, 0.0, 7.5],
            [30.0, -20.0, 1.0, 7.5],
        ];
        page.drag([0.0; 2], false, 7.0);
        page.drag([30.0, -20.0], false, 7.5);
        page.drag([30.0, -20.0], true, 7.5);
        page.tilt.point(Some([10.0, 20.0]), [410.0, 750.0]);
        page.tilt.step();
        let answer = framed(
            opened,
            [7.5, 400.0, 740.0, 10.0, 20.0, 410.0, 750.0],
            &drags,
        );
        assert_eq!(answer, Some(known(&page, 7.5)));
        (opened, page)
    }

    const VIEW: View = View {
        size: [400.0, 740.0],
        reveal_center: [190.0, 330.0],
        time: 7.75,
        born_at: 6.5,
    };

    fn view(shown_at: f64) -> [u64; 7] {
        [400.0, 740.0, 190.0, 330.0, 7.75, 6.5, shown_at].map(f64::to_bits)
    }

    #[test]
    fn a_gift_is_handed_over_whole() {
        let (id, mut page) = twins();
        let found = live(id, &packed_words(&view(7.25))).unwrap();
        let known = page.gifts(&VIEW, Some(7.25)).unwrap();
        let (symbols, models) = found.split_at(known.symbols.len());
        assert!(symbols.len() > 100 && models.len() > 5 && models.len() == known.models.len());
        for (found, known) in symbols.iter().zip(&known.symbols) {
            assert_eq!(
                (found.kind, found.key, found.center),
                (SYMBOL, known.key, known.point)
            );
            assert_eq!((found.scale, found.degrees), (known.scale, known.degrees));
            assert_eq!(
                (found.opacity, found.light),
                (known.opacity, known.shine.unwrap_or(0.0))
            );
        }
        for (found, known) in models.iter().zip(&known.models) {
            assert_eq!(
                (found.kind, found.key, found.center),
                (MODEL, known.key, known.point)
            );
            assert_eq!((found.scale, found.degrees), (known.scale, known.degrees));
            assert_eq!(
                (found.opacity, found.group),
                (known.opacity, u32::from(known.group))
            );
        }
        assert!(symbols.iter().any(|sprite| sprite.light > 0.0));
        assert!(symbols.iter().any(|sprite| sprite.light == 0.0));
        assert!(models.iter().any(|sprite| sprite.group > 0));
        let unseen = live(id, &packed_words(&view(f64::NAN))).unwrap();
        let known = page.gifts(&VIEW, None).unwrap();
        assert!(known.symbols.len() > 100 && unseen.len() == known.symbols.len());
        assert!(unseen.iter().all(|sprite| sprite.kind == SYMBOL));
    }

    #[test]
    fn emoji_are_handed_over_with_their_set_and_file() {
        let (id, mut page) = twins();
        let [early, late, empty] = [-10.0, 7.5, 7.7].map(f64::to_bits);
        let lists = [early, 3, 41, 42, 43, late, 2, 44, (-45_i64) as u64];
        let input = [&view(f64::NAN)[..], &lists].concat();
        let found = live(id, &packed_words(&input)).unwrap();
        let sets =
            [(-10.0, vec![41, 42, 43]), (7.5, vec![44, -45])].map(|(at, files)| Set { at, files });
        let known = page.emoji(&VIEW, &sets).unwrap();
        assert!(known.len() > 60 && known.len() == found.len());
        for (found, known) in found.iter().zip(&known) {
            assert_eq!(
                (found.kind, Some([found.set, found.index])),
                (EMOJI, known.file)
            );
            assert_eq!((found.key, found.center), (known.key, known.point));
            assert_eq!((found.scale, found.degrees), (known.scale, known.degrees));
            assert_eq!(
                (found.opacity, found.group),
                (known.opacity, u32::from(known.group))
            );
        }
        for set in 0..2 {
            assert!(found.iter().any(|sprite| sprite.set == set));
        }
        let input = [&view(f64::NAN)[..], &[empty, 0]].concat();
        let found = live(id, &packed_words(&input)).unwrap();
        assert!(!found.is_empty() && found.iter().all(|sprite| sprite.kind == NOTHING));
    }

    #[test]
    fn gift_export_repeats_the_layout_and_keeps_the_glow() {
        let id = open(0, &[]).id;
        let screen = [400.0, 740.0];
        let view = [400.0, 740.0, 0.0, 0.0, 2.0, 0.0, 0.0].map(f64::to_bits);
        let sprites = live(id, &packed_words(&view)).unwrap();
        assert!(loom_bridge::loom_bridge_free(id));
        let kinds: std::collections::BTreeSet<_> = sprites.iter().map(|s| s.kind).collect();
        assert_eq!(kinds, [0, 1].into());

        let rect = numbers(card(screen, false));
        let input = [screen.as_slice(), &screen, &rect].concat();
        let words = input.into_iter().map(f64::to_bits).chain([1, 0]).collect::<Vec<_>>();
        let export = || saved(&packed_words(&words)).unwrap().1;
        let first = export();
        let layout = |sprite: &Sprite| (sprite.center, sprite.scale);
        assert!(first.iter().map(layout).eq(export().iter().map(layout)));
        assert!(first.iter().any(|sprite| sprite.kind == 1));
        let glow = first.iter().filter(|s| s.kind == 0).map(|s| s.opacity);
        let mut range = (1.0_f32, 0.0_f32);
        for opacity in glow {
            assert!(opacity > 0.0 && opacity <= 1.0);
            range = (range.0.min(opacity), range.1.max(opacity));
        }
        assert!(range.1 - range.0 > 0.3);
    }

    #[test]
    fn emoji_export_repeats_the_positions_and_all_three_indices() {
        let screen = [402.0, 874.0];
        let rect = numbers(card(screen, true));
        let input = [screen.as_slice(), &screen, &rect].concat();
        let words = input.into_iter().map(f64::to_bits).chain([2, 3]).collect::<Vec<_>>();
        let export = || saved(&packed_words(&words)).unwrap().1;
        let first = export();
        let indices: std::collections::BTreeSet<_> = first.iter().map(|s| s.index).collect();
        assert_eq!(indices, [0, 1, 2].into());
        let placement = |sprite: &Sprite| (sprite.center, sprite.index);
        assert!(first.iter().map(placement).eq(export().iter().map(placement)));
    }

    #[test]
    fn an_export_is_handed_over_whole() {
        let numbers = [360.0, 640.0, 400.0, 740.0, 50.0, 190.5, 300.0, 300.0].map(f64::to_bits);
        let ask = |pattern: u64, files: u64| {
            let input = [&numbers[..], &[pattern, files]].concat();
            saved(&packed_words(&input))
        };
        let screen_card = Rect {
            origin: [50.0, 190.5],
            size: [300.0, 300.0],
        };
        let known = Export::new([360.0, 640.0], [400.0, 740.0], screen_card);
        let gifts = known.gifts().unwrap();
        let emoji = known.emoji(3).unwrap();
        for (question, expected) in [([0, 0], &Vec::new()), ([1, 0], &gifts), ([2, 3], &emoji)] {
            let ([x, y, width, height, scale, middle_x, middle_y], found) =
                ask(question[0], question[1]).unwrap();
            let card = Rect {
                origin: [x, y],
                size: [width, height],
            };
            assert_eq!(
                (card, scale, [middle_x, middle_y]),
                (known.card, known.scale, known.center)
            );
            assert_eq!(found.len(), expected.len());
            for (found, known) in found.iter().zip(expected) {
                let picture = match found.kind {
                    SYMBOL => Picture::Symbol,
                    MODEL => Picture::Model,
                    _ => Picture::Emoji(found.index),
                };
                assert_eq!(
                    (picture, found.center, found.scale),
                    (known.picture, known.center, known.side)
                );
                assert_eq!(
                    (found.degrees, found.group),
                    (known.degrees, u32::from(known.group))
                );
                assert_eq!(found.opacity, known.opacity as f32);
            }
        }
        assert!(ask(2, 0).unwrap().1.is_empty());
        assert!(ask(3, 0).is_none());
    }

    #[test]
    fn empty_lists_keep_the_card_and_refused_calls_write_nothing() {
        let page = open(0, &[]).id;
        let mut frame = view(f64::NAN);
        frame[5] = frame[4];
        let frame = packed_words(&frame);
        let ask = |output: &mut [u8]| {
            telegram_qr_page_pattern(
                page,
                frame.as_ptr(),
                frame.len(),
                output.as_mut_ptr(),
                output.len(),
            )
        };
        let mut list = [7; ENTRY];
        assert_eq!(ask(&mut list), 0);
        assert_eq!(list, [0; ENTRY]);
        assert!(loom_bridge::loom_bridge_free(page));
        list = [7; ENTRY];
        assert_ne!(ask(&mut list), 0);
        assert_eq!(list, [0; ENTRY]);

        let scene = [
            400.0, 740.0, 400.0, 740.0, 50.0, 190.5, 300.0, 300.0, 0.0, 0.0,
        ];
        let input = packed_words(&scene.map(f64::to_bits));
        let ask = |count: usize, output: &mut [u8]| {
            telegram_qr_export(0, input.as_ptr(), count, output.as_mut_ptr(), output.len())
        };
        assert_eq!(ask(input.len(), &mut list), 0);
        let (card, sprites) = take_list(&list);
        assert_eq!(card[..4], scene[4..8]);
        assert!(sprites.is_empty());
        assert_ne!(ask(0, &mut list), 0);
        assert_eq!(list, [0; ENTRY]);
    }

    #[test]
    fn a_list_without_room_answers_the_count_and_no_sprite() {
        let (id, _) = twins();
        let live = packed_words(&view(7.25));
        let scene = [360.0, 640.0, 400.0, 740.0, 50.0, 190.5, 300.0, 300.0].map(f64::to_bits);
        let scene = packed_words(&[&scene[..], &[1, 0]].concat());
        let asks: [&dyn Fn(&mut [u8]) -> bool; 2] =
            [&|output| pattern(id, &live, output), &|output| {
                export(0, &scene, output)
            }];
        for ask in asks {
            let mut whole = vec![0; ROOM];
            assert!(ask(&mut whole));
            let count = take_list(&whole).1.len();
            assert!(count > 100);
            for room in [0, 1, count - 1] {
                let mut short = vec![0; (room + 1) * ENTRY];
                assert!(ask(&mut short));
                assert_eq!(short[..ENTRY], whole[..ENTRY]);
                assert!(short[ENTRY..].iter().all(|byte| *byte == 0));
            }
            let mut exact = vec![0; (count + 1) * ENTRY];
            assert!(ask(&mut exact));
            assert_eq!(exact, whole[..exact.len()]);
        }
    }

    #[test]
    fn a_frame_answers_the_activity_and_the_mesh() {
        let (id, mut page) = twins();
        page.tilt.point(None, [0.0; 2]);
        for number in 1..=13 {
            page.tilt.step();
            let time = 7.5 + f64::from(number) / 60.0;
            let answer = framed(id, [time, 400.0, 740.0, 0.0, 0.0, 0.0, 0.0], &[]).unwrap();
            assert_eq!(answer, known(&page, time));
            assert_eq!(answer[0], 1.0);
        }
        page.drag([5.0, 6.0], false, 60.0);
        let held = framed(
            id,
            [90.0, 0.0, 740.0, 0.0, 0.0, 0.0, 0.0],
            &[[5.0, 6.0, 0.0, 60.0]],
        );
        assert_eq!(held, Some([1.0, 0.0, 0.0, 0.0, 0.0]));
        page.drag([5.0, 6.0], true, 90.0);
        page.tilt.step();
        page.tilt.step();
        let rest = framed(
            id,
            [100.0, 400.0, 740.0, 0.0, 0.0, 0.0, 0.0],
            &[[5.0, 6.0, 1.0, 90.0]],
        );
        assert_eq!(rest, Some(known(&page, 100.0)));
        assert_eq!(rest.unwrap()[0], 0.0);
    }

    #[test]
    fn the_card_is_filled() {
        let input = [400.0, 740.0].map(f64::to_bits);
        for shows_username in [false, true] {
            let mut output = [0; 32];
            assert!(place_card(
                shows_username.into(),
                &packed_words(&input),
                &mut output
            ));
            let expected = numbers(card([400.0, 740.0], shows_username));
            assert_eq!(words(&output).unwrap().map(f64::from_bits), expected);
        }
    }

    #[test]
    fn a_wrong_question_is_refused() {
        let (id, _) = twins();
        let frame = view(7.25);
        assert!(live(0, &packed_words(&frame)).is_none());
        assert!(live(id, &packed_words(&frame[1..])).is_none());
        assert!(live(id, &packed_words(&frame)[1..]).is_none());
        for lists in [&[0][..], &[0, 2, 41], &[0, u64::MAX, 41], &[0, 1, 41, 0]] {
            assert!(live(id, &packed_words(&[&frame[..], lists].concat())).is_none());
        }
        assert_eq!(framed(0, [0.0; 7], &[]), None);
        for length in [0, 48, 55, 57, 64, 87] {
            assert!(
                !super::frame(id, &vec![0; length], &mut [0; 40]),
                "{length}"
            );
        }
        assert!(!super::frame(id, &[0; 56], &mut [0; 39]));
        assert!(!place_card(0, &[0; 8], &mut [0; 32]));
        assert!(saved(&[0; 72]).is_none());
        assert!(!pattern(id, &packed_words(&frame), &mut []));
        assert!(!export(0, &[0; 80], &mut []));
        for length in [ENTRY - 1, ENTRY + 1, 2 * ENTRY - 1] {
            assert!(!pattern(id, &packed_words(&frame), &mut vec![0; length]));
            assert!(!export(0, &[0; 80], &mut vec![0; length]));
        }
        assert!(loom_bridge::loom_bridge_free(id));
    }
}
