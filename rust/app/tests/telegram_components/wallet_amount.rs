use super::*;
use language::{list, record};
use loom_compiler::language::Fields;
use loom_runtime::layout::{page::plain_text, tree::Kind};

fn measured(hero: &str, pending: bool, fiat: &str, status: &str, integral: i64) -> Value {
    let span = |text: &str, size: i64, color: &str| {
        record([
            ("text", text.into()),
            ("size", size.into()),
            ("weight", "bold".into()),
            ("rounded", true.into()),
            ("color", color.into()),
        ])
    };
    let value = [fiat, status].into_iter().filter(|s| !s.is_empty()).collect::<Vec<_>>().join(", ");
    record([
        ("hero", hero.into()),
        ("pending", pending.into()),
        ("amount", list([span("+12", integral, "green"), span(".345", 32, "green"), span(" GRAM", 32, "#0088ff|#30A1F5")])),
        ("amountFontSize", integral.into()),
        ("amountMax", 300.into()),
        ("amountY", if hero.is_empty() { 16 } else { 74 }.into()),
        ("fiat", fiat.into()),
        ("fiatY", 132.into()),
        ("status", status.into()),
        ("statusColor", "accent".into()),
        ("height", 160.into()),
        ("label", "+12.345 GRAM".into()),
        ("value", Value::string(&value)),
    ])
}

fn layout(hero: Value) -> View {
    let mut v = component_view(
        "wallet",
        "state hero = [:]\nScreen { WalletAmountHero(hero: hero, width: 360) }",
        &[],
        [360., 800.],
        false,
    );
    v.set("hero", hero);
    v.layout();
    v
}

fn text(v: &View, label: Option<&str>) -> usize {
    v.all(Kind::Text)
        .into_iter()
        .map(|e| v.page.snapshot().unwrap().layout.instance(e).unwrap() as usize)
        .find(|&i| match label {
            Some(t) => v.property(i, PropKey::Text) == Some(t.into()),
            None => v.property(i, PropKey::Spans).is_some_and(|v| v != Value::Null),
        })
        .unwrap()
}

fn spans(v: &View, i: usize) -> String {
    let s = v.session();
    let prop =
        s.instances()[i].properties.slice(s.properties()).unwrap().iter().find(|p| p.key == PropKey::Spans as u16).unwrap();
    plain_text(s.values(), prop.value).unwrap()
}

#[test]
fn diamond_amount_fiat_and_accessibility() {
    let mut v = layout(measured("diamond", false, "$36.66", "", 48));
    let media = v.all(Kind::Media);
    assert_eq!(media.len(), 1);
    let i = v.page.snapshot().unwrap().layout.instance(media[0]).unwrap() as usize;
    assert_eq!(v.property(i, PropKey::Image), Some("walletAmount.diamond".into()));
    assert_eq!(v.property(i, PropKey::Opacity).unwrap().as_double(), Some(1.));
    let playback = v.property(i, PropKey::Playback).unwrap();
    assert!((playback.field("width").as_double().unwrap() - 110. * 78. / 118.).abs() <= 0.0001);
    let amount = text(&v, None);
    assert_eq!(spans(&v, amount), "+12.345 GRAM");
    assert_eq!(v.property(amount, PropKey::FontSize), Some(48.into()));
    assert_eq!(v.page.inspected_frame(amount as u32).unwrap().y, 74.);
    assert_eq!(v.property(amount, PropKey::Mask), Some("".into()));
    let fiat = text(&v, Some("$36.66"));
    assert_eq!(v.page.inspected_frame(fiat as u32).unwrap().y, 132.);
    let range = 0..v.session().instances().len();
    assert!(!range.clone().any(|i| v.property(i, PropKey::Text) == Some("•".into())));
    let groups: Vec<_> = range.filter(|&i| v.property(i, PropKey::AccessibilityLabel) == Some("+12.345 GRAM".into())).collect();
    assert_eq!(groups.len(), 1);
    assert_eq!(v.frame(v.element(groups[0]))[3], 160.);
}

#[test]
fn pending_shimmer_and_status_spacing() {
    let mut v = layout(measured("diamond", true, "—", "Processing", 48));
    let i = v.page.snapshot().unwrap().layout.instance(v.first(Kind::Media)).unwrap() as usize;
    assert_eq!(v.property(i, PropKey::Opacity), Some(0.5.into()));
    assert_eq!(v.property(text(&v, None), PropKey::Mask), Some("pending".into()));
    let [dot, status, fiat] = ["•", "Processing", "—"].map(|label| {
        let i = text(&v, Some(label));
        v.page.inspected_frame(i as u32).unwrap()
    });
    assert_eq!(dot.x - fiat.x - fiat.width, 6.);
    assert_eq!(status.x - dot.x - dot.width, 4.);
    assert_eq!(status.y, fiat.y);
}

#[test]
fn fitted_amount_font() {
    let v = layout(measured("diamond", false, "", "", 36));
    assert_eq!(v.property(text(&v, None), PropKey::FontSize), Some(36.into()));
}

#[test]
fn usdt_original_colors_and_no_hero() {
    let v = layout(measured("usdt", false, "", "", 48));
    assert!(v.all(Kind::Media).is_empty());
    let images = v.all(Kind::Image);
    assert_eq!(images.len(), 1);
    let i = v.page.snapshot().unwrap().layout.instance(images[0]).unwrap() as usize;
    assert_eq!(v.property(i, PropKey::Image), Some("Wallet_TransactionUsdtLarge".into()));
    assert_eq!(v.property(i, PropKey::RenderingMode), Some("original".into()));
    let mut v = layout(measured("", false, "", "", 48));
    assert!(v.all(Kind::Media).is_empty() && v.all(Kind::Image).is_empty());
    let amount = text(&v, None);
    assert_eq!(v.page.inspected_frame(amount as u32).unwrap().y, 16.);
}
#[test]
fn amount_and_fiat_roll_from_one_clock() {
    let mut v = component_view(
        "wallet",
        r#"state hero = [:]
state intro = ["phase": "pending", "at": 0, "pace": 1]
Screen { WalletAmountHero(hero: hero, width: 360, intro: intro) }"#,
        &[],
        [360., 800.],
        false,
    );
    v.change("hero", measured("diamond", false, "$36.66", "", 48));
    for label in [None, Some("$36.66")] {
        assert_eq!(v.property(text(&v, label), PropKey::Roll).unwrap().field("pending"), &Value::from(true));
    }
    v.change("intro", record([("phase", "roll".into()), ("at", 100.0.into()), ("pace", 0.5.into())]));
    let [amount, fiat] = [None, Some("$36.66")].map(|label| v.property(text(&v, label), PropKey::Roll).unwrap());
    assert_eq!(amount.field("pending"), &Value::from(false));
    assert_eq!(amount.field("at").as_double(), Some(100.));
    for (roll, key, want) in [(&amount, "duration", 0.21), (&fiat, "delay", 0.025), (&fiat, "duration", 0.185)] {
        assert!((roll.field(key).as_double().unwrap() - want).abs() <= 1e-9);
    }
}

#[test]
fn details_address_waits_for_reveal() {
    let mut v = component_view(
        "",
        r#"state table = ["column": 80, "spoken": "", "rows": []]
state intro = ["phase": "pending", "tick": 0, "reveal": 0]
Screen { WalletDetailsTable(table: table, intro: intro) }"#,
        &[],
        [360., 800.],
        false,
    );
    let row = record([
        ("id", "address".into()),
        ("label", "Recipient".into()),
        ("value", "".into()),
        ("icon", "".into()),
        ("badge", "".into()),
        ("badgeColor", "accent".into()),
        ("action", "".into()),
        ("secondary", "".into()),
        ("valueColor", "text".into()),
        ("address", true.into()),
        ("loading", false.into()),
        ("tap", false.into()),
        ("showAction", false.into()),
        ("height", 70.into()),
        ("valueMax", 180.into()),
        ("placeholderY", 11.into()),
        ("spans", list([record([("text", "AAAA".into())])])),
    ]);
    v.change("table", record([("column", 80.into()), ("spoken", "".into()), ("rows", list([row]))]));
    assert_eq!(v.property(text(&v, None), PropKey::Opacity).unwrap().as_double(), Some(0.));
    v.change("intro", record([("phase", "reveal".into()), ("tick", 3.into()), ("reveal", 0.5.into())]));
    assert_eq!(v.property(text(&v, None), PropKey::Opacity).unwrap().as_double(), Some(1.));
    v.change("intro", record([("phase", "".into()), ("tick", 3.into()), ("reveal", 2.0.into())]));
    assert_eq!(spans(&v, text(&v, None)), "AAAA");
}
