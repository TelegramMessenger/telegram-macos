use super::*;
use loom_runtime::{
    environment::{Answer, Environment, Fact},
    layout::page::plain_text,
    session::Input,
};
const AMOUNT: i64 = 1_234_567_890_123;

fn funding(strings: &[(&'static str, &'static str)]) -> Page {
    let s = screen("WalletUI", "ton.add_funds");
    assert_eq!(&*s.document.title, "Fragment.Ton.AddFunds.Title");
    for (key, value) in [
        ("presentation", "modal"),
        ("button", "Fragment.Ton.AddFunds.Action"),
        ("returnKey", "primary"),
        ("analytics", "ton.add_funds"),
    ] {
        assert_eq!(s.document.meta.get(key), Some(&value.into()));
    }
    assert_eq!(s.document.meta.get("closeButton"), Some(&true.into()));
    let fact = Fact {
        opcode: loom_compiler::Builtin::FormatUnits as u8,
        arguments: &[Input::Int(AMOUNT), Input::Int(9), Input::Int(2)],
        answer: Answer::Format(&[Input::Text("."), Input::Text(",")]),
    };
    let env = Environment::new(strings, &[fact]).unwrap();
    let calls = bindings(&s, &["ui.done", "navigate.link"]);
    Page::open(&s.document, Trust::App, &[("tonAmount", AMOUNT.into())], &calls, env)
}

fn header(p: &Page, i: usize) -> String {
    let props = p.session.instances()[i].properties.slice(p.session.properties()).unwrap();
    assert!(!props.iter().any(|v| v.key == PropKey::OnTap as u16 && v.action.is_some()));
    let spans = props.iter().find(|v| v.key == PropKey::Spans as u16).unwrap();
    plain_text(p.session.values(), spans.value).unwrap()
}

#[test]
fn amount_and_single_fragment_link() {
    let link = "https://fragment.com/ads/topup";
    let info = "You can add funds to your balance via the third-party platform Fragment.";
    let mut p = funding(&[
        ("Fragment.Ton.AddFunds.Header.Amount", "%1$@ TON Needed"),
        ("Fragment.Ton.AddFunds.Header.Info", info),
        ("Fragment.Ton.AddFunds.Link", link),
    ]);
    assert_eq!(header(&p, p.find("funding-header").unwrap()), format!("1,234.56 TON Needed\n\n{info}"));
    assert_eq!(p.property(*p.kinds(NodeKind::Media).last().unwrap(), PropKey::Image), Some("frames:app.diamond:loop".into()));
    assert!(!p.session.has_handler("close"));
    assert!(p.performed().is_empty());
    assert_eq!(p.value("submitted"), false.into());
    p.handle("primary", &[]);
    assert_eq!(p.performed(), [("navigate.link".into(), vec![link.into()]), ("ui.done".into(), vec![])]);
    p.handle("primary", &[]);
    assert!(p.performed().is_empty());
    assert_eq!(p.value("tonAmount"), AMOUNT.into());
    assert_eq!(p.value("submitted"), true.into());
}

#[test]
fn raw_keys_and_media_order() {
    let mut p = funding(&[("Fragment.Ton.AddFunds.Header.Amount", "Fragment.Ton.AddFunds.Header.Amount:%1$@")]);
    let mut items = Vec::new();
    for (i, node) in p.session.instances().iter().enumerate() {
        if node.kind == NodeKind::Media as u8 {
            items.push(format!("media:{}", p.property(i, PropKey::Image).unwrap().text()));
        }
        if node.kind == NodeKind::Text as u8 {
            items.push(format!("text:{}:{}", p.property(i, PropKey::Id).unwrap().text(), header(&p, i)));
        }
    }
    assert_eq!(
        items,
        [
            "media:frames:app.diamond:loop",
            "text:funding-header:Fragment.Ton.AddFunds.Header.Amount:1,234.56\n\nFragment.Ton.AddFunds.Header.Info"
        ]
    );
    p.handle("primary", &[]);
    assert_eq!(p.performed(), [("navigate.link".into(), vec!["Fragment.Ton.AddFunds.Link".into()]), ("ui.done".into(), vec![])]);
}
