use telegram_svg::color::ColorPicture;

fn painted(body: &str) -> Vec<u8> {
    let text = format!("<svg xmlns='http://www.w3.org/2000/svg' width='32' height='32'>{body}</svg>");
    ColorPicture::read(text.into_bytes()).expect("a picture").image(1.0).expect("an image").pixels
}

#[test]
fn a_variable_that_the_file_does_not_set_has_its_fallback() {
    let shape = |look: &str| painted(&format!("<path d='M4 4H28V24Z' {look}/>"));
    let expected = shape("fill='#b88cd9' stroke='#6e2e9e' stroke-width='3'");
    for look in [
        "fill='var(--fill-0, #B88CD9)' stroke='var(--stroke-0, #6E2E9E)' stroke-width='var(--width, 3)'",
        "fill='var(--a,var( --b , rgb(184, 140, 217) ))' stroke='VAR(--c,#6e2e9e)' stroke-width='3'",
        "style='fill:var(--fill-0, #B88CD9);stroke:var(--stroke-0, #6E2E9E) !important;stroke-width:3' stroke='red'",
    ] {
        assert!(shape(look) == expected, "{look}");
    }
    let sheet = "<style>.a{fill:var(--fill-0, #B88CD9);stroke:var(--b, #6e2e9e);stroke-width:3}</style>";
    assert!(painted(&format!("{sheet}<path class='a' d='M4 4H28V24Z'/>")) == expected);
    let sized = painted("<rect style='width:var(--w, 12px);height:var(--h, 8px)'/>");
    assert!(sized == painted("<rect width='12' height='8'/>"));
    assert!(shape("fill='var(--fill-0)'") == shape(""));
}

#[test]
fn a_variable_that_the_file_sets_is_used() {
    let shape = |look: &str| format!("<path d='M4 4H28V24Z' {look}/>");
    let expected = painted(&shape("fill='#4c99ff' stroke='#1961ee' stroke-width='3'"));
    let used = shape("fill='var(--a)' stroke='var( --b , red)' stroke-width='var(--c,1)'");
    let sheet = |text: &str, body: &str| painted(&format!("<style>{text}</style>{body}"));
    for text in [
        ":root{--a:#4C99FF;--b:#1961ee;--c:3}",
        "svg{--b:var(--d);--a:#4C99FF;--c: 3 ;--d:#1961ee}",
        "*{--a:red!important;--c:3}svg{--b:#1961ee}path{--a:#4C99FF!important}",
        ":root{--a:#4C99FF;--A:red;--b:#1961ee}path{--c:var(--e,3)}",
    ] {
        assert!(sheet(text, &used) == expected, "{text}");
    }
    let styled = shape("class='a'");
    assert!(
        sheet(":root{--a:#4c99ff;--b:#1961ee}.a{fill:var(--a);stroke:var(--b);stroke-width:3}", &styled) == expected
    );
    let group = |style: &str, body: &str| format!("<g style='{style}'>{body}</g>");
    let inner = group("--b:#1961ee;--c:3", &used);
    assert!(painted(&group("--a:#4c99ff;--b:red", &(inner.clone() + &group("--a:red", "")))) == expected);
    let defined = format!(
        "<defs>{}</defs><use href='#p' style='--a:#4c99ff;--b:#1961ee;--c:3'/>",
        used.replace("<path", "<path id='p'")
    );
    assert!(painted(&defined) == expected);
    let fading = |color: &str| {
        let stops = format!("<stop stop-color='{color}'/><stop offset='1' stop-color='#fff'/>");
        format!("<linearGradient id='g'>{stops}</linearGradient>") + &shape("fill='url(#g)'")
    };
    assert!(sheet(":root{--a:#4c99ff}", &fading("var(--a)")) == painted(&fading("#4c99ff")));
    assert!(sheet(":root{--a:var(--b);--b:var(--a)}", &shape("fill='var(--a)'")) == painted(&shape("")));
}

#[test]
fn the_root_has_the_rules_for_the_root() {
    let shape = "<path class='a' d='M4 4H28V24Z'/>";
    let sheet = |text: &str| painted(&format!("<style>{text}</style>{shape}"));
    let green = sheet("svg{fill:green}");
    for text in [
        ":root{fill:green}svg{fill:red}",
        "svg:ROOT{fill:green}:root path:root{fill:red}",
        ":root>.a{fill:green}path{fill:red}",
        "g:root,path:root{fill:red}:root .a{fill:green}",
    ] {
        assert!(sheet(text) == green, "{text}");
    }
    let nested = |text: &str| painted(&format!("<style>{text}</style><svg>{shape}</svg>"));
    assert!(nested("svg svg:root{fill:red}svg :root path{fill:red}") == nested(""));
}
