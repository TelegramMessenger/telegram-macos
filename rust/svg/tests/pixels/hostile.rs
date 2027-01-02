use super::support::{NoFonts, chain, check, file, file_in, filter_in, render, size};
use std::time::{Duration, Instant};
use telegram_svg::color::Limits;

const SMALL: &str = r#"<rect width="6" height="4" fill="red"/>"#;
const RED: [&str; 4] = ["RRRRRR"; 4];

fn many(count: usize, attributes: &str) -> String {
    format!(r#"<path {attributes} d="M0 0h1v1"/>"#).repeat(count)
}

fn refuse(body: &str) {
    let limits = Limits { work: 1 << 18, ..Limits::PICTURE };
    assert!(render(file(body), &NoFonts, None, 1.0, limits).is_none(), "{body:.120}");
}

#[test]
fn nothing_outside_of_the_file_is_loaded() {
    let picture = std::env::temp_dir().join(format!("outside-{}.svg", std::process::id()));
    std::fs::write(&picture, file(r#"<rect id="r" width="6" height="4" fill="red"/>"#)).expect("a file");
    let link = format!("file://{}", picture.display());
    let outside = format!(
        r#"<style>@import url({link}); rect {{ fill: url({link}#r) }}</style><image href="{link}" width="6" height="4"/><use href="{link}#r"/><use href="{link}"/><rect width="6" height="4"/>"#
    );
    let cut = format!(r#"<rect width="6" height="4" fill="lime" clip-path="url({link}#r)" mask="url({link}#r)"/>"#);
    check(outside, ["......"; 4]);
    check(cut, ["GGGGGG"; 4]);
    std::fs::remove_file(picture).expect("the file");
}

#[test]
fn damaged_files_have_no_picture() {
    let body = r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1 1">"#;
    for text in [
        "",
        " ",
        "<svg",
        "<svg>",
        "text",
        "<html/>",
        "<svg/>",
        body,
        &format!("{body}<g></svg>"),
        &format!("{body}</svg><svg/>"),
        &format!(r#"{body}<path d="M0 0></svg>"#),
        r#"<svg width="0" height="5"/>"#,
        r#"<svg viewBox="0 0 0 0"/>"#,
        r#"<svg viewBox="0 0 -1 5"><g/></svg>"#,
        r#"<svg width="-5" height="nan"/>"#,
    ] {
        assert_eq!(size(text, &NoFonts, None), None, "{text}");
    }
    assert_eq!(size([0xFF, 0xFE, 0x3C, 0], &NoFonts, None), None);
    assert_eq!(size(" ".repeat(1 << 23) + &file(""), &NoFonts, None), None);
    let wide = file_in("", r#"width="100000" height="100000""#);
    assert!(render(wide, &NoFonts, None, 1.0, Limits::PICTURE).is_none());
    for scale in [0.0, -1.0, f64::NAN, f64::INFINITY] {
        assert!(render(file(""), &NoFonts, None, scale, Limits::PICTURE).is_none(), "{scale}");
    }
}

#[test]
fn deep_and_repeated_elements_are_refused() {
    let links = chain(100, |index| format!(r##"<g id="a{}"><use href="#a{index}"/></g>"##, index + 1));
    let doubled =
        chain(40, |index| format!(r##"<g id="a{}"><use href="#a{index}"/><use href="#a{index}"/></g>"##, index + 1));
    let clips = r##"<g clip-path="url(#a)"><use href="#b"/></g>"##.repeat(10);
    for body in [
        format!("{}{SMALL}{}", "<g>".repeat(200), "</g>".repeat(200)),
        "<g>".repeat(5000),
        "<g/>".repeat(1 << 17),
        format!(r##"{links}<use href="#a100"/><g id="a0"/>"##),
        format!(r#"{doubled}<path id="a0" d="M0 0h1v1"/>"#),
        r#"<path d="M0 0h6" stroke="red" stroke-dasharray="1e-20"/>"#.to_string(),
        r#"<path d="M0 0h6" stroke="red" stroke-dasharray="0 0 0 0 1e-30 0"/>"#.to_string(),
        format!(r#"<path d="M0 0{}"/>"#, "l5 4-5-4".repeat(20_000)),
        format!(
            r#"<clipPath id="a" clipPathUnits="objectBoundingBox"/><defs><path id="b" fill="none" d="M0 0{}"/></defs>{clips}"#,
            "h1".repeat(5000)
        ),
    ] {
        refuse(&body);
    }
}

#[test]
fn long_styles_and_attributes_are_refused() {
    let attributes = chain(2000, |index| format!(r#" a{index}="""#));
    let rules = chain(3000, |index| format!(".a{index}{{fill:red}}"));
    let names = chain(3000, |index| format!(" a{index}"));
    let classes: Vec<_> = (100..200).map(|index| "a".repeat(1000) + &index.to_string()).collect();
    let reversed: Vec<_> = classes.iter().rev().map(String::as_str).collect();
    for body in [
        format!("<style>{}b{{fill:red}}</style>", "a,".repeat(40_000)),
        format!("<style>{rules}</style>{}", format!(r#"<path class="{names}"/>"#).repeat(20)),
        format!(
            r##"<linearGradient id="a" href="#b"{attributes}/><linearGradient id="b"><stop/><stop offset="1"/></linearGradient>{}"##,
            many(200, r#"fill="url(#a)""#)
        ),
        format!(r#"<g fill="url(#{}) red">{}</g>"#, "a".repeat(20_000), many(200, "")),
        format!("<style>*{{{}}}</style>{}", ":;".repeat(2000), many(200, "")),
        format!("<style>*{{{}}}</style>{}", "a:b;".repeat(1000), many(200, "")),
        format!(r#"<defs><g id="a"{attributes}/></defs>{}"#, r##"<use href="#a"/>"##.repeat(100)),
        format!("<style>.b{{fill:red}}</style>{}", many(20, &format!(r#"class="{}""#, "a ".repeat(5000)))),
        format!(
            "<style>.{}{{fill:red}}</style>{}",
            classes.join("."),
            many(2, &format!(r#"class="{}""#, reversed.join(" ")))
        ),
    ] {
        refuse(&body);
    }
}

#[test]
fn many_uses_of_a_long_element_take_little_time() {
    let attributes = chain(60_000, |index| format!(r#" a{index}="""#));
    let uses = r##"<use href="#a"/>"##.repeat(10_000);
    let start = Instant::now();
    check(format!(r#"<defs><switch id="a"><path{attributes} systemLanguage="a"/></switch></defs>{uses}{SMALL}"#), RED);
    assert!(start.elapsed() < Duration::from_secs(20));
}

#[test]
fn deep_layers_are_drawn_until_they_are_too_large() {
    let layers = format!("{}{SMALL}{SMALL}{}", r#"<g opacity=".9">"#.repeat(60), format!("{SMALL}</g>").repeat(60));
    assert!(render(file(&layers), &NoFonts, None, 1.0, Limits::PICTURE).is_some());
    assert!(render(file(&layers), &NoFonts, None, 500.0, Limits::PICTURE).is_none());
}

#[test]
fn links_in_a_circle_and_absurd_numbers_leave_the_other_shapes() {
    for body in [
        r##"<g id="a"><use href="#a"/><use href="#b"/></g><g id="b"><use href="#a"/></g>"##,
        r#"<clipPath id="a" clip-path="url(#a)"><rect width="6" height="4" clip-path="url(#a)"/></clipPath><rect width="6" height="4" clip-path="url(#a)"/>"#,
        r##"<mask id="a"><rect width="6" height="4" fill="#fff" mask="url(#a)"/></mask><rect width="6" height="4" mask="url(#a)"/>"##,
        r##"<linearGradient id="a" href="#b"/><linearGradient id="b" href="#a"/><rect width="6" height="4" fill="url(#a)"/>"##,
        r#"<path d="M-1e38-1e38L1e38 1e38H-1e38z" stroke="blue" stroke-width="1e38" transform="scale(1e30)"/><path d="M0 0a1e38 1e38 0 1 1 1 1"/><rect width="1e99" height="nan"/><circle r="-1e38"/><g transform="scale(0)"><circle r="5" stroke="red"/></g><g transform="matrix(1 1 1 1 0 0)"><rect width="6" height="4" fill="url(#a)"/></g><linearGradient id="a"><stop/><stop offset="1"/></linearGradient>"#,
        &format!(
            r#"<path fill="{}" transform="{}" d="M0 0h6v4H0z"/>"#,
            "url(#a) ".repeat(50_000),
            "scale(".repeat(50_000)
        ),
    ] {
        check(format!("{body}{SMALL}"), RED);
    }
}

#[test]
fn patterns_in_patterns_end() {
    let units = r#"width="2" height="2" patternUnits="userSpaceOnUse""#;
    let tile = r#"<rect width="2" height="2""#;
    let links = chain(25, |index| {
        let next = index + 1;
        format!(
            r#"<pattern id="p{index}" {units}>{tile} fill="url(#p{next})"/>{tile} fill="url(#p{next})"/></pattern>"#
        )
    });
    check(
        format!(
            r#"{links}<pattern id="p25" {units}>{tile} fill="red"/></pattern><rect width="6" height="4" fill="url(#p0)"/>"#
        ),
        RED,
    );
    check(
        format!(
            r#"<pattern id="p" {units}>{tile} fill="url(#q)"/></pattern><pattern id="q" {units}>{tile} fill="url(#p) red"/></pattern><rect width="6" height="4" fill="url(#p)"/>"#
        ),
        RED,
    );
}

#[test]
fn absurd_numbers_of_effects_leave_the_other_shapes() {
    let shape = r#"<rect width="6" height="4" fill="red" filter="url(#f)"/>"#;
    for size in ["1e38", "-1e38", "nan", "1e999", "99999999999999999999", "1e-45"] {
        for step in [
            format!(r#"<feGaussianBlur stdDeviation="{size}"/>"#),
            format!(r#"<feOffset dx="{size}" dy="{size}"/>"#),
            format!(r#"<feMorphology operator="dilate" radius="{size}"/>"#),
            format!(r#"<feFlood x="{size}" width="{size}"/><feTile/>"#),
            format!(r#"<feComposite in2="SourceGraphic" operator="arithmetic" k1="{size}" k4="{size}"/>"#),
            format!(r#"<feColorMatrix values="{}"/>"#, format!("{size} ").repeat(20)),
            format!(r#"<feDropShadow dx="{size}" stdDeviation="{size}"/>"#),
        ] {
            for units in [
                "",
                r#"primitiveUnits="objectBoundingBox""#,
                &format!(r#"filterUnits="userSpaceOnUse" x="{size}" width="{size}""#),
            ] {
                check(format!("{}{shape}{SMALL}", filter_in(&step, units)), RED);
            }
            let wide = filter_in(&step, r#"x="-1e30" y="-1e30" width="1e38" height="1e38""#);
            let blurred = shape.replace("url(#f)", &format!("blur({size})"));
            let limits = Limits { work: 1 << 16, ..Limits::PICTURE };
            let _ = render(file(format!("{wide}{shape}{blurred}")), &NoFonts, None, 1.0, limits);
        }
        check(
            format!(
                r#"<pattern id="p" x="{size}" width="{size}" height="{size}" patternTransform="scale({size})"><rect width="2" height="2"/></pattern><rect width="6" height="4" fill="url(#p)"/><mask id="m" x="{size}" width="{size}">{SMALL}</mask><rect width="6" height="4" mask="url(#m)"/><rect width="6" height="4" style="clip-path:circle({size} at {size} 0)" filter="drop-shadow({size} {size} red)"/>{SMALL}"#
            ),
            RED,
        );
    }
}
