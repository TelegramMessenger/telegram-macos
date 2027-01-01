use telegram_widget_wire::reply::{Reply, encode};
use telegram_widget_wire::request::{Call, Request};
use telegram_widget_wire::row;

fn words(values: &[u32]) -> Vec<u8> {
    values.iter().flat_map(|value| value.to_le_bytes()).collect()
}

fn refuses_every_cut(bytes: &[u8], row: fn(&[u8]) -> Option<Vec<u8>>) {
    assert!(row(bytes).is_some());
    for end in 0..bytes.len() {
        assert_eq!(row(&bytes[..end]), None, "{end}");
    }
    assert_eq!(row(&[bytes, &[0]].concat()), None);
}

#[test]
fn request_rows() {
    let request = Request {
        call: Call::Ops,
        text: Some("[]"),
        texts: Some(vec!["a", ""]),
        flag: Some(true),
        words: Some(&[1, 2, 3, 4]),
        strings: Some(&[]),
        canvas: None,
    };
    let bytes = request.encode().unwrap();
    assert_eq!(row::request(&bytes), Some(words(&[4, 3, 1, 12, 2, 1, 2, 23, 1, 0, 0, 1, 1, 1, 35, 4, 1, 0, 0, 0])));
    refuses_every_cut(&bytes, row::request);
    assert_eq!(row::request(&[0, 0, 0, 3, b'o', b'p', b't', 0, 0, 0, 0, 0, 0]), None);
}

#[test]
fn reply_rows() {
    let reply = Reply {
        text: Some("é".to_string()),
        canvas_ids: Some(vec![-1]),
        canvas_keys: None,
        nodes: 24,
        stopped: None,
        cpu_ms: 1.5,
        diagnostics: vec![vec!["k".into(), "d".into()]],
    };
    let bytes = encode(&reply);
    let cpu = 1.5f64.to_bits();
    let expected =
        [24, 0, cpu as u32, (cpu >> 32) as u32, 1, 24, 2, 0, 1, 1, u32::MAX, u32::MAX, 0, 1, 2, 58, 1, 63, 1];
    assert_eq!(row::reply(&bytes), Some(words(&expected)));
    refuses_every_cut(&bytes, row::reply);
    let marked = encode(&Reply { text: Some("\u{feff}x"), ..Reply::default() });
    assert_eq!(row::reply(&marked).unwrap()[16..28], words(&[1, 27, 1]));
}

#[test]
fn a_reply_text_that_is_only_a_byte_order_mark_is_empty() {
    let marked = encode(&Reply { text: Some("\u{feff}"), stopped: Some(""), ..Reply::default() });
    assert_eq!(row::reply(&marked).unwrap()[16..40], words(&[1, 0, 0, 1, 0, 0]));
}

#[test]
fn open_option_rows() {
    let bytes = [0, 0, 0, 4, b'd', b'a', b'r', b'k', 1, 0];
    assert_eq!(row::open_options(&bytes), Some(words(&[4, 4, 1, 0])));
    refuses_every_cut(&bytes, row::open_options);
    let theme = |length: usize| [&(length as u32).to_be_bytes()[..], &vec![b'x'; length], &[0, 0]].concat();
    assert!(row::open_options(&theme(4096)).is_some());
    assert_eq!(row::open_options(&theme(4097)), None);
    assert_eq!(row::open_options(&[0, 0, 0, 1, 0xff, 0, 0]), None);
    assert_eq!(row::open_options(&[0, 0, 0, 0, 2, 0]), None);
}
