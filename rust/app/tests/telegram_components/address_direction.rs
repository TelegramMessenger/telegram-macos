use super::*;
use loom_runtime::layout::tree::{Kind, bit};

fn address(source: &str, rtl: bool) -> View {
    let v = component_view("wallet", &format!("ZStack(alignment: .topLeading) {{ {source} }}"), &[], [400.; 2], rtl);
    assert_eq!(v.tree().n(v.page.snapshot().unwrap().layout.root()).has(bit::RTL), rtl);
    v
}

fn rows(source: &str, rtl: bool) -> Vec<Vec<String>> {
    let mut v = address(source, rtl);
    let mut items = Vec::new();
    for e in v.all(Kind::Text) {
        let i = v.page.snapshot().unwrap().layout.instance(e).unwrap();
        let f = v.page.inspected_frame(i).unwrap();
        items.push((f.y, f.x, v.property(i as usize, PropKey::Text).unwrap().text()));
    }
    items.sort_by(|a, b| a.0.total_cmp(&b.0).then(a.1.total_cmp(&b.1)));
    items.chunk_by(|a, b| a.0 == b.0).map(|row| row.iter().map(|item| item.2.clone()).collect()).collect()
}

#[test]
fn transaction_address_reads_left_to_right() {
    for rtl in [false, true] {
        assert_eq!(rows(r#"AddressGroups(groups: ["UQBy", "Abfg", "xY9z"])"#, rtl), [["UQBy", "Abfg", "xY9z"]]);
    }
}

#[test]
fn receive_grid_reads_left_to_right() {
    for rtl in [false, true] {
        assert_eq!(
            rows(r#"AddressGrid(groups: ["UQBy", "4mR3", "kV0p", "9QwE", "rTyU", "iOpA"])"#, rtl),
            [["UQBy", "4mR3", "kV0p"], ["9QwE", "rTyU", "iOpA"]]
        );
    }
}

#[test]
fn ring_starts_in_same_place() {
    for rtl in [false, true] {
        let v = address(
            r#"ReceiveAddressRing(ring: "UQBY 4MR3 KV0P", g: ["size": 12, "offset": 0, "tracking": 0, "inset": 0], moving: false, width: 700, id: "ring")"#,
            rtl,
        );
        let text = v.named("ring");
        assert!(!v.tree().n(v.tree().n(text).parent).has(bit::RTL));
        let [x, _, width, _] = v.frame(text);
        assert_eq!([x, width], [0., 700.]);
    }
}
