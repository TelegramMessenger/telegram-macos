use telegram_svg::color::ColorPicture;

fn is_ink_in_the_middle(body: &str) -> bool {
    let svg = format!(r##"<svg xmlns="http://www.w3.org/2000/svg" width="40" height="40">{body}</svg>"##);
    let image = ColorPicture::read(svg.into_bytes()).unwrap().image(1.0).unwrap();
    image.pixels[(20 * image.width + 20) * 4 + 3] == 255
}

fn faded(frames: &str, animation: &str) -> bool {
    is_ink_in_the_middle(&format!(
        r##"<style>@keyframes fade {{ {frames} }} .late {{ opacity: 0; animation: {animation} }}</style><rect class="late" width="40" height="40"/>"##
    ))
}

#[test]
fn an_element_that_fades_in_and_stays_is_drawn() {
    assert!(faded("from { opacity: 0 } to { opacity: 1 }", "fade 0.3s ease-in-out forwards"));
    assert!(faded("0% { opacity: 0; } 100% { opacity: 1; }", "fade .5s linear both 0.6s"));
    assert!(is_ink_in_the_middle(
        r##"<rect style="opacity: 0; animation: fade 1s forwards" width="40" height="40"/><style>@keyframes fade { to { opacity: 1 } }</style>"##
    ));
}

#[test]
fn an_element_that_does_not_stay_visible_is_not_drawn() {
    assert!(!faded("to { opacity: 1 }", "fade 0.3s"));
    assert!(!faded("to { opacity: 1 }", "fade 0.3s infinite both"));
    assert!(!faded("to { opacity: 0 }", "fade 0.3s forwards"));
    assert!(!faded("to { transform: scale(1) }", "fade 0.3s forwards"));
    assert!(!faded("to { opacity: 1 }", "other 0.3s forwards"));
}

#[test]
fn a_curve_with_commas_keeps_its_animation_whole() {
    let to = "to { opacity: 1 }";
    assert!(faded(to, "fade cubic-bezier(.1,.2,.3,1) 1s forwards"));
    assert!(faded(to, "other 1s steps(2, end), fade 1s cubic-bezier(.1, .2, .3, 1) both"));
    assert!(!faded(to, "fade 1s cubic-bezier(.1,.2,.3,1), other 1s forwards"));
}

#[test]
fn an_animation_that_runs_backwards_is_left_as_it_is() {
    let frames = "from { opacity: 0 } to { opacity: 1 }";
    for direction in ["reverse", "alternate", "alternate-reverse"] {
        assert!(!faded(frames, &format!("fade 1s {direction} forwards")), "{direction}");
    }
}

#[test]
fn a_very_long_animation_is_not_searched() {
    let words = " x".repeat(10_000);
    assert!(!faded("to { opacity: 1 }", &format!("fade 1s forwards{words}")));
}

#[test]
fn keyframes_accept_case_insensitive_keywords_and_require_whitespace_after_at_rule() {
    for rule in [
        "@KEYFRAMES fade { to { opacity: 1 } }",
        "@Keyframes fade { TO { OPACITY: 1 } }",
        "@keyframes fade { To { Opacity: 1 } }",
    ] {
        assert!(
            is_ink_in_the_middle(&format!(
                r##"<style>{rule} .late {{ opacity: 0; animation: fade 0.3s forwards }}</style><rect class="late" width="40" height="40"/>"##
            )),
            "{rule}"
        );
    }
    for rule in [
        "@keyframesfade { to { opacity: 1 } }",
        "@keyframes FADE { to { opacity: 1 } }",
    ] {
        assert!(
            !is_ink_in_the_middle(&format!(
                r##"<style>{rule} .late {{ opacity: 0; animation: fade 0.3s forwards }}</style><rect class="late" width="40" height="40"/>"##
            )),
            "{rule}"
        );
    }
}
