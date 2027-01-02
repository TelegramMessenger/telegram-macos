#![forbid(unsafe_code)]

use std::sync::Arc;

use telegram_lottie_request::{Color, FrameBatch, MAXIMUM_COLORS, OpenReply, Request, TIMING_BYTES};
use telegram_sticker_helper::{Failure, Helper, Limits, MAXIMUM_PACKED_SIZE};

const MIB: usize = 1 << 20;
const FRAME: usize = 64 * 64 * 4;

fn document(fps: &str, frames: &str, width: &str) -> String {
    format!(
        r#"{{"v":"5.5","fr":{fps},"ip":0,"op":{frames},"w":{width},"h":64,"layers":[{{"ty":4,"nm":"a","ip":0,"op":{frames},"st":0,"ks":{{}},"shapes":[{{"ty":"gr","nm":"g","it":[{{"ty":"rc","p":{{"a":1,"k":[{{"t":0,"s":[16,16],"o":{{"x":0,"y":0}},"i":{{"x":1,"y":1}}}},{{"t":29,"s":[48,48]}}]}},"s":{{"a":0,"k":[20,20]}},"r":{{"a":0,"k":0}}}},{{"ty":"fl","nm":"f","c":{{"a":0,"k":[1,0,0,1]}},"o":{{"a":0,"k":100}}}},{{"ty":"tr"}}]}}]}}]}}"#
    )
}

fn sticker() -> String {
    document("30", "30", "64")
}

fn unpack(data: &[u8], limit: usize) -> Option<Vec<u8>> {
    let text = &data[2..];
    assert!(text != b"!", "a fault in the unpacker");
    (text.len() <= limit).then(|| text.to_vec())
}

fn helper(limits: Limits) -> Helper {
    Helper::with(limits, unpack, Box::new(|| 0.0))
}

fn plain() -> Helper {
    helper(Limits::default())
}

#[derive(Debug, PartialEq)]
enum Answer {
    Done(Vec<u8>),
    Refused(u8),
    Again(u64, bool),
}

fn answer(bytes: Vec<u8>) -> Answer {
    match bytes[0] {
        0 => Answer::Done(bytes[1..].to_vec()),
        1 => {
            assert_eq!(bytes.len(), 2);
            Answer::Refused(bytes[1])
        }
        2 => {
            assert_eq!(bytes.len(), 10);
            Answer::Again(u64::from_be_bytes(bytes[1..9].try_into().unwrap()), bytes[9] == 1)
        }
        other => panic!("{other}"),
    }
}

fn start(helper: &Helper, operation: u32, body: &[u8], cancelled: bool) -> Answer {
    let input = [&0_u64.to_be_bytes()[..], &[u8::from(cancelled)], &operation.to_be_bytes(), body].concat();
    answer(helper.step(&input).unwrap())
}

fn resume(helper: &Helper, token: u64, cancelled: bool) -> Answer {
    answer(helper.step(&[&token.to_be_bytes()[..], &[u8::from(cancelled)]].concat()).unwrap())
}

fn run(helper: &Helper, request: &Request) -> Result<Vec<u8>, u8> {
    let mut next = start(helper, request.operation() as u32, &request.encode().unwrap(), false);
    loop {
        next = match next {
            Answer::Done(reply) => return Ok(reply),
            Answer::Refused(code) => return Err(code),
            Answer::Again(token, wait) => {
                assert!(!wait, "waits");
                resume(helper, token, false)
            }
        }
    }
}

fn open_with(helper: &Helper, input: &[u8], options: &str) -> Result<OpenReply, u8> {
    run(helper, &Request::Open { input, options: options.as_bytes() }).map(|reply| OpenReply::decode(&reply).unwrap())
}

const OPTIONS: &str = r#"{"maximumOutputSize":8388608}"#;

fn open(helper: &Helper, input: &str) -> Result<OpenReply, u8> {
    open_with(helper, input.as_bytes(), OPTIONS)
}

fn close(helper: &Helper, id: i64) -> Result<Vec<u8>, u8> {
    run(helper, &Request::Close { id })
}

fn batch(frame: i32, count: i32) -> FrameBatch {
    FrameBatch::new(frame, count, 1, 64, 64, 256).unwrap()
}

fn render(id: i64, frame: i32, count: i32, colors: Vec<Color<'static>>) -> Request<'static> {
    Request::Render { id, batch: batch(frame, count), colors }
}

fn frames(helper: &Helper, id: i64, frame: i32, count: i32, colors: Vec<Color<'static>>) -> Result<Vec<u8>, u8> {
    run(helper, &render(id, frame, count, colors)).map(|reply| reply[..reply.len() - TIMING_BYTES].to_vec())
}

fn color(path: &'static str, red: f64, green: f64) -> Color<'static> {
    Color::new(path, red, green, 0.0).unwrap()
}

fn code(failure: Failure) -> u8 {
    failure as u8
}

#[test]
fn a_sticker_opens_draws_and_closes() {
    let helper = plain();
    let reply = open(&helper, &sticker()).unwrap();
    assert_eq!((reply.start, reply.end, reply.fps, reply.width, reply.height), (0, 30, 30, 64, 64));
    let first = frames(&helper, reply.id, 0, 1, vec![]).unwrap();
    assert_eq!(first.len(), FRAME);
    assert_eq!(&first[(16 * 64 + 16) * 4..][..4], [0, 0, 255, 255]);
    assert_eq!(&first[..4], [0; 4]);
    let all = frames(&helper, reply.id, 0, 4, vec![]).unwrap();
    let one_by_one: Vec<u8> = (0..4).flat_map(|at| frames(&helper, reply.id, at, 1, vec![]).unwrap()).collect();
    assert_eq!(all, one_by_one);
    assert_ne!(all[..FRAME], all[3 * FRAME..]);
    assert_eq!(close(&helper, reply.id), Ok(vec![]));
    assert_eq!(close(&helper, reply.id), Err(code(Failure::MalformedInput)));
    assert_eq!(frames(&helper, reply.id, 0, 1, vec![]), Err(code(Failure::MalformedInput)));
    assert_eq!((helper.instances(), helper.usage()), (0, (0, 0, 0)));
}

#[test]
fn a_frame_is_fitted_into_the_middle_of_a_padded_target() {
    let helper = plain();
    let id = open(&helper, &sticker()).unwrap().id;
    let square = frames(&helper, id, 0, 1, vec![]).unwrap();
    let wide = FrameBatch::new(0, 1, 1, 80, 64, 340).unwrap();
    let reply = run(&helper, &Request::Render { id, batch: wide, colors: vec![] }).unwrap();
    for line in 0..64 {
        let row = &reply[line * 340..][..340];
        assert_eq!(row[..32], [0; 32]);
        assert_eq!(row[32..288], square[line * 256..][..256]);
        assert_eq!(row[288..], [0; 52]);
    }
    let tall = FrameBatch::new(0, 1, 1, 64, 72, 256).unwrap();
    let reply = run(&helper, &Request::Render { id, batch: tall, colors: vec![] }).unwrap();
    assert_eq!(reply[..4 * 256], [0; 1024]);
    assert_eq!(reply[4 * 256..68 * 256], square);
    assert_eq!(reply[68 * 256..72 * 256], [0; 1024]);
}

#[test]
fn timing_and_size_are_kept_at_their_limits() {
    let helper = plain();
    let unsupported = code(Failure::UnsupportedInput);
    assert!(open(&helper, &document("240", "30", "64")).is_ok());
    assert_eq!(open(&helper, &document("241", "30", "64")), Err(unsupported));
    assert_eq!(open(&helper, &document("0.5", "30", "64")), Err(unsupported));
    assert!(open(&helper, &document("30", "100000", "64")).is_ok());
    assert_eq!(open(&helper, &document("30", "100001", "64")), Err(unsupported));
    assert!(open(&helper, "{}").is_err());
    assert_eq!(helper.instances(), 2);
}

#[test]
fn a_frame_past_the_end_is_unsupported() {
    let helper = plain();
    let id = open(&helper, &sticker()).unwrap().id;
    assert!(frames(&helper, id, 27, 4, vec![]).is_ok());
    assert_eq!(frames(&helper, id, 28, 4, vec![]), Err(code(Failure::UnsupportedInput)));
}

#[test]
fn text_must_be_utf8_with_and_without_recolouring() {
    let helper = plain();
    let malformed = code(Failure::MalformedInput);
    let mut broken = sticker().into_bytes();
    broken[7] = 0xff;
    for options in [
        OPTIONS,
        r#"{"maximumOutputSize":8388608,"color":[0,1,0]}"#,
        r#"{"maximumOutputSize":8388608,"fitzModifier":2}"#,
    ] {
        assert_eq!(open_with(&helper, &broken, options), Err(malformed), "{options}");
        assert!(open_with(&helper, format!("\u{feff}{}", sticker()).as_bytes(), options).is_ok(), "{options}");
    }
}

#[test]
fn the_base_color_of_the_options_paints_the_sticker() {
    let helper = plain();
    let id = open_with(&helper, sticker().as_bytes(), r#"{"color":[0,1,0],"maximumOutputSize":8388608,"later":[1]}"#)
        .unwrap()
        .id;
    let frame = frames(&helper, id, 0, 1, vec![]).unwrap();
    assert_eq!(&frame[(16 * 64 + 16) * 4..][..4], [0, 255, 0, 255]);
}

#[test]
fn options_outside_their_values_are_malformed_before_the_instance_limit() {
    let full = helper(Limits { instances: 0, ..Limits::default() });
    let malformed = code(Failure::MalformedInput);
    let open = |options: &str| open_with(&full, sticker().as_bytes(), options);
    for options in [
        "",
        "{}",
        r#"{"maximumOutputSize":0}"#,
        r#"{"maximumOutputSize":-1}"#,
        r#"{"maximumOutputSize":33554433}"#,
        r#"{"maximumOutputSize":1.5}"#,
        r#"{"maximumOutputSize":1,"fitzModifier":5}"#,
        r#"{"maximumOutputSize":1,"fitzModifier":-1}"#,
        r#"{"maximumOutputSize":1,"fitzModifier":0.5}"#,
        r#"{"maximumOutputSize":1,"color":[0,0]}"#,
        r#"{"maximumOutputSize":1,"color":[0,0,0,0]}"#,
        r#"{"maximumOutputSize":1,"color":[0,0,1.01]}"#,
        r#"{"maximumOutputSize":1}x"#,
    ] {
        assert_eq!(open(options), Err(malformed), "{options}");
    }
    for options in [
        r#"{"maximumOutputSize":33554432}"#,
        r#"{"maximumOutputSize":1,"fitzModifier":4,"color":[0,0.5,1]}"#,
        r#"{"maximumOutputSize":1,"fitzModifier":null,"color":null}"#,
    ] {
        assert_eq!(open(options), Err(code(Failure::ResourceLimit)), "{options}");
    }
}

#[test]
fn packed_files_are_limited_before_and_after_unpacking() {
    let helper = plain();
    let packed = [&[0x1f, 0x8b][..], sticker().as_bytes()].concat();
    let size = sticker().len();
    let open = |input: &[u8], limit: usize| open_with(&helper, input, &format!(r#"{{"maximumOutputSize":{limit}}}"#));
    assert!(open(&packed, size).is_ok());
    assert_eq!(open(&packed, size - 1), Err(code(Failure::MalformedInput)));
    assert!(open(sticker().as_bytes(), size).is_ok());
    assert_eq!(open(sticker().as_bytes(), size - 1), Err(code(Failure::MalformedInput)));
    let mut long = vec![b' '; MAXIMUM_PACKED_SIZE + 1];
    long[..2].copy_from_slice(&[0x1f, 0x8b]);
    assert_eq!(open(&long[..MAXIMUM_PACKED_SIZE], 32 << 20), Err(code(Failure::MalformedInput)));
    assert_eq!(open_with(&helper, &long, OPTIONS), Err(code(Failure::MalformedInput)));
}

#[test]
fn no_more_instances_than_the_limit_openings_included() {
    let helper = helper(Limits { instances: 2, ..Limits::default() });
    let first = open(&helper, &sticker()).unwrap().id;
    let second = open(&helper, &sticker()).unwrap().id;
    assert_ne!(first, second);
    assert!(first > 0 && second > 0);
    assert_eq!(open(&helper, &sticker()), Err(code(Failure::ResourceLimit)));
    close(&helper, first).unwrap();
    assert!(open(&helper, "{").is_err());
    assert!(open(&helper, &sticker()).is_ok());
}

fn body_of(input: &str) -> usize {
    8 + input.len() + OPTIONS.len()
}

#[test]
fn opening_needs_its_room_to_the_byte() {
    let body = body_of(&sticker());
    let need = body + 12 * body;
    let fits = |memory| helper(Limits { memory, opening: 1, ..Limits::default() });
    assert!(open(&fits(need), &sticker()).is_ok());
    assert_eq!(open(&fits(need - 1), &sticker()), Err(code(Failure::UnsupportedInput)));
    let reserve = |memory| helper(Limits { memory, opening: 100_000, ..Limits::default() });
    assert!(open(&reserve(body + 100_000), &sticker()).is_ok());
    assert_eq!(open(&reserve(body + 99_999), &sticker()), Err(code(Failure::UnsupportedInput)));
}

#[test]
fn open_files_are_limited_together() {
    let (body, size) = (body_of(&sticker()), sticker().len());
    let helper = helper(Limits { files: size + body, ..Limits::default() });
    let first = open(&helper, &sticker()).unwrap().id;
    assert!(open(&helper, &sticker()).is_ok());
    assert_eq!(open(&helper, &sticker()), Err(code(Failure::ResourceLimit)));
    close(&helper, first).unwrap();
    assert!(open(&helper, &sticker()).is_ok());
}

fn drawing_need() -> usize {
    let size = sticker().len();
    size + (MIB + size * 8 + FRAME * 4) + 3 * MIB
}

#[test]
fn drawing_needs_its_room_to_the_byte() {
    let with = |memory| {
        let helper = helper(Limits { memory, opening: 1, ..Limits::default() });
        let id = open(&helper, &sticker()).unwrap().id;
        frames(&helper, id, 0, 2, vec![])
    };
    assert!(with(drawing_need()).is_ok());
    assert_eq!(with(drawing_need() - 1), Err(code(Failure::UnsupportedInput)));
}

#[test]
fn idle_drawings_make_room_oldest_first_and_open_again_with_their_colors() {
    let size = sticker().len();
    let held = MIB + size * 8 + FRAME * 4;
    let helper = helper(Limits { memory: 3 * size + 2 * held + 3 * MIB, opening: 1, ..Limits::default() });
    let ids: Vec<i64> = (0..3).map(|_| open(&helper, &sticker()).unwrap().id).collect();
    let green = frames(&helper, ids[0], 0, 1, vec![color("**", 0.0, 1.0)]).unwrap();
    assert_eq!(&green[(16 * 64 + 16) * 4..][..4], [0, 255, 0, 255]);
    let red = frames(&helper, ids[1], 0, 1, vec![]).unwrap();
    frames(&helper, ids[0], 1, 1, vec![color("**", 0.0, 1.0)]).unwrap();
    assert_eq!(helper.usage().0, 2);
    frames(&helper, ids[2], 0, 1, vec![]).unwrap();
    assert_eq!(helper.usage().0, 2);
    assert_eq!(frames(&helper, ids[0], 0, 1, vec![color("**", 0.0, 1.0)]).unwrap(), green);
    assert_eq!(frames(&helper, ids[1], 0, 1, vec![]).unwrap(), red);
    for id in ids {
        close(&helper, id).unwrap();
    }
    assert_eq!(helper.usage(), (0, 0, 0));
}

#[test]
fn memory_that_nothing_will_free_is_a_resource_limit() {
    let helper = helper(Limits { memory: drawing_need(), opening: 1, ..Limits::default() });
    let first = open(&helper, &sticker()).unwrap().id;
    let second = open(&helper, &sticker()).unwrap().id;
    assert_eq!(frames(&helper, first, 0, 1, vec![]), Err(code(Failure::ResourceLimit)));
    close(&helper, second).unwrap();
    assert!(frames(&helper, first, 0, 1, vec![]).is_ok());
}

#[test]
fn a_request_without_room_waits_in_line_and_can_be_cancelled() {
    let size = sticker().len();
    let helper = helper(Limits { memory: drawing_need() + size + MIB + size * 8, opening: 1, ..Limits::default() });
    let first = open(&helper, &sticker()).unwrap().id;
    let second = open(&helper, &sticker()).unwrap().id;
    let request = |id| render(id, 0, 2, vec![]).encode().unwrap();
    let Answer::Again(drawing, false) = start(&helper, 3, &request(first), false) else { panic!() };
    let Answer::Again(waiting, true) = start(&helper, 3, &request(second), false) else { panic!() };
    let Answer::Again(behind, true) = start(&helper, 3, &request(second), false) else { panic!() };
    assert_eq!(resume(&helper, waiting, false), Answer::Again(waiting, true));
    assert_eq!(resume(&helper, waiting, true), Answer::Refused(code(Failure::Cancelled)));
    assert_eq!(resume(&helper, behind, false), Answer::Again(behind, true));
    assert!(matches!(resume(&helper, drawing, false), Answer::Done(_)));
    let Answer::Again(behind, false) = resume(&helper, behind, false) else { panic!() };
    assert!(matches!(resume(&helper, behind, false), Answer::Done(_)));
    close(&helper, first).unwrap();
    close(&helper, second).unwrap();
    assert_eq!(helper.usage(), (0, 0, 0));
}

#[test]
fn a_waiting_opening_counts_as_an_instance() {
    let helper = helper(Limits { memory: drawing_need(), opening: 2 * MIB, instances: 2, ..Limits::default() });
    let id = open(&helper, &sticker()).unwrap().id;
    let Answer::Again(drawing, false) = start(&helper, 3, &render(id, 0, 2, vec![]).encode().unwrap(), false) else {
        panic!()
    };
    let body = Request::Open { input: sticker().as_bytes(), options: OPTIONS.as_bytes() }.encode().unwrap();
    let Answer::Again(opening, true) = start(&helper, 1, &body, false) else { panic!() };
    assert_eq!(resume(&helper, opening, true), Answer::Refused(code(Failure::Cancelled)));
    assert!(matches!(resume(&helper, drawing, false), Answer::Done(_)));
    assert!(open(&helper, &sticker()).is_ok());
}

#[test]
fn a_cancel_is_seen_between_the_frames_of_a_batch() {
    let helper = plain();
    let id = open(&helper, &sticker()).unwrap().id;
    let body = render(id, 0, 4, vec![]).encode().unwrap();
    assert_eq!(start(&helper, 3, &body, true), Answer::Refused(code(Failure::Cancelled)));
    let Answer::Again(token, false) = start(&helper, 3, &body, false) else { panic!() };
    assert_eq!(resume(&helper, token, false), Answer::Again(token, false));
    assert_eq!(resume(&helper, token, true), Answer::Refused(code(Failure::Cancelled)));
    assert!(helper.step(&[&token.to_be_bytes()[..], &[0]].concat()).is_none());
    assert!(frames(&helper, id, 0, 4, vec![]).is_ok());
    close(&helper, id).unwrap();
    assert_eq!(helper.usage(), (0, 0, 0));
}

#[test]
fn one_request_at_a_time_draws_an_animation_and_close_lets_it_finish() {
    let helper = plain();
    let id = open(&helper, &sticker()).unwrap().id;
    let expected = frames(&helper, id, 0, 2, vec![]).unwrap();
    let body = render(id, 0, 2, vec![]).encode().unwrap();
    let Answer::Again(first, false) = start(&helper, 3, &body, false) else { panic!() };
    let Answer::Again(second, true) = start(&helper, 3, &body, false) else { panic!() };
    let Answer::Again(third, true) = start(&helper, 3, &body, false) else { panic!() };
    assert_eq!(resume(&helper, third, true), Answer::Refused(code(Failure::Cancelled)));
    close(&helper, id).unwrap();
    assert_eq!(resume(&helper, second, false), Answer::Again(second, true));
    let Answer::Done(reply) = resume(&helper, first, false) else { panic!() };
    assert_eq!(reply[..reply.len() - TIMING_BYTES], expected);
    let Answer::Again(second, false) = resume(&helper, second, false) else { panic!() };
    assert!(matches!(resume(&helper, second, false), Answer::Done(_)));
    assert_eq!((helper.instances(), helper.usage()), (0, (0, 0, 0)));
}

#[test]
fn the_reply_ends_with_the_time_the_frames_took() {
    let time = Arc::new(std::sync::atomic::AtomicU32::new(0));
    let clock = time.clone();
    let tick = move || f64::from(clock.fetch_add(1, std::sync::atomic::Ordering::Relaxed)) * 0.5;
    let helper = Helper::with(Limits::default(), unpack, Box::new(tick));
    let id = open(&helper, &sticker()).unwrap().id;
    let reply = run(&helper, &render(id, 0, 2, vec![])).unwrap();
    assert_eq!(reply.len(), 2 * FRAME + 8);
    assert_eq!(reply[2 * FRAME..], 500_000_000_u64.to_be_bytes());
}

#[test]
fn later_colors_paint_over_earlier_ones_which_stay() {
    let helper = plain();
    let id = open(&helper, &sticker()).unwrap().id;
    let at = (16 * 64 + 16) * 4;
    let pixel = |colors| frames(&helper, id, 0, 1, colors).unwrap()[at..at + 4].to_vec();
    assert_eq!(pixel(vec![color("a.g.f", 0.0, 1.0)]), [0, 255, 0, 255]);
    assert_eq!(pixel(vec![]), [0, 255, 0, 255]);
    assert_eq!(pixel(vec![color("nothing", 1.0, 1.0)]), [0, 255, 0, 255]);
    assert_eq!(pixel(vec![color("a.g.f", 1.0, 1.0)]), [0, 255, 255, 255]);
}

#[test]
fn a_rejected_or_cancelled_render_does_not_apply_its_colors() {
    let helper = plain();
    let id = open(&helper, &sticker()).unwrap().id;
    let at = (16 * 64 + 16) * 4;
    let pixel = |colors| frames(&helper, id, 0, 1, colors).unwrap()[at..at + 4].to_vec();

    assert_eq!(pixel(vec![]), [0, 0, 255, 255]);
    assert_eq!(
        frames(&helper, id, 28, 4, vec![color("a.g.f", 0.0, 1.0)]),
        Err(code(Failure::UnsupportedInput)),
    );
    assert_eq!(pixel(vec![]), [0, 0, 255, 255]);

    assert_eq!(pixel(vec![color("a.g.f", 0.0, 1.0)]), [0, 255, 0, 255]);
    assert_eq!(
        frames(&helper, id, 28, 4, vec![color("a.g.f", 1.0, 1.0)]),
        Err(code(Failure::UnsupportedInput)),
    );
    assert_eq!(pixel(vec![]), [0, 255, 0, 255]);

    let first_body = render(id, 0, 2, vec![]).encode().unwrap();
    let waiting_body = render(id, 0, 1, vec![color("a.g.f", 1.0, 1.0)]).encode().unwrap();
    let Answer::Again(first, false) = start(&helper, 3, &first_body, false) else { panic!() };
    let Answer::Again(waiting, true) = start(&helper, 3, &waiting_body, false) else { panic!() };
    assert!(matches!(resume(&helper, first, false), Answer::Done(_)));
    assert_eq!(resume(&helper, waiting, true), Answer::Refused(code(Failure::Cancelled)));
    assert_eq!(pixel(vec![]), [0, 255, 0, 255]);
}

#[test]
fn a_recoloured_file_that_does_not_open_is_drawn_in_its_old_colors() {
    let mut input = sticker();
    input.push_str(&" ".repeat(16 * MIB - 16 - input.len()));
    let size = input.len();
    let helper = helper(Limits { memory: 15 * size, opening: 1, ..Limits::default() });
    let options = r#"{"maximumOutputSize":33554432}"#;
    let id = open_with(&helper, input.as_bytes(), options).unwrap().id;
    let at = (16 * 64 + 16) * 4;
    let pixel = |id, colors| frames(&helper, id, 0, 1, colors).map(|frame| frame[at..at + 4].to_vec());
    assert_eq!(pixel(id, vec![color("**", 0.123456789, 0.987654321)]), Ok(vec![0, 0, 255, 255]));
    assert_eq!(pixel(id, vec![color("**", 0.0, 1.0)]), Ok(vec![0, 255, 0, 255]));
    assert_eq!(pixel(id, vec![color("**", 0.123456789, 0.987654321)]), Ok(vec![0, 255, 0, 255]));
    let other = open_with(&helper, input.as_bytes(), options).unwrap().id;
    assert!(pixel(other, vec![]).is_ok());
    assert_eq!(helper.usage().0, 1);
    assert_eq!(pixel(id, vec![color("**", 0.123456789, 0.987654321)]), Ok(vec![0, 255, 0, 255]));
    assert_eq!(pixel(id, vec![color("**", 1.0, 1.0)]), Ok(vec![0, 255, 255, 255]));
}

#[test]
fn a_file_the_painter_refuses_keeps_its_colors() {
    let helper = plain();
    let input = sticker().replacen(r#""layers""#, r#""assets":[{"id":"é","layers":[]}],"layers""#, 1);
    let id = open(&helper, &input).unwrap().id;
    let plain_frame = frames(&helper, id, 0, 1, vec![]).unwrap();
    for _ in 0..2 {
        assert_eq!(frames(&helper, id, 0, 1, vec![color("**", 0.0, 1.0)]), Ok(plain_frame.clone()));
    }
}

#[test]
fn as_many_colors_as_the_request_may_carry_are_painted() {
    let helper = plain();
    let id = open(&helper, &sticker()).unwrap().id;
    let mut colors = vec![color("x", 0.0, 0.0); MAXIMUM_COLORS - 1];
    colors.push(color("**", 0.0, 1.0));
    assert_eq!(&frames(&helper, id, 0, 1, colors).unwrap()[(16 * 64 + 16) * 4..][..4], [0, 255, 0, 255]);
}

#[test]
fn compositions_that_hold_themselves_or_each_other_end() {
    let helper = plain();
    let layer =
        |asset: &str| format!(r#"{{"ty":0,"nm":"p","refId":"{asset}","ip":0,"op":30,"st":0,"ks":{{}},"w":64,"h":64}}"#);
    let file = |assets: String| {
        format!(r#"{{"fr":30,"ip":0,"op":30,"w":64,"h":64,"assets":[{assets}],"layers":[{}]}}"#, layer("c0"))
    };
    let itself = file(format!(r#"{{"id":"c0","layers":[{}]}}"#, layer("c0")));
    let chain: Vec<String> =
        (0..2000).map(|at| format!(r#"{{"id":"c{at}","layers":[{}]}}"#, layer(&format!("c{}", at + 1)))).collect();
    for input in [itself, file(chain.join(","))] {
        match open(&helper, &input) {
            Ok(reply) => {
                let colors = vec![color("**", 0.0, 1.0)];
                let drawn = frames(&helper, reply.id, 0, 1, colors);
                assert!(drawn.is_ok() || drawn == Err(code(Failure::InternalError)), "{drawn:?}");
            }
            Err(refused) => assert_eq!(refused, code(Failure::MalformedInput)),
        }
    }
    assert!(open(&helper, &sticker()).is_ok());
}

#[test]
fn a_fault_in_one_request_ends_as_an_internal_error_and_the_next_works() {
    let helper = helper(Limits { instances: 1, ..Limits::default() });
    assert_eq!(open_with(&helper, &[0x1f, 0x8b, b'!'], OPTIONS), Err(code(Failure::InternalError)));
    assert_eq!(helper.usage(), (0, 0, 0));
    assert!(open(&helper, &sticker()).is_ok());
}

#[test]
fn ids_are_never_used_again_and_close_gives_memory_back_after_a_failed_step() {
    let helper = plain();
    let mut seen = std::collections::HashSet::new();
    for _ in 0..50 {
        let id = open(&helper, &sticker()).unwrap().id;
        assert!(id > 0 && seen.insert(id));
        assert_eq!(frames(&helper, id, 28, 4, vec![]), Err(code(Failure::UnsupportedInput)));
        close(&helper, id).unwrap();
        assert_eq!(frames(&helper, id, 0, 1, vec![]), Err(code(Failure::MalformedInput)));
        assert_eq!(helper.usage(), (0, 0, 0));
    }
}

#[test]
fn other_operations_answer_without_an_instance() {
    let helper = plain();
    assert_eq!(run(&helper, &Request::WarmUp), Ok(vec![]));
    assert_eq!(run(&helper, &Request::Identify(b"{}")), Ok(vec![0]));
    assert_eq!(run(&helper, &Request::Identify(b"RIFF\0\0\0\0WEBP")), Ok(vec![2]));
    assert_eq!(run(&helper, &Request::Identify(b"nothing")), Err(code(Failure::UnsupportedInput)));
    assert_eq!(run(&helper, &Request::DebugStatus), Err(code(Failure::UnsupportedInput)));
    for (operation, body) in [(0, &[][..]), (2, &[]), (1, &[1, 2]), (3, &[0; 7]), (4, &[0; 8]), (7, &[0])] {
        assert_eq!(
            start(&helper, operation, body, false),
            Answer::Refused(code(Failure::MalformedInput)),
            "{operation}"
        );
    }
    assert_eq!(start(&helper, 7, &[], true), Answer::Refused(code(Failure::Cancelled)));
    let zero = 0_u64.to_be_bytes();
    for input in [
        &[][..],
        &zero,
        &[0, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 7],
        &[0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
        &[0, 0, 0, 0, 0, 0, 0, 9, 0],
    ] {
        assert!(helper.step(input).is_none(), "{input:?}");
    }
}

#[test]
fn eight_threads_leave_nothing_behind() {
    let size = sticker().len();
    let helper = helper(Limits {
        memory: drawing_need() + 2 * (size * 9 + MIB + FRAME * 4 + 3 * MIB),
        opening: 4 * MIB,
        ..Limits::default()
    });
    let expected = {
        let id = open(&helper, &sticker()).unwrap().id;
        let all: Vec<u8> = (0..4).flat_map(|at| frames(&helper, id, at, 1, vec![]).unwrap()).collect();
        close(&helper, id).unwrap();
        all
    };
    let shared = open(&helper, &sticker()).unwrap().id;
    std::thread::scope(|scope| {
        for thread in 0..8 {
            let (helper, expected) = (&helper, &expected);
            scope.spawn(move || {
                for turn in 0..40 {
                    let cancel_after = (turn + thread) % 5;
                    let finish = |mut next: Answer| {
                        let mut steps = 0;
                        loop {
                            next = match next {
                                Answer::Again(token, wait) => {
                                    if wait {
                                        std::thread::sleep(std::time::Duration::from_micros(100));
                                    }
                                    steps += 1;
                                    resume(helper, token, cancel_after == 0 && steps > thread % 3)
                                }
                                end => return end,
                            }
                        }
                    };
                    let body =
                        Request::Open { input: sticker().as_bytes(), options: OPTIONS.as_bytes() }.encode().unwrap();
                    let own = match finish(start(helper, 1, &body, false)) {
                        Answer::Done(reply) => OpenReply::decode(&reply).unwrap().id,
                        end => {
                            assert_eq!(end, Answer::Refused(code(Failure::Cancelled)));
                            continue;
                        }
                    };
                    let id = if turn % 3 == 0 { shared } else { own };
                    match finish(start(helper, 3, &render(id, 0, 4, vec![]).encode().unwrap(), false)) {
                        Answer::Done(reply) => assert_eq!(reply[..reply.len() - TIMING_BYTES], *expected),
                        end => assert_eq!(end, Answer::Refused(code(Failure::Cancelled))),
                    }
                    assert_eq!(close(helper, own), Ok(vec![]));
                }
            });
        }
    });
    close(&helper, shared).unwrap();
    assert_eq!((helper.instances(), helper.usage()), (0, (0, 0, 0)));
}

fn counted(bytes: &[u8]) -> Vec<u8> {
    [&(bytes.len() as u32).to_be_bytes()[..], bytes].concat()
}

fn refusal(helper: &Helper, operation: u32, body: &[u8]) -> Option<u8> {
    match start(helper, operation, body, false) {
        Answer::Refused(code) => Some(code),
        _ => None,
    }
}

fn open_raw(helper: &Helper, options: &[u8], input: &[u8]) -> Option<u8> {
    refusal(helper, 1, &[counted(options), counted(input)].concat())
}

#[test]
fn the_limits_of_a_helper_are_the_ones_it_had() {
    let limits = Limits::default();
    assert_eq!(
        (limits.memory, limits.files, limits.opening, limits.instances),
        (512 * MIB, 256 * MIB, 64 * MIB, 16_384)
    );
}

#[test]
fn options_are_taken_up_to_1024_bytes() {
    let helper = plain();
    let padded = |size: usize| format!("{OPTIONS:<size$}").into_bytes();
    assert_eq!(open_raw(&helper, &padded(1024), sticker().as_bytes()), None);
    assert_eq!(open_raw(&helper, &padded(1025), sticker().as_bytes()), Some(code(Failure::MalformedInput)));
}

#[test]
fn an_animation_is_taken_up_to_32_mib() {
    let full = helper(Limits { instances: 0, ..Limits::default() });
    let options = br#"{"maximumOutputSize":33554432}"#;
    let mut input = vec![b' '; 32 * MIB];
    assert_eq!(open_raw(&full, options, &input), Some(code(Failure::ResourceLimit)));
    input.push(b' ');
    assert_eq!(open_raw(&full, options, &input), Some(code(Failure::MalformedInput)));
}

#[test]
fn the_parser_takes_up_to_16_mib_of_text() {
    let helper = plain();
    let mut input = sticker().into_bytes();
    input.resize(16 * MIB, b' ');
    let options = br#"{"maximumOutputSize":33554432}"#;
    assert_eq!(open_raw(&helper, options, &input), None);
    input.push(b' ');
    assert_eq!(open_raw(&helper, options, &input), Some(code(Failure::MalformedInput)));
}

#[test]
fn a_packed_animation_is_taken_up_to_16_mib() {
    let helper = plain();
    let mut input = [&[0x1f, 0x8b][..], sticker().as_bytes()].concat();
    input.resize(MAXIMUM_PACKED_SIZE, b' ');
    let options = br#"{"maximumOutputSize":33554432}"#;
    assert_eq!(MAXIMUM_PACKED_SIZE, 16 * MIB);
    assert_eq!(open_raw(&helper, options, &input), None);
    input.push(b' ');
    assert_eq!(open_raw(&helper, options, &input), Some(code(Failure::MalformedInput)));
}

#[test]
fn the_parser_takes_a_composition_side_up_to_8192() {
    let helper = plain();
    assert!(open(&helper, &document("30", "30", "8192")).is_ok());
    assert_eq!(open(&helper, &document("30", "30", "8193")), Err(code(Failure::MalformedInput)));
    assert!(open(&helper, &document("1", "30", "64")).is_ok());
}

fn render_body(id: i64, numbers: [i32; 6], colors: &[(usize, f64)]) -> Vec<u8> {
    let mut body = id.to_be_bytes().to_vec();
    numbers.iter().for_each(|number| body.extend(number.to_be_bytes()));
    body.extend((colors.len() as u32).to_be_bytes());
    for (length, red) in colors {
        body.extend(counted(&vec![b'a'; *length]));
        [*red, 0.0, 0.0].iter().for_each(|value| body.extend(value.to_bits().to_be_bytes()));
    }
    body
}

fn malformed_render(numbers: [i32; 6], colors: &[(usize, f64)]) -> bool {
    let helper = plain();
    let id = open(&helper, &document("30", "100000", "64")).unwrap().id;
    refusal(&helper, 3, &render_body(id, numbers, colors)) == Some(code(Failure::MalformedInput))
}

#[test]
fn the_numbers_of_a_batch_are_kept_at_their_limits() {
    let small = [0, 1, 1, 64, 64, 256];
    for (numbers, refused) in [
        ([0, 1, 1, 16384, 1, 65536], false),
        ([0, 1, 1, 16385, 1, 65540], true),
        ([0, 1, 1, 1, 16384, 4], false),
        ([0, 1, 1, 1, 16385, 4], true),
        ([0, 1, 1, 1, 1, 69632], false),
        ([0, 1, 1, 1, 1, 69636], true),
        ([0, 1, 1, 16384, 1023, 65536], false),
        ([0, 1, 1, 16384, 1024, 65536], true),
        ([0, 4, 1, 64, 64, 256], false),
        ([0, 5, 1, 64, 64, 256], true),
        ([0, 4, 2, 64, 64, 256], false),
        ([0, 4, 3, 64, 64, 256], true),
        ([0, 4, 1, 256, 256, 1024], false),
        ([0, 2, 1, 512, 512, 2048], true),
        ([100_000, 1, 1, 64, 64, 256], false),
        ([100_001, 1, 1, 64, 64, 256], true),
        ([99_999, 2, 1, 64, 64, 256], false),
        ([100_000, 2, 1, 64, 64, 256], true),
    ] {
        assert_eq!(malformed_render(numbers, &[]), refused, "{numbers:?}");
    }
    assert!(!malformed_render(small, &[(1024, 0.0)]));
    assert!(malformed_render(small, &[(1025, 0.0)]));
    assert!(!malformed_render(small, &[(1, 0.0); 256]));
    assert!(malformed_render(small, &[(1, 0.0); 257]));
    assert!(malformed_render(small, &[(1, f64::NAN)]));
    assert!(malformed_render(small, &[(0, 0.0)]));
}

#[test]
fn an_identify_probe_is_taken_up_to_16_bytes() {
    let helper = plain();
    assert_eq!(refusal(&helper, 9, &counted(b"{              x")), None);
    assert_eq!(refusal(&helper, 9, &counted(b"{               x")), Some(code(Failure::MalformedInput)));
}

#[test]
fn the_time_of_a_reply_is_at_most_16_seconds() {
    for (seconds, written) in [(16.0, 16), (17.0, 16)] {
        let calls = std::sync::atomic::AtomicU32::new(0);
        let tick = move || f64::from(calls.fetch_add(1, std::sync::atomic::Ordering::Relaxed)) * seconds;
        let helper = Helper::with(Limits::default(), unpack, Box::new(tick));
        let id = open(&helper, &sticker()).unwrap().id;
        let reply = run(&helper, &render(id, 0, 1, vec![])).unwrap();
        assert_eq!(reply[FRAME..], (written as u64 * 1_000_000_000).to_be_bytes());
    }
}

#[test]
fn as_many_instances_as_16384_are_held() {
    let helper = plain();
    let small = r#"{"fr":30,"ip":0,"op":1,"w":1,"h":1,"layers":[]}"#;
    for _ in 0..16_384 {
        open(&helper, small).unwrap();
    }
    assert_eq!(open(&helper, small), Err(code(Failure::ResourceLimit)));
    assert_eq!(helper.instances(), 16_384);
}

#[test]
fn a_frame_is_taken_up_to_256_mib() {
    assert!(FrameBatch::new(0, 1, 1, 16384, 4096, 65536).is_some());
    assert!(FrameBatch::new(0, 1, 1, 16384, 4097, 65536).is_none());
}

fn drive(helper: &Helper, operation: u32, body: &[u8]) -> Result<Vec<u8>, u8> {
    let mut next = start(helper, operation, body, false);
    loop {
        next = match next {
            Answer::Done(reply) => return Ok(reply),
            Answer::Refused(code) => return Err(code),
            Answer::Again(token, wait) => {
                if wait {
                    std::thread::sleep(std::time::Duration::from_millis(1));
                }
                resume(helper, token, false)
            }
        }
    }
}

fn padded(spaces: usize) -> String {
    let mut input = sticker();
    input.push_str(&" ".repeat(spaces));
    input
}

fn square(helper: &Helper, id: i64, side: i32, colors: Vec<Color<'static>>) -> Result<Vec<u8>, u8> {
    let batch = FrameBatch::new(5, 1, 1, side, side, side * 4).unwrap();
    let body = Request::Render { id, batch, colors }.encode().unwrap();
    drive(helper, 3, &body).map(|reply| reply[..reply.len() - TIMING_BYTES].to_vec())
}

#[test]
fn parallel_openings_keep_the_file_limit_and_return_their_bytes() {
    let helper = helper(Limits { files: 4 * MIB, ..Limits::default() });
    let large = padded(MIB);
    let body = |input: &[u8]| Request::Open { input, options: OPTIONS.as_bytes() }.encode().unwrap();
    let (good, blank) = (body(large.as_bytes()), body(&vec![b' '; MIB]));
    let mut results: Vec<Result<Vec<u8>, u8>> = std::thread::scope(|scope| {
        let threads: Vec<_> = (0..32)
            .map(|index| {
                let (helper, body) = (&helper, if index % 4 == 0 { &blank } else { &good });
                scope.spawn(move || drive(helper, 1, body))
            })
            .collect();
        threads.into_iter().map(|thread| thread.join().unwrap()).collect()
    });
    loop {
        let result = drive(&helper, 1, &good);
        let full = result.is_err();
        results.push(result);
        if full {
            break;
        }
    }
    let ids: Vec<i64> = results.iter().flatten().map(|reply| OpenReply::decode(reply).unwrap().id).collect();
    assert_eq!(ids.len(), 3);
    for refused in results.iter().filter_map(|result| result.as_ref().err()) {
        assert!([code(Failure::ResourceLimit), code(Failure::MalformedInput)].contains(refused), "{refused}");
    }
    assert_eq!(helper.usage().1, 3 * large.len());
    for id in ids {
        close(&helper, id).unwrap();
    }
    assert_eq!(helper.usage(), (0, 0, 0));
}

#[test]
fn a_file_that_grows_with_its_colors_keeps_the_file_limit() {
    let limit = 8 * MIB;
    let helper = helper(Limits { files: limit, ..Limits::default() });
    let ids: Vec<i64> = (0..3).map(|_| open(&helper, &padded(2 * MIB)).unwrap().id).collect();
    let before = helper.usage().1;
    let fills = vec![r#"{"k":[0,0,0,1]}"#; 60_000].join(",");
    let mut input = sticker();
    input.pop();
    input.push_str(&format!(r#","x":[{fills}]}}"#));
    assert!(before + input.len() < limit);
    let third = 1.0 / 3.0;
    let options = format!(r#"{{"color":[{third},{third},{third}],"maximumOutputSize":8388608}}"#);
    let grown = || open_with(&helper, input.as_bytes(), &options);
    assert_eq!(grown(), Err(code(Failure::ResourceLimit)));
    assert_eq!(helper.usage().1, before);
    for &id in &ids {
        assert!(square(&helper, id, 128, vec![]).is_ok());
    }
    for &id in &ids[1..] {
        close(&helper, id).unwrap();
    }
    let grown = grown().unwrap().id;
    assert!(helper.usage().1 > before / 3 + 3 * input.len());
    assert!(helper.usage().1 <= limit);
    for id in [ids[0], grown] {
        assert!(square(&helper, id, 128, vec![]).is_ok());
        close(&helper, id).unwrap();
    }
    assert_eq!(helper.usage(), (0, 0, 0));
}

#[test]
fn a_large_frame_gets_through_while_small_ones_keep_coming() {
    let helper = helper(Limits { memory: 120 * MIB, ..Limits::default() });
    let ids: Vec<i64> = (0..9).map(|_| open(&helper, &sticker()).unwrap().id).collect();
    let done = std::sync::atomic::AtomicBool::new(false);
    let is_done = || done.load(std::sync::atomic::Ordering::Relaxed);
    let slowest = std::thread::scope(|scope| {
        let limit = std::time::Instant::now() + std::time::Duration::from_secs(60);
        for &id in &ids[1..] {
            let helper = &helper;
            scope.spawn(move || {
                while !is_done() && std::time::Instant::now() < limit {
                    assert!(square(helper, id, 512, vec![]).is_ok());
                }
            });
        }
        let slowest = (0..10)
            .map(|_| {
                let start = std::time::Instant::now();
                assert!(square(&helper, ids[0], 2048, vec![]).is_ok());
                start.elapsed()
            })
            .max();
        done.store(true, std::sync::atomic::Ordering::Relaxed);
        slowest.unwrap()
    });
    assert!(slowest < std::time::Duration::from_secs(4), "{slowest:?}");
}

#[test]
fn large_frames_wait_for_each_other() {
    let helper = helper(Limits { memory: 120 * MIB, ..Limits::default() });
    let ids: Vec<i64> = (0..8).map(|_| open(&helper, &sticker()).unwrap().id).collect();
    let small = square(&helper, ids[0], 1024, vec![]).unwrap();
    let large = square(&helper, ids[0], 2048, vec![]).unwrap();
    std::thread::scope(|scope| {
        for &id in &ids {
            let (helper, small, large) = (&helper, &small, &large);
            scope.spawn(move || {
                for turn in 0..3 {
                    assert!(square(helper, id, 1024, vec![]).unwrap() == *small, "{turn}");
                    assert!(square(helper, id, 2048, vec![]).unwrap() == *large, "{turn}");
                }
            });
        }
    });
    assert!(helper.usage().0 < ids.len());
}

#[test]
fn a_large_file_draws_and_takes_new_colors_alone() {
    let limited = helper(Limits { memory: 100 * MIB, ..Limits::default() });
    let free = plain();
    let id = open(&limited, &padded(7 * MIB)).unwrap().id;
    let local = open(&free, &sticker()).unwrap().id;
    for colors in [vec![], vec![color("**", 0.25, 0.0)], vec![color("**", 1.0, 0.0)]] {
        let expected = square(&free, local, 512, colors.clone()).unwrap();
        assert!(square(&limited, id, 512, colors).unwrap() == expected);
    }
    assert_eq!(square(&limited, id, 4000, vec![]), Err(code(Failure::UnsupportedInput)));
    assert!(square(&limited, id, 512, vec![]).is_ok());
}
