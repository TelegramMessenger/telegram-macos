mod recents;
mod shortcuts;
mod story;

use crate::{
    call_rules as call, group_call_rules as group_call, model_rules as model, models, phone_numbers, preview_ranges as preview, wallet_rules as wallet,
    widget_priority, widget_recovery,
};
use code_highlight::{Recovery, check_counted_reply};
use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::sync::{Mutex, PoisonError};
use telegram_frame_source::SourceKind;
use telegram_lottie_request::row as lottie;
use telegram_models::preview as model_preview;
use telegram_sticker_helper::Helper;
use telegram_widget_engine_messages::row as widget;
use telegram_widget_wire::row as validator;

pub fn rules(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    match input {
        [1] => keep(|_| 0, || Some(Mutex::new(Recovery::default()))),
        [2, event @ ..] => bytes(|| {
            let held = find::<Mutex<Recovery>>(id)?;
            let answer = held.lock().unwrap_or_else(PoisonError::into_inner).step(event)?;
            Some(vec![u8::from(answer)])
        }),
        [3, reply @ ..] => bytes(|| check_counted_reply(reply).then(|| vec![1])),
        [96, message @ ..] => bytes(|| telegram_developer_protocol::answer(message)),
        [16, message @ ..] => bytes(|| widget::input(message)),
        [17, message @ ..] => bytes(|| widget::event(message)),
        [18, message @ ..] => bytes(|| widget::reply(message)),
        [19, message @ ..] => bytes(|| validator::request(message)),
        [20, message @ ..] => bytes(|| validator::reply(message)),
        [21, message @ ..] => bytes(|| validator::open_options(message)),
        [operation @ (32 | 33), message @ ..] => bytes(|| lottie::answer(*operation, message, SourceKind::Auto as u8)),
        [43] => keep(|_| 0, || Some(Helper::new(unpack))),
        [44, step @ ..] => bytes(|| find::<Helper>(id)?.step(step)),
        [48, message @ ..] => model::request(message),
        [49, page @ ..] => model::page(id, page),
        [50, state @ ..] => model::next(state),
        [51, limits @ ..] => model::open(limits),
        [52, rest @ ..] => model::take(id, rest),
        [53, ticket @ ..] => model::reserve(id, ticket),
        [54, ticket @ ..] => model::finish(id, ticket),
        [55, window @ ..] => model::failures(id, window),
        [56, failure @ ..] => model::blames(failure),
        [57, image @ ..] => models::picture(0, image),
        [58] => keep(|_| 0, || Some(Mutex::new(widget_recovery::Recovery::default()))),
        [59, event @ ..] => bytes(|| widget_recovery::step(id, event)),
        [60] => keep(|_| 0, || Some(Mutex::new(widget_priority::Priority::default()))),
        [61, event @ ..] => bytes(|| widget_priority::step(id, event)),
        [62, extension @ ..] if id == 0 => bytes(|| model_preview::file_format(extension, &[]).map(|_| vec![1])),
        [62, format @ ..] => bytes(|| model_preview::format_limits(id.try_into().ok()?, format).map(|_| vec![1])),
        [63, mime @ ..] => bytes(|| Some(model_preview::file_format(&[], mime)?.as_bytes().to_vec())),
        [73, edits @ ..] => bytes(|| preview::edit(edits)),
        [74, cuts @ ..] => bytes(|| preview::delete(cuts)),
        [operation @ 64..=72, message @ ..] => wallet::rules(id, *operation, message),
        [operation @ 75..=78, message @ ..] => bytes(|| call::answer(*operation, message)),
        [operation @ 79..=89, message @ ..] => bytes(|| group_call::answer(*operation, message)),
        [90, edit @ ..] => bytes(|| story::answer(edit)),
        [91, action, text @ ..] if id == 0 => bytes(|| phone_numbers::answer(*action, text)),
        [98, items @ ..] => bytes(|| recents::merge(items)),
        [99, bindings @ ..] => bytes(|| shortcuts::resolve(bindings)),
        [112, message @ ..] => bytes(|| telegram_analytics_rules::answer(message)),
        _ => bytes(|| None),
    }
}

fn unpack(input: &[u8], maximum_output_size: usize) -> Option<Vec<u8>> {
    crate::inflate::gzip(input, maximum_output_size)
}

#[cfg(test)]
mod tests {
    use super::*;

    const OTHER: &str = "0000000000000000000000000000000000000000000000000000000000000000";

    fn key(name: &str) -> String {
        format!("{name:0>64}")
    }

    fn open() -> u64 {
        let text = format!("{:?}", rules(0, &[1]));
        text.split(['{', ':', ',']).nth(2).unwrap().trim().parse().unwrap()
    }

    fn answer(answer: LoomBridgeAnswer) -> Option<Vec<u8>> {
        if answer.state != 0 {
            return None;
        }
        let text = format!("{answer:?}");
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()?;
        let held = find::<Vec<u8>>(id)?.as_ref().clone();
        Some(held)
    }

    fn event(kind: u8, now: f64, language: &[u8], key: &[u8]) -> Vec<u8> {
        [&[2, kind][..], &now.to_le_bytes(), &[language.len() as u8], language, &[key.len() as u8], key].concat()
    }

    fn send(id: u64, kind: u8, name: &str, language: &str, now: f64) -> bool {
        match answer(rules(id, &event(kind, now, language.as_bytes(), key(name).as_bytes()))).as_deref() {
            Some([value @ (0 | 1)]) => *value == 1,
            other => panic!("{other:?}"),
        }
    }

    #[test]
    fn code_retry_events_follow_the_crash_window_and_delays() {
        let id = open();
        let contains = |name: &str, language: &str, now: f64| send(id, 0, name, language, now);
        for (name, time) in [("a", 0.), ("b", 100.), ("c", 600.)] {
            assert!(!send(id, 1, name, "swift", time));
        }
        assert!(!contains("other", "swift", 601.));
        send(id, 1, "d", "swift", 602.);
        assert!(contains("other", "swift", 901.));
        assert!(!contains("other", "c", 901.));
        assert!(!contains("other", "swift", 902.));
        let near = open();
        for (name, time) in [("a", 0.), ("b", 1.), ("c", 599.75)] {
            send(near, 1, name, "swift", time);
        }
        assert!(send(near, 0, "other", "swift", 599.75));
        for delay in [0.25, 0.5, 1., 2., 4., 8., 16., 30., 30.] {
            send(id, 2, "a", "", 10.);
            assert!(contains("a", "c", 10. + delay - 0.01));
            assert!(!contains("a", "c", 10. + delay));
        }
        send(id, 2, "a", "", 310.);
        assert!(!contains("a", "c", 310.25));
        send(id, 4, "a", "", 0.);
        assert!(!contains("a", "c", 310.));
        assert!(!send(id, 3, "lost", "", 1000.));
        assert!(!send(id, 3, "lost", "", 1300.));
        assert!(send(id, 3, "lost", "", 1599.9));
        send(id, 4, "lost", "", 0.);
        assert!(!send(id, 3, "lost", "", 1600.));
    }

    #[test]
    fn code_retry_forgets_the_oldest_input_past_4096() {
        let id = open();
        for index in 0..4097 {
            send(id, 2, &format!("{index}"), "", f64::from(index) * 1e-6);
        }
        assert!(!send(id, 0, "0", "swift", 0.005));
        assert!(send(id, 0, "1", "swift", 0.005));
        assert!(send(id, 0, "4096", "swift", 0.005));
    }

    #[test]
    fn code_retry_events_outside_their_bounds_are_refused() {
        let id = open();
        let refused = |id: u64, input: &[u8]| rules(id, input).state != 0;
        let key = key("a");
        let good = event(2, 5., b"swift", key.as_bytes());
        assert!(!refused(id, &good));
        assert!(!refused(id, &event(0, 5., &[b'l'; 64], OTHER.as_bytes())));
        assert!(refused(id, &event(0, 5., &[b'l'; 65], OTHER.as_bytes())));
        assert!(refused(id, &event(0, 5., b"swift", &key.as_bytes()[1..])));
        assert!(refused(id, &event(0, 5., b"swift", &[b'0'; 65])));
        for now in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
            assert!(refused(id, &event(0, now, b"swift", key.as_bytes())));
        }
        assert!(refused(id, &event(5, 5., b"swift", key.as_bytes())));
        assert!(refused(id, &event(0, 5., &[0xff], key.as_bytes())));
        assert!(refused(id, &event(0, 5., b"swift", &[0xff; 64])));
        for cut in 0..good.len() {
            assert!(refused(id, &good[..cut]), "{cut}");
        }
        assert!(refused(id, &[&good[..], &[0]].concat()));
        for at in [10, 16] {
            for change in [-1_i16, 1] {
                let mut changed = good.clone();
                changed[at] = (i16::from(changed[at]) + change) as u8;
                assert!(refused(id, &changed), "{at} {change}");
            }
        }
        for input in [&[][..], &[0], &[1, 0], &[4], &[16], &[255]] {
            assert!(refused(id, input), "{input:?}");
        }
        assert!(loom_bridge::loom_bridge_free(id));
        assert!(refused(id, &good));
        assert!(refused(0, &good));
    }

    fn reply(code: &[u8], words: &[u32]) -> Vec<u8> {
        let spans: Vec<u8> = words.iter().flat_map(|word| word.to_le_bytes()).collect();
        [&[3][..], &(code.len() as u32).to_le_bytes(), code, &spans].concat()
    }

    #[test]
    fn code_replies_are_checked_against_the_exact_text() {
        let accepted = |input: &[u8]| answer(rules(0, input)) == Some(vec![1]);
        let code = "aЖ🐻b".as_bytes();
        let good = reply(code, &[0, 2, 1, 2, 2, 16, 4, 1, 31]);
        assert!(accepted(&good));
        assert!(accepted(&reply(b"", &[])));
        assert!(accepted(&reply("\u{feff}🐻".as_bytes(), &[1, 2, 1])));
        assert!(!accepted(&reply("\u{feff}🐻".as_bytes(), &[0, 2, 1])));
        for row in [[0, 0, 1], [0, 3, 1], [3, 1, 1], [4, 2, 1], [0, 1, 0], [0, 1, 32], [1, u32::MAX, 1]] {
            assert!(!accepted(&reply(code, &row)), "{row:?}");
        }
        assert!(!accepted(&reply(code, &[0, 2, 1, 1, 1, 1])));
        assert!(!accepted(&reply(code, &[2, 2, 1, 0, 1, 1])));
        for cut in 1..good.len() {
            assert_eq!(accepted(&good[..cut]), cut >= 5 + code.len() && (cut - 5 - code.len()).is_multiple_of(12), "{cut}");
        }
        assert!(!accepted(&[&good[..], &[0]].concat()));
        assert!(!accepted(&reply(&[0xff], &[])));
        assert!(!accepted(&[3, 255, 255, 255, 255, b'a']));
        assert!(accepted(&reply(&[b'a'; 65536], &[65535, 1, 1])));
        assert!(!accepted(&reply(&[b'a'; 65537], &[])));
        let rows = |count: u32| (0..count).flat_map(|at| [at, 1, 1]).collect::<Vec<_>>();
        assert!(accepted(&reply(&[b'a'; 16385], &rows(16384))));
        assert!(!accepted(&reply(&[b'a'; 16385], &rows(16385))));
    }

    fn words(values: &[u32]) -> Option<Vec<u8>> {
        Some(values.iter().flat_map(|value| value.to_le_bytes()).collect())
    }

    #[test]
    fn widget_message_operations_answer_the_row_of_their_own_message() {
        let row = |input: &[u8]| answer(rules(0, input));
        assert_eq!(row(&[16, 12, 1]), words(&[12, 1]));
        assert_eq!(row(&[17, 0, 5, 0, 0, 0, 1, b'x']), words(&[5, 4, 1]));
        assert_eq!(row(&[18, 0, 1]), words(&[1]));
        assert_eq!(row(&[18, 1, 1, 0, 0, 0, 1, b'x']), words(&[1, 5, 1]));
        let warm = [&[19, 0, 0, 0, 4][..], b"warm", &[0; 6]].concat();
        assert_eq!(row(&warm), words(&[4, 4, 0, 0, 0, 0, 0, 0]));
        let reply = [&[20][..], &0x3152_5657_u32.to_le_bytes(), &[0; 16], &[255; 16], &[0; 4]].concat();
        assert_eq!(row(&reply), words(&[0, 0, 0, 0, 0, 0, 0, 0, 0]));
        assert_eq!(row(&[21, 0, 0, 0, 1, b'd', 1, 0]), words(&[4, 1, 1, 0]));
        for input in [&[16, 12, 1][..], &[17, 0, 8], &[18, 0, 1], &warm, &reply, &[21, 0, 0, 0, 0, 1, 0]] {
            assert!(row(input).is_some(), "{input:?}");
            for cut in 0..input.len() {
                assert_eq!(row(&input[..cut]), None, "{input:?} {cut}");
            }
            assert_eq!(row(&[input, &[0]].concat()), None, "{input:?}");
        }
        for operation in [0, 4, 15, 22, 31, 34, 42, 45, 47, 58, 255] {
            assert_eq!(row(&[operation, 12, 1]), None, "{operation}");
        }
    }

    fn gzip(data: &[u8]) -> Vec<u8> {
        let length = data.len() as u16;
        let mut packed = vec![0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 3, 1];
        packed.extend(length.to_le_bytes());
        packed.extend((!length).to_le_bytes());
        packed.extend_from_slice(data);
        packed.extend(loom_wire_bytes::crc32(data).to_le_bytes());
        packed.extend(u32::from(length).to_le_bytes());
        packed
    }

    #[test]
    fn a_packed_sticker_opens_draws_and_closes_through_the_helper() {
        let made = format!("{:?}", rules(0, &[43]));
        let helper: u64 = made.split(['{', ':', ',']).nth(2).unwrap().trim().parse().unwrap();
        let run = |operation: u32, body: &[u8]| {
            let input = [&[44][..], &[0; 8], &[0], &operation.to_be_bytes(), body].concat();
            answer(rules(helper, &input)).unwrap()
        };
        let counted = |bytes: &[u8]| [&(bytes.len() as u32).to_be_bytes()[..], bytes].concat();
        let sticker = br#"{"v":"5.5","fr":30,"ip":0,"op":30,"w":64,"h":64,"layers":[]}"#;
        let opened = |packed: &[u8]| {
            let options = br#"{"maximumOutputSize":1024}"#;
            run(1, &[counted(options), counted(packed)].concat())
        };
        let packed = gzip(sticker);
        let reply = opened(&packed);
        assert_eq!((reply.len(), reply[0]), (29, 0));
        let mut broken = packed.clone();
        *broken.last_mut().unwrap() ^= 1;
        assert_eq!(opened(&broken), [1, 1]);
        assert_eq!(opened(&[&packed[..], &[0]].concat()), [1, 1]);
        let id = &reply[1..9];
        let batch: Vec<u8> = [0_i32, 1, 1, 2, 2, 8].iter().flat_map(|value| value.to_be_bytes()).collect();
        let frame = run(3, &[id, &batch, &[0; 4]].concat());
        assert_eq!((frame.len(), &frame[..17]), (25, &[0; 17][..]));
        assert_eq!(run(4, id), [0]);
        assert_eq!(run(4, id), [1, 1]);
        assert!(rules(helper, &[44]).state != 0);
        assert!(loom_bridge::loom_bridge_free(helper));
        assert!(rules(helper, &[44, 0]).state != 0);
    }

    #[test]
    fn lottie_messages_are_checked_by_operations_32_and_33() {
        let row = |input: &[u8]| answer(rules(0, input));
        let close = [&[32, 4][..], &8_i64.to_be_bytes(), &8_u32.to_be_bytes(), &7_i64.to_be_bytes()].concat();
        assert_eq!(row(&close), words(&[7, 0]));
        let reply = [&[33, 9][..], &1_i64.to_be_bytes(), &0_i64.to_be_bytes(), &1_u32.to_be_bytes(), &[2]].concat();
        assert_eq!(row(&reply), Some(Vec::new()));
        let mut automatic = reply;
        *automatic.last_mut().unwrap() = 3;
        assert_eq!(row(&automatic), None);
    }

    #[test]
    fn model_file_formats_distinguish_gallery_and_import() {
        for format in ["obj", "usd", "usda", "usdc", "usdz", "ply", "stl", "gltf", "glb", "jpg", ""] {
            let input = [&[62][..], format.as_bytes()].concat();
            let accepted = |trust| answer(rules(trust, &input)) == Some(vec![1]);
            let gallery = matches!(format, "obj" | "usd" | "usda" | "usdc" | "usdz" | "ply" | "stl");
            assert_eq!(accepted(0), gallery);
            assert_eq!(accepted(1), gallery || matches!(format, "gltf" | "glb"));
            assert_eq!(accepted(2), matches!(format, "usdz" | "obj" | "gltf" | "glb"));
            assert!(!accepted(3));
        }
        let mime = |name: &str| answer(rules(0, &[&[63][..], name.as_bytes()].concat()));
        for (name, expected) in [
            ("model/vnd.usdz+zip", "usdz"),
            ("model/vnd.pixar.usd", "usd"),
            ("model/usd", "usd"),
            ("model/obj", "obj"),
            ("model/stl", "stl"),
            ("model/x.stl-binary", "stl"),
            ("model/x.stl-ascii", "stl"),
            ("application/sla", "stl"),
            ("application/vnd.ms-pki.stl", "stl"),
            ("model/ply", "ply"),
            ("application/ply", "ply"),
        ] {
            assert_eq!(mime(name).as_deref(), Some(expected.as_bytes()));
        }
        assert_eq!(mime("model/gltf-binary"), None);
        assert_eq!(mime("application/octet-stream"), None);
    }

    #[test]
    fn model_operations_refuse_cut_extra_and_unknown_input() {
        let number = |value: u64| value.to_le_bytes();
        let ask = |id: u64, input: &[u8]| answer(rules(id, input));
        let object = |input: &[u8]| {
            let text = format!("{:?}", rules(0, input));
            text.split(['{', ':', ',']).nth(2).unwrap().trim().parse::<u64>().unwrap()
        };
        let request = [&[48][..], &[0, 0, 0, 1, 0, 0, 0, 3], b"obj", &[0, 0, 0, 1]].concat();
        assert_eq!(ask(0, &request), words(&[128 << 20]));
        let admission = object(&[&[51][..], &number(1), &number(5)].concat());
        let take = ask(admission, &[52]).unwrap();
        assert_eq!(ask(admission, &[52]), None);
        let page = |total: u64, count: u8| {
            let header = [0, 0, 0, 0, 0, 0, 0, count, 0, 0, 0, count];
            [&[49][..], &take, &number(0), &number(9), &number(total), &number(u64::from(count)), &header].concat()
        };
        let verdict = |id: u64, input: &[u8]| ask(id, input).unwrap()[0];
        assert_eq!(verdict(admission, &page(u64::MAX, 6)), 2);
        assert_eq!(verdict(admission, &page(u64::MAX, 10)), 0);
        assert_eq!(ask(admission, &page(u64::MAX, 5)), Some([&[1][..], &number(5)].concat()));
        assert_eq!(verdict(admission, &page(u64::MAX, 5)), 2);
        assert_eq!(verdict(0, &page(5, 5)), 1);
        let reserve = [&[53][..], &take, &number(1)].concat();
        assert_eq!(ask(admission, &reserve), Some(vec![0]));
        let finish = [&[54][..], &take].concat();
        assert_eq!(ask(admission, &finish), Some(Vec::new()));
        let next = [&[50][..], &number(0), &number(0), &number(7)].concat();
        assert_eq!(ask(0, &next), Some(vec![7, 0, 0, 0, 1]));
        let window = |record, time: f64| ask(admission, &[&[55, record][..], &time.to_le_bytes()].concat());
        for _ in 0..8 {
            assert_eq!(window(0, 0.0), Some(vec![1]));
            assert_eq!(window(1, 0.0), Some(Vec::new()));
        }
        assert_eq!(window(0, 59.99), Some(vec![0]));
        assert_eq!(window(0, 60.0), Some(vec![1]));
        assert_eq!(window(2, 0.0), None);
        assert_eq!(ask(0, &[56, 1, 1]), Some(vec![1]));
        assert_eq!(ask(0, &[56, 4, 1]), None);
        assert_eq!(ask(0, &[56, 1, 2]), None);
        for input in [&request[..], &reserve, &finish, &[56, 1, 1], &[&[55, 0][..], &number(0)].concat()] {
            for cut in 0..input.len() {
                assert_eq!(ask(admission, &input[..cut]), None, "{input:?} {cut}");
            }
            assert_eq!(ask(admission, &[input, &[0]].concat()), None, "{input:?}");
        }
        for closed in [&[52][..], &reserve, &finish] {
            assert_eq!(ask(0, closed), None);
        }
        assert!(loom_bridge::loom_bridge_free(admission));
        assert_eq!(ask(admission, &[52]), None);
        assert_eq!(window(0, 60.0), None);
    }
}
