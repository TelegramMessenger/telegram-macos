use super::*;
use language::{binding, input, list, record};

const SOURCE: &str = r##"import app
state hero = nil
state art = ["rev": 0, "styled": false, "art": "", "model": "", "tint": "#000000", "actionTint": "#000000", "pill": "#000000", "photo": "", "lottie": false] from app.playbackState("collectible")
FillScreen(bottom: 0) { WalletCollectibleHero(hero: hero, art: art, width: 400) }
on replay() { app.replayMedia("collectible") }"##;

fn collectible(gift: bool, styled: bool) -> (Page, loom_runtime::model::Frame) {
    let env = component_environment("app");
    let family = include_str!("../../../../packages/LoomTelegram/Sources/LoomTelegram/Resources/families/wallet.loom");
    let prelude = loom_compiler::Prelude::parse(&format!("{}\n{family}", prelude())).unwrap();
    let options = loom_compiler::Options { prelude: Some(&prelude), ..language::options(&env.libraries) };
    let doc = loom_compiler::compile(SOURCE, &options).unwrap().document;
    let hero = record([
        ("gift", gift.into()),
        ("pill", false.into()),
        ("glass", false.into()),
        ("multiline", false.into()),
        ("side", if gift { 136 } else { 164 }.into()),
        ("mediaY", if gift { 20 } else { 56 }.into()),
        ("centerY", 88.into()),
        (
            "title",
            list([
                record([("text", "Plush Pepe ".into()), ("color", if gift { "white" } else { "text" }.into())]),
                record([("text", "#123".into()), ("color", if gift { "white@0.6" } else { "secondary" }.into())]),
            ]),
        ),
        ("titleY", if gift { 178 } else { 238 }.into()),
        ("textWidth", 312.into()),
        ("subtitle", "Collection".into()),
        ("subtitleY", if gift { 210 } else { 268 }.into()),
        ("subtitleHeight", 16.into()),
        ("subtitleSize", 13.into()),
        ("subtitleWeight", "regular".into()),
        ("subtitleColor", if gift { "white@0.6" } else { "secondary" }.into()),
        ("subtitleTap", (!gift).into()),
        ("description", if gift { "" } else { "About" }.into()),
        ("descriptionY", 296.into()),
        ("height", if gift { 248 } else { 312 }.into()),
    ]);
    let art = record([
        ("rev", 3.into()),
        ("styled", styled.into()),
        ("art", if gift { "walletHero:art:3" } else { "" }.into()),
        ("model", if gift { "frames:gift:once:end=last" } else { "" }.into()),
        ("tint", "#2f5e9e".into()),
        ("actionTint", "#5b8fd6".into()),
        ("pill", "#264b7e".into()),
        ("photo", "".into()),
        ("lottie", false.into()),
    ]);
    let bindings = [
        binding("app.playbackState", Kind::Source, Trust::App, [1, 1]),
        binding("app.replayMedia", Kind::Action, Trust::App, [1, 1]),
    ];
    let mut p = Page::open(&doc, Trust::App, &[], &bindings, Default::default());
    let (slot, generation, args) = subscription(&p, "app.playbackState");
    assert_eq!(args, ["collectible".into()]);
    p.set("hero", hero.clone());
    p.session.step(&[Event::Source { slot, generation, value: input(&art) }]).unwrap();
    let mut view =
        View::open(&doc, &[("hero", hero), ("art", art)], Opening { size: [400., 600.], ..CHAT }, &bindings, Default::default());
    let i = view.page.snapshot().unwrap().layout.instance(view.named("walletHero.media")).unwrap();
    (p, view.page.inspected_frame(i).unwrap())
}

fn images(p: &Page) -> Vec<String> {
    p.session
        .instances()
        .iter()
        .enumerate()
        .filter(|(_, i)| i.kind == NodeKind::Image as u8 || i.kind == NodeKind::Media as u8)
        .map(|(i, _)| p.property(i, PropKey::Image).unwrap().text())
        .collect()
}

#[test]
fn gift_draws_backdrop_art_and_model_and_replays_once() {
    let (mut p, f) = collectible(true, true);
    assert_eq!(images(&p), ["walletHero:backdrop:3:88", "walletHero:art:3", "frames:gift:once:end=last"]);
    assert_eq!([f.x, f.y, f.width, f.height], [132., 20., 136., 136.]);
    tap_all(&mut p);
    assert!(p.emitted().is_empty());
    assert_eq!(p.performed(), [("app.replayMedia".into(), vec!["collectible".into()])]);
}

#[test]
fn replacement_art_refreshes_media_identifiers() {
    let (mut p, _) = collectible(false, true);
    for rev in [4, 5] {
        let photo = format!("walletHero:photo:{rev}");
        let animation = format!("walletHero.lottie:{rev}");
        p.set(
            "art",
            record([("photo", Value::string(&photo)), ("lottie", true.into()), ("lottieId", Value::string(&animation))]),
        );
        assert_eq!(images(&p), [photo, animation, "next".into()]);
        p.tap("walletHero.animation");
        assert_eq!(p.performed(), [("app.replayMedia".into(), vec!["collectible".into()])]);
    }
}

#[test]
fn unstyled_gift_and_nft_collection_link() {
    let (p, _) = collectible(true, false);
    assert!(!images(&p).iter().any(|s| s.starts_with("walletHero:backdrop")));
    let (mut p, f) = collectible(false, true);
    assert_eq!(images(&p), ["next"]);
    assert_eq!(f.y, 56.);
    tap_all(&mut p);
    assert_eq!(p.emitted(), [("collection".into(), vec![])]);
}
