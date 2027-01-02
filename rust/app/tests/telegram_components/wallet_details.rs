use super::*;
use language::{list, record};
fn row(id: &str, fields: &[(&str, Value)]) -> Value {
    let mut base = record([
        ("id", id.into()),
        ("label", id.into()),
        ("value", "v".into()),
        ("icon", "".into()),
        ("badge", "".into()),
        ("badgeColor", "accent".into()),
        ("action", "".into()),
        ("secondary", "".into()),
        ("valueColor", "text".into()),
        ("address", false.into()),
        ("loading", false.into()),
        ("tap", false.into()),
        ("showAction", false.into()),
        ("height", 38.into()),
        ("valueMax", 180.into()),
        ("placeholderY", 11.into()),
    ]);
    if let Value::Record(ref mut r) = base {
        for (k, v) in fields {
            r.set(k, v.clone());
        }
    }
    base
}

fn table(receipt: bool) -> (loom_compiler::Document, Value) {
    let source = format!(
        r#"state table = ["column": 80, "spoken": "", "rows": []]
Screen {{ WalletDetailsTable(table: table, receipt: {receipt}, label: "Details") }}"#
    );
    let measured = record([
        ("column", 80.into()),
        ("spoken", "fee: 1".into()),
        (
            "rows",
            list([
                row(
                    "recipient",
                    &[
                        ("tap", true.into()),
                        ("action", "send".into()),
                        ("showAction", true.into()),
                        ("actionWidth", 40.into()),
                        ("actionY", (-1).into()),
                        ("actionLabel", "Send".into()),
                        ("valueColor", "accent".into()),
                    ],
                ),
                row(
                    "address",
                    &[
                        ("address", true.into()),
                        (
                            "spans",
                            list([
                                record([("text", "AAAA".into())]),
                                record([("text", " ".into())]),
                                record([("text", "BBBB".into()), ("color", "secondary".into())]),
                            ]),
                        ),
                        ("height", 70.into()),
                        ("tap", true.into()),
                        ("action", "send".into()),
                        ("showAction", false.into()),
                    ],
                ),
                row(
                    "fee",
                    &[
                        ("icon", "icon.gram".into()),
                        ("iconY", 0.into()),
                        ("secondary", "$1".into()),
                        ("secondaryMax", 100.into()),
                        ("secondaryY", 0.into()),
                        ("badge", "1%".into()),
                        ("badgeMax", 100.into()),
                        ("badgeY", (-1).into()),
                    ],
                ),
                row("loading", &[("loading", true.into()), ("value", "".into())]),
            ]),
        ),
    ]);
    (language::built(&source, Some(&prelude()), &[]).unwrap().0.document, measured)
}

#[test]
fn measured_heights_shared_column_and_one_send_pill() {
    let (doc, data) = table(false);
    let mut v = View::open(&doc, &[], Opening { size: [360., 800.], ..CHAT }, &[], Default::default());
    v.set("table", data);
    v.layout();
    let mut labels = vec![];
    let mut fee = None;
    let mut pills = 0;
    for i in 0..v.session().instances().len() {
        if v.session().instances()[i].kind != NodeKind::Text as u8 {
            continue;
        }
        if let Some(text) = v.property(i, PropKey::Text) {
            match text.text().as_str() {
                "recipient" | "address" | "fee" | "loading" => labels.push(v.page.inspected_frame(i as u32).unwrap()),
                "$1" => fee = Some(v.page.inspected_frame(i as u32).unwrap()),
                "send" => pills += 1,
                _ => (),
            }
        }
    }
    assert_eq!(labels.iter().map(|f| f.x).collect::<Vec<_>>(), [32.; 4]);
    assert_eq!(labels.iter().map(|f| f.y - labels[0].y).collect::<Vec<_>>(), [0., 38., 108., 146.]);
    assert_eq!(fee.unwrap().y, labels[2].y);
    assert_eq!(pills, 1);
}

#[test]
fn only_tappable_rows_and_pill_emit() {
    let (doc, data) = table(false);
    let mut p = Page::open(&doc, Trust::App, &[], &[], Default::default());
    p.set("table", data);
    tap_all(&mut p);
    let mut events = p.emitted();
    events.sort_by_key(|e| format!("{}:{}", e.0, e.1[0].text()));
    assert_eq!(
        events,
        [
            ("detail".into(), vec!["address".into()]),
            ("detail".into(), vec!["recipient".into()]),
            ("detailAction".into(), vec!["recipient".into()])
        ]
    );
}

#[test]
fn receipt_tints_both_columns() {
    let (doc, data) = table(true);
    let mut p = Page::open(&doc, Trust::App, &[], &[], Default::default());
    p.set("table", data);
    let fills: Vec<_> = p.kinds(NodeKind::Rect).into_iter().filter_map(|i| p.property(i, PropKey::Background)).collect();
    for tint in ["text@0.043|text@0.157", "text@0.016|text@0.083"] {
        assert!(fills.contains(&tint.into()), "{fills:?}");
    }
}
