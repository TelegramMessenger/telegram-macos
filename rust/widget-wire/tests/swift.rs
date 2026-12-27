mod common;

use common::{dump, hex};
use telegram_widget_wire::reply::{decode, encode};

fn bytes(hex: &str) -> Vec<u8> {
    (0..hex.len()).step_by(2).map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap()).collect()
}

#[test]
fn same_answers_as_swift() {
    for line in include_str!("swift.txt").lines() {
        let mut fields = line.splitn(3, '\t');
        let maximum = fields.next().unwrap().parse().unwrap();
        let input = bytes(fields.next().unwrap());
        let got = decode(&input, maximum).map_or("none".into(), |r| format!("{} {}", dump(&r), hex(&encode(&r))));
        assert_eq!(got, fields.next().unwrap(), "{line}");
    }
}
