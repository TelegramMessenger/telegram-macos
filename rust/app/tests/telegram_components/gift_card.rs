use super::*;
use language::{list, record};
use loom_compiler::language::Fields;
use loom_runtime::model::Frame;

const SOURCE: &str = r#"state gifts = []
state width = 0
state picked = ""
VStack(spacing: 0, alignment: .leading) { GiftRow(gifts: gifts, width: width, selected: picked) }.onTap { }"#;

fn gift(key: &str, price: bool, ribbon: bool, backdrop: &str, pattern: bool) -> Value {
    let price_tag = record([
        ("spans", list([record([("text", "100".into())])])),
        ("ink", "#3e88f7ff".into()),
        ("fill", "#3e88f733".into()),
        ("glass", false.into()),
        ("width", 40.into()),
        ("height", 26.into()),
        ("dark", false.into()),
        ("tint", "".into()),
        ("effect", "".into()),
    ]);
    let art = record([
        ("colors", list(["#522124", "#653634"])),
        ("text", "Rare".into()),
        ("textColor", "#ffffff".into()),
        ("glass", false.into()),
        ("outline", true.into()),
    ]);
    record([
        ("id", Value::string(&format!("gift.{key}"))),
        ("key", key.into()),
        ("giftId", key.into()),
        ("label", "Gift".into()),
        ("value", "".into()),
        ("glass", false.into()),
        ("surface", "#ffffffff".into()),
        ("dark", false.into()),
        ("tint", "#ffffff80".into()),
        ("clip", (!ribbon).into()),
        ("sticker", Value::string(&format!("frames:{key}:still"))),
        ("market", false.into()),
        ("text", Value::Null),
        ("starsLine", Value::Null),
        ("priceBadge", Value::Null),
        ("backdrop", backdrop.into()),
        ("patternOnly", pattern.into()),
        ("backdropCenter", 0.0.into()),
        ("avatar", "".into()),
        ("pinned", false.into()),
        ("invisible", false.into()),
        ("locked", false.into()),
        ("ton", Value::Null),
        ("premiumBorder", "".into()),
        ("toggle", Value::Null),
        ("height", if price { 135.into() } else { 130.into() }),
        ("payment", false.into()),
        ("price", if price { price_tag } else { Value::Null }),
        ("ribbon", if ribbon { art } else { Value::Null }),
    ])
}

fn priced(key: &str) -> Value {
    gift(key, true, false, "", false)
}

fn layout(gifts: Value, width: i64) -> View {
    let prelude = loom_compiler::Prelude::parse(&prelude()).unwrap();
    let libraries = loom_compiler::libraries::Libraries::standard();
    let options = loom_compiler::Options {
        prelude: Some(&prelude),
        trust: loom_compiler::Trust::Untrusted,
        ..language::options(&libraries)
    };
    let doc = loom_compiler::compile(SOURCE, &options).unwrap().document;
    View::open(
        &doc,
        &[("gifts", gifts), ("width", width.into())],
        Opening { size: [width as f64, 600.], ..CHAT },
        &[],
        Default::default(),
    )
}

fn instance(v: &View, element: u32) -> usize {
    v.page.snapshot().unwrap().layout.instance(element).unwrap() as usize
}

fn frame(v: &mut View, id: &str) -> Frame {
    let at = (0..v.session().instances().len())
        .find(|&i| [PropKey::Id, PropKey::Image].iter().any(|&k| v.property(i, k) == Some(id.into())))
        .unwrap();
    v.page.inspected_frame(at as u32).unwrap()
}

#[test]
fn collectible_backdrop_is_inset_except_for_pattern_only() {
    let mut v = layout(
        list([
            gift("a", true, false, "uniqueGiftBackdrop:1,2,3,0,,i,60.0,16.0,0", false),
            gift("b", true, false, "uniqueGiftBackdrop:1,2,3,0,,i,62.0,16.0,1", true),
        ]),
        501,
    );
    for (id, inset) in [("gift.a", 1.), ("gift.b", 0.)] {
        let layers: Vec<_> = v
            .children(v.named(id))
            .into_iter()
            .filter(|&e| {
                let at = instance(&v, e);
                v.property(at, PropKey::Clip) == Some(true.into())
                    && v.property(at, PropKey::CornerRadius).and_then(|x| x.as_double()) == Some(16.)
            })
            .collect();
        assert_eq!(layers.len(), 1);
        let at = instance(&v, layers[0]);
        let ground = v.page.inspected_frame(at as u32).unwrap();
        let card = frame(&mut v, id);
        assert_eq!(
            [ground.x, ground.y, ground.width, ground.height],
            [card.x + inset, card.y + inset, card.width - 2. * inset, card.height - 2. * inset]
        );
        assert_eq!(
            v.children(layers[0]).iter().any(|&e| v.property(instance(&v, e), PropKey::Gradient).is_some_and(|x| !x.is_null())),
            inset > 0.
        );
    }
    for (i, node) in v.session().instances().iter().enumerate() {
        if node.kind == NodeKind::Media as u8 {
            assert!(!v.property(i, PropKey::Image).unwrap().text().starts_with("uniqueGiftBackdrop:"));
        }
    }
}

#[test]
fn tiles_floor_width_and_keep_spacing() {
    let mut v = layout(list(["a", "b", "c"].map(priced)), 501);
    let a = frame(&mut v, "gift.a");
    assert_eq!([a.width, a.height, a.x], [147., 135., 20.]);
    assert_eq!(frame(&mut v, "gift.b").x, 177.);
    assert_eq!(frame(&mut v, "gift.c").x, 334.);
}

#[test]
fn smaller_price_variants_fit_the_card() {
    let Value::Record(mut card) = priced("price") else { panic!() };
    let Value::Record(mut tag) = card.get("price").unwrap().clone() else { panic!() };
    let spans = list([record([("text", "12,345.123456789 Grams".into())])]);
    tag.set("spans", spans.clone());
    tag.set("width", 135.into());
    tag.set("height", 26.into());
    tag.set("effect", "price_pill".into());
    for (name, w, h) in [("short", 115, 25), ("small", 104, 24)] {
        tag.set(name, record([("spans", spans.clone()), ("width", w.into()), ("height", h.into())]));
    }
    card.set("price", Value::Record(tag));
    for (width, expected) in [(501, [135., 26.]), (440, [115., 25.]), (390, [102., 24.])] {
        let mut v = layout(list([Value::Record(card.clone())]), width);
        let card = frame(&mut v, "gift.price");
        let pill = frame(&mut v, "price_pill");
        assert_eq!([pill.width, pill.height], expected);
        assert!(pill.x - card.x >= 4.);
        assert!(card.x + card.width - pill.x - pill.width >= 4.);
    }
}

#[test]
fn sticker_is_five_above_a_price_and_centered_without() {
    let mut v = layout(list([priced("a"), gift("b", false, false, "", false)]), 501);
    let card = frame(&mut v, "gift.a");
    let sticker = frame(&mut v, "frames:a:still");
    assert_eq!([sticker.width, sticker.height, sticker.y - card.y, sticker.x - card.x], [80., 80., 5., 34.]);
    let plain = frame(&mut v, "gift.b");
    assert_eq!(plain.height, 135.);
    assert_eq!(frame(&mut v, "frames:b:still").y - plain.y, 28.);
}

#[test]
fn ribbon_overhangs_the_top_trailing_corner() {
    let mut v = layout(list([gift("a", true, true, "", false)]), 500);
    let card = instance(&v, v.named("gift.a"));
    let ribbon = instance(&v, v.named("gift.ribbon.a"));
    let nodes = v.session().instances();
    let belongs =
        |i, ancestor| std::iter::successors(Some(i), |&at: &usize| nodes[at].parent.map(|n| n as usize)).any(|n| n == ancestor);
    assert!(belongs(ribbon, card));
    let gradient = (0..nodes.len())
        .rev()
        .filter(|&i| belongs(i, ribbon))
        .find_map(|i| v.property(i, PropKey::Gradient).filter(|g| g.as_record().is_some()))
        .unwrap();
    assert_eq!(gradient.field("start"), &list([1, 1]));
    assert_eq!(gradient.field("end"), &list([0, 0]));
    let ring = (0..nodes.len())
        .rev()
        .find(|&i| {
            belongs(i, card)
                && nodes[i].kind == NodeKind::Image as u8
                && v.property(i, PropKey::Image) == Some("theme:GiftRibbon".into())
        })
        .unwrap();
    let padding = v.tree().style(v.element(ring)).padding;
    assert_eq!(padding.leading + padding.trailing, 0.);
    let card = frame(&mut v, "gift.a");
    let art = frame(&mut v, "gift.ribbon.a");
    assert_eq!([art.width, art.height, art.x + art.width - card.x - card.width, art.y - card.y], [58., 58., 2., -2.]);
    let outline = v.page.inspected_frame(ring as u32).unwrap();
    assert_eq!([outline.width, outline.height, outline.x + outline.width - card.x - card.width], [66., 66., 6.5]);
}

#[test]
fn tap_emits_gift_key_and_selection_draws_one_border() {
    let mut v = layout(list([priced("a"), priced("b")]), 500);
    v.change("picked", "b");
    let borders = v
        .session()
        .instances()
        .iter()
        .enumerate()
        .filter(|(at, node)| {
            node.kind == NodeKind::Rect as u8 && v.property(*at, PropKey::BorderWidth).and_then(|n| n.as_double()) == Some(3.)
        })
        .count();
    assert_eq!(borders, 1);
    v.tap("gift.b");
    let values = v.session().values();
    let (name, args) = v
        .session()
        .effects()
        .iter()
        .find_map(|e| match e {
            Effect::Emit { name, args, .. } => Some((values.string(*name).unwrap(), args)),
            _ => None,
        })
        .unwrap();
    assert_eq!(name, "gift");
    assert_eq!(args.iter().map(|&arg| language::read(values, arg)).collect::<Vec<_>>(), [Value::from("b")]);
}
