use super::support::{SRGB, check, color, colors, colors_in, filter, filter_in};

#[test]
fn filters_move_fill_and_join_pictures() {
    let red = r#"<rect x="1" y="1" width="2" height="2" fill="red" filter="url(#f)"/>"#;
    check(format!("{}{red}", filter(r#"<feOffset dx="1" dy="1"/>"#)), ["......", "......", "..RR..", "......"]);
    check(format!("{}{red}", filter_in(r#"<feOffset dx="1"/>"#, "")), ["......", "..RR..", "..RR..", "......"]);
    check(
        format!("{}{red}", filter_in(r#"<feOffset dx="1"/>"#, r#"x="0" y="0" width="1" height="1""#)),
        ["......", "..R...", "..R...", "......"],
    );
    check(
        format!(
            "{}{red}",
            filter(
                r#"<feOffset dx="1" result="a"/><feOffset in="SourceAlpha" dx="-1"/><feMerge><feMergeNode in="a"/><feMergeNode/></feMerge>"#
            )
        ),
        ["......", "KKRR..", "KKRR..", "......"],
    );
    check(
        format!(
            "{}{red}",
            filter(
                r#"<feFlood flood-color="blue" x="2" y="0" width="2" height="2" result="b"/><feComposite in="SourceGraphic" in2="b"/>"#
            )
        ),
        ["..BB..", ".RRB..", ".RR...", "......"],
    );
    for (name, rows) in [
        ("in", ["......", "..R...", "......", "......"]),
        ("out", ["......", ".R....", ".RR...", "......"]),
        ("atop", ["..BB..", "..RB..", "......", "......"]),
        ("xor", ["..BB..", ".R.B..", ".RR...", "......"]),
        ("lighter", ["..BB..", ".R<ff00ffff>B..", ".RR...", "......"]),
    ] {
        check(
            format!(
                "{}{red}",
                filter(format!(
                    r#"<feFlood flood-color="blue" x="2" y="0" width="2" height="2" result="b"/><feComposite in="SourceGraphic" in2="b" operator="{name}"/>"#
                ))
            ),
            rows,
        );
    }
    check(
        format!(
            "{}{red}",
            filter(
                r#"<feOffset dx="1" result="a"/><feComposite in="SourceGraphic" in2="a" operator="arithmetic" k2="1" k3="-1"/>"#
            )
        ),
        ["......", ".R....", ".R....", "......"],
    );
    check(
        format!("{}{red}", filter(r#"<feMorphology operator="dilate" radius="1 0"/>"#)),
        ["......", "RRRR..", "RRRR..", "......"],
    );
    check(
        format!(
            r#"{}<rect width="4" height="3" fill="red" filter="url(#f)"/>"#,
            filter(r#"<feMorphology radius="1"/>"#)
        ),
        ["......", ".RR...", "......", "......"],
    );
    check(
        format!(
            "{}{red}",
            filter(
                r#"<feFlood flood-color="red" width="1" height="1" x="0" y="0" result="a"/><feOffset x="0" y="0" width="2" height="2"/><feTile/>"#
            )
        ),
        ["R.R.R.", "......", "R.R.R.", "......"],
    );
    check(
        format!(
            r#"{}<rect x="1" y="1" width="3" height="2" fill="red" filter="url(#f)"/>"#,
            filter_in(r#"<feOffset dx="-1"/>"#, r#"x="2" y="1" width="1" height="2" filterUnits="userSpaceOnUse""#)
        ),
        ["......", "..R...", "..R...", "......"],
    );
    check(format!("{}{red}", filter(r#"<feOffset dx="1px" dy="50%"/>"#)), ["......", ".RR...", ".RR...", "......"]);
    check(
        format!(
            r#"{}<path d="M0 0H2V2" fill="none" filter="url(#f)"/>"#,
            filter(r#"<feFlood flood-color="blue" x="1" y="1" width="2" height="2"/>"#)
        ),
        ["......", ".BB...", ".BB...", "......"],
    );
    for (steps, rows) in [
        (r#"<feOffset dx=".5"/>"#, ["......", ".rRr..", ".rRr..", "......"]),
        (r#"<feOffset dx="1"/><feBogus/><feOffset in="bogus" dy="1"/>"#, ["......", "......", "..RR..", "......"]),
        (
            r#"<feFlood flood-opacity=".5" result="b"/><feComposite in="SourceGraphic" in2="b" operator="in"/>"#,
            ["......", ".rr...", ".rr...", "......"],
        ),
        (
            r#"<feComposite in2="SourceGraphic" operator="arithmetic" k1="1"/>"#,
            ["......", ".RR...", ".RR...", "......"],
        ),
        (
            r#"<feComposite in2="SourceAlpha" operator="arithmetic" k2="1" k3="-.5"/>"#,
            ["......", ".rr...", ".rr...", "......"],
        ),
        (
            r#"<feComposite in2="SourceGraphic" operator="arithmetic" k4="1" x="0" y="0" width="3" height="1"/>"#,
            ["WWW...", "......", "......", "......"],
        ),
        (
            r#"<feFlood flood-color="red" x="3" y="0" width="1" height="1"/><feOffset x="3" y="0" width="3" height="2"/><feTile/>"#,
            [".R.R..", "......", ".R.R..", "......"],
        ),
        (
            r#"<feFlood flood-color="red" x="0" y="0" width="1" height="1" result="a"/><feFlood flood-color="blue" x="2" y="0" width="1" height="1" result="b"/><feMerge><feMergeNode in="a"/><feMergeNode in="b"/></feMerge>"#,
            ["R.B...", "......", "......", "......"],
        ),
        (
            r#"<feFlood flood-color="red" result="a"/><feMerge x="0" y="0" width="1" height="1"><feMergeNode/><feMergeNode in="a"/></feMerge>"#,
            ["R.....", "......", "......", "......"],
        ),
        (
            r#"<feDropShadow x="3" y="0" width="2" height="3" dx="2" dy="0" stdDeviation="0" flood-color="blue"/>"#,
            ["......", "...BB.", "...BB.", "......"],
        ),
        (
            r#"<feFlood flood-color="red" x="1.5" y="0" width="0" height="4"/>"#,
            ["......", "......", "......", "......"],
        ),
    ] {
        check(format!("{}{red}", filter(steps)), rows)
    }
    check(
        format!(
            r#"{}<rect x="-1" width="2" height="1" fill="red" filter="url(#f)"/>"#,
            filter(r#"<feOffset dx=".5"/>"#.repeat(4))
        ),
        ["<50000050><9f00009f><9f00009f><50000050><10000010>.", "......", "......", "......"],
    );
    check(
        format!(
            r#"{}<g transform="scale(2)"><rect x="1" width="1" height="1" fill="red" filter="url(#f)"/></g>"#,
            filter(r#"<feMorphology operator="dilate" radius="1 0"/>"#)
        ),
        ["RRRRRR", "RRRRRR", "......", "......"],
    );
    check(
        format!(
            "{}{red}",
            filter_in(
                r#"<feDropShadow dx=".5" dy=".5" stdDeviation="0" flood-color="blue"/>"#,
                r#"primitiveUnits="objectBoundingBox" width="2" height="2""#
            )
        ),
        ["......", ".RR...", ".RRB..", "..BB.."],
    );
    check(
        format!("{}{}", filter(r#"<feOffset dx="1"/>"#), red.replace("fill", r#"opacity=".5" fill"#)),
        ["......", "..rr..", "..rr..", "......"],
    );
    check(
        format!(
            r#"{}<rect x="2" y="1" width="2" height="2" filter="url(#f)"/>"#,
            filter_in(r#"<feFlood flood-color="red"/>"#, "")
        ),
        [".RRRR."; 4],
    );
    check(
        format!(
            "{}{red}",
            filter_in(
                r#"<feFlood flood-color="red" x="-9" y="0" width="99" height="1"/>"#,
                r#"x="1.9995" y="0" width="1.001" height="4" filterUnits="userSpaceOnUse""#
            )
        ),
        ["..R...", "......", "......", "......"],
    );
    check(
        format!(
            r#"{}<g filter="url(#f)"><rect x="2" width="1" height="3" fill="red" fill-opacity=".5"/><rect x="3" width="1" height="3" fill="red"/></g>"#,
            filter(r#"<feMorphology operator="dilate" radius=".6 0"/>"#)
        ),
        [".rRRR.", ".rRRR.", ".rRRR.", "......"],
    );
    check(
        format!(
            r#"{}<rect x="1" width="2" height="4" fill="red" filter="url(#f)"/>"#,
            filter_in(
                r#"<feOffset dx=".5" dy=".25"/>"#,
                r#"primitiveUnits="objectBoundingBox" x="-1" y="-1" width="3" height="3""#
            )
        ),
        ["......", "..RR..", "..RR..", "..RR.."],
    );
}

#[test]
fn a_shadow_of_a_drawing_program_has_exact_pixels() {
    let shadow = r#"<feFlood flood-opacity="0" result="BackgroundImageFix"/><feColorMatrix in="SourceAlpha" values="0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 127 0" result="hardAlpha"/><feOffset dx="1" dy="1"/><feComposite in2="hardAlpha" operator="out"/><feColorMatrix values="0 0 0 0 0 0 0 0 0 0 0 0 0 0 1 0 0 0 0.5 0"/><feBlend in2="BackgroundImageFix" result="drop"/><feBlend in="SourceGraphic" in2="drop" result="shape"/>"#;
    check(
        format!(r#"{}<g filter="url(#f)"><rect x="1" width="2" height="2" fill="red"/></g>"#, filter(shadow)),
        [".RR...", ".RRb..", "..bb..", "......"],
    );
    let inner = r#"<feColorMatrix in="SourceAlpha" values="0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 127 0" result="hardAlpha"/><feOffset dy="1"/><feComposite in2="hardAlpha" operator="arithmetic" k2="-1" k3="1"/><feColorMatrix values="0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 1 0"/><feBlend in2="shape"/>"#;
    check(
        format!(
            r#"{}<g filter="url(#f)"><rect x="1" width="2" height="2" fill="red"/></g>"#,
            filter(format!("{shadow}{inner}"))
        ),
        [".KK...", ".RRb..", "..bb..", "......"],
    );
    check(
        format!(
            r#"{}<rect x="1" width="2" height="2" fill="red" filter="url(#f)"/>"#,
            filter(r#"<feDropShadow dx="1" dy="1" stdDeviation="0" flood-color="blue" flood-opacity=".5"/>"#)
        ),
        [".RR...", ".RRb..", "..bb..", "......"],
    );
    check(
        r#"<rect x="1" width="2" height="2" fill="red" style="filter: drop-shadow(1px 1px rgba(0, 0, 255, .5))"/>"#,
        [".RR...", ".RRb..", "..bb..", "......"],
    );
    check(
        r#"<rect x="-3" width="2" height="2" fill="red" filter="drop-shadow(blue 5px 1px 0)"/>"#,
        ["......", "..BB..", "..BB..", "......"],
    );
    check(
        r#"<g transform="rotate(90)"><rect x="1" y="-3" width="1" height="2" fill="red" filter="drop-shadow(1px 1px blue)"/></g>"#,
        ["......", ".RR...", "BB....", "......"],
    );
    check(
        r#"<g transform="scale(-1 1)"><rect x="-3" y="1" width="1" height="1" fill="red" filter="drop-shadow(1px 1px blue)"/></g>"#,
        ["......", "..R...", ".B....", "......"],
    );
    for shadow in ["2px 1px 0", "currentcolor 2px 1px"] {
        check(
            format!(r#"<rect width="2" height="2" color="lime" fill="red" filter="drop-shadow({shadow})"/>"#),
            ["RR....", "RRGG..", "..GG..", "......"],
        )
    }
    for shadow in ["1px", "1px 1px bogus", "1px 1px 0 0", "red 1px 1px blue", "1px red 1px", ""] {
        check(
            format!(r#"<rect width="2" height="2" fill="red" filter="drop-shadow({shadow})"/>"#),
            ["RR....", "RR....", "......", "......"],
        )
    }
    let window = r#" width="2" height="2" viewBox="0 0 1 1"><rect width="3" height="1" fill="red"/>"#;
    check(
        format!(r#"<svg filter="drop-shadow(.5px .5px blue)"{window}</svg>"#),
        ["RR....", "RRB...", ".BB...", "......"],
    );
    check(
        format!(
            r##"{}<symbol id="s" filter="url(#f)"{window}</symbol><use href="#s"/>"##,
            filter(r#"<feOffset dx="1" dy=".5"/>"#)
        ),
        ["......", "..RR..", "..RR..", "......"],
    );
    let half = format!(
        r##"{}<mask id="m"><rect width="2" height="4" fill="#fff"/></mask><g filter="url(#f)" opacity=".5" mask="url(#m)"><rect width="4" height="2" fill="red"/><rect width="4" height="2" fill="blue"/></g>"##,
        filter("<feOffset/>")
    );
    check(half, ["bb....", "bb....", "......", "......"]);
}

#[test]
fn a_filter_that_changes_nothing_leaves_the_picture() {
    let same = filter_in("<feOffset/>", r#"x="-99" y="-99" width="200" height="200" filterUnits="userSpaceOnUse""#);
    let marker = r#"<marker id="m" markerWidth="1" markerHeight="1" markerUnits="userSpaceOnUse" filter="drop-shadow(4px 1px lime)"><rect width="9" height="9" fill="red"/></marker>"#;
    for shape in [
        r#"<path d="M1 2h4" stroke="red" stroke-width="4"/>"#,
        r#"<path d="M0 3L3 2.5L0 2" fill="none" stroke="red" stroke-miterlimit="9"/>"#,
        r#"<path d="M-6 3L1 2.5L-6 2" fill="none" stroke="red" stroke-miterlimit="20"/>"#,
        r#"<g transform="scale(8)"><path d="M0 .5h1" stroke="red" stroke-linejoin="round"/></g>"#,
        r#"<text x="4" y="1" font-size="2" fill="red" rotate="180">a</text>"#,
        r#"<text x="-5" y="2" font-size="1" fill="red" stroke="red" stroke-width="12">a</text>"#,
        r#"<rect width="1" height="1" fill="red" filter="drop-shadow(4px 1px blue)"/>"#,
        &format!(r#"{marker}<path d="M0 1h1" marker-end="url(#m)"/>"#),
    ] {
        assert_eq!(colors(format!(r#"{same}<g filter="url(#f)">{shape}</g>"#)), colors(shape), "{shape}");
    }
}

#[test]
fn an_effect_outside_of_the_picture_reaches_it() {
    let region = r#"x="-6" y="-4" width="18" height="12" filterUnits="userSpaceOnUse""#;
    let shape = r#"<rect x="-5" y="-3" width="3" height="2" fill="red" filter="url(#f)"/>"#;
    for body in [
        r#"<rect x="-3" width="3" height="4" fill="red" filter="blur(1px)"/>"#.to_string(),
        format!("{}{shape}", filter_in(r#"<feMorphology operator="dilate" radius="3"/>"#, region)),
        format!("{}{shape}", filter_in(r#"<feOffset x="-5" y="-3" width="4" height="3"/><feTile/>"#, region)),
    ] {
        let picture = colors(&body);
        let large = colors_in(&body, r#"viewBox="-6 -4 18 12""#);
        assert_eq!(picture, large[4..8].iter().map(|row| row[6..12].to_vec()).collect::<Vec<_>>(), "{body}");
        assert_ne!(picture[0][0], "00000000", "{body}");
    }
}

#[test]
fn short_forms_and_standard_values() {
    let picture = |steps: &str| {
        colors(format!(
            r#"<filter id="f" x="-9" y="-9" width="99" height="99" filterUnits="userSpaceOnUse">{steps}</filter><rect width="2" height="2" fill="red" fill-opacity=".5" filter="url(#f)"/>"#
        ))
    };
    assert_eq!(
        picture("<feDropShadow/>"),
        picture(
            r#"<feGaussianBlur in="SourceAlpha" stdDeviation="2"/><feOffset dx="2" dy="2" result="o"/><feFlood/><feComposite in2="o" operator="in"/><feMerge><feMergeNode/><feMergeNode in="SourceGraphic"/></feMerge>"#
        )
    );
    for (short, steps) in [
        ("BLUR(1px)", r#"<feGaussianBlur stdDeviation="1" color-interpolation-filters="sRGB"/>"#),
        (
            "drop-shadow(1px 0 1px blue)",
            r#"<feDropShadow dx="1" dy="0" stdDeviation="1" flood-color="blue" color-interpolation-filters="sRGB"/>"#,
        ),
    ] {
        assert_eq!(
            colors(format!(r#"<rect width="2" height="2" fill="red" fill-opacity=".5" filter="{short}"/>"#)),
            picture(steps),
            "{short}"
        );
        assert_eq!(
            colors(format!(
                r#"<g transform="scale(2)"><rect width="1" height="1" fill="red" fill-opacity=".5" filter="{}"/></g>"#,
                short.replace("1px", ".5px")
            )),
            picture(steps),
            "{short}"
        );
    }
    let halves = r##"<g filter="url(#f)"><rect x="-9" y="-9" width="99" height="99"/><rect x="3" y="-9" width="99" height="99" fill="#fff"/></g>"##;
    assert_eq!(colors(format!(r#"<filter id="f" x="-9" y="-9" width="99" height="99" filterUnits="userSpaceOnUse"><feGaussianBlur stdDeviation="1"/></filter>{halves}"#))[0].iter().map(|color| &color[..2]).collect::<Vec<_>>(), ["0e", "44", "95", "da", "f8", "ff"]);
    check(
        r#"<g transform="rotate(90) scale(2)"><rect y="-2" width="1" height="1" fill="red" filter="drop-shadow(1px 1px blue)"/></g>"#,
        ["..RR..", "..RR..", "BB....", "BB...."],
    );
}

#[test]
fn blur_has_exact_levels() {
    let levels_of = |size: &str| -> Vec<u8> {
        let steps = format!(
            r#"<filter id="f" x="0" y="0" width="15" height="5" filterUnits="userSpaceOnUse" {SRGB}><feGaussianBlur stdDeviation="{size}"/></filter>"#
        );
        let body = format!(r#"{steps}<rect x="7" width="1" height="5" filter="url(#f)"/>"#);
        colors_in(body, r#"viewBox="0 0 15 5""#)[2]
            .iter()
            .map(|color| u8::from_str_radix(&color[6..], 16).unwrap())
            .collect()
    };
    assert_eq!(levels_of("0 0"), [0, 0, 0, 0, 0, 0, 0, 255, 0, 0, 0, 0, 0, 0, 0]);
    assert_eq!(levels_of("1 0"), [0, 0, 0, 0, 1, 14, 62, 102, 62, 14, 1, 0, 0, 0, 0]);
    assert_eq!(levels_of("2 0"), [0, 0, 3, 10, 19, 32, 41, 45, 41, 32, 19, 10, 3, 0, 0]);
    assert_eq!(
        levels_of("0 1").iter().map(|level| *level > 0).collect::<Vec<_>>(),
        (0..15).map(|place| place == 7).collect::<Vec<_>>()
    );
    assert_eq!(levels_of("-1"), levels_of("0"));
    assert_eq!(levels_of("1000000"), [0; 15]);
}

#[test]
fn colors_of_a_filter_follow_their_space() {
    let result_of = |steps: &str, fill: &str, space: &str| {
        color(format!(
            r#"<filter id="f" x="0" y="0" width="1" height="1" color-interpolation-filters="{space}">{steps}</filter><rect width="1" height="1" fill="{fill}" filter="url(#f)"/>"#
        ))
    };
    let result_in = |steps: &str, fill: &str| result_of(steps, fill, "sRGB");
    let result = |steps: &str| result_in(steps, "#4080c0");
    assert_eq!(result(r#"<feColorMatrix values="0 1 0 0 0 0 0 1 0 0 1 0 0 0 0 0 0 0 1 0"/>"#), "80c040ff");
    assert_eq!(result(r#"<feColorMatrix values="1 2 3"/>"#), "4080c0ff");
    assert_eq!(result(r#"<feColorMatrix type="saturate" values="0"/>"#), "777777ff");
    assert_eq!(result(r#"<feColorMatrix type="saturate"/>"#), "4080c0ff");
    assert_eq!(result(r#"<feColorMatrix type="hueRotate" values="90"/>"#), "c05caeff");
    assert_eq!(
        result_in(r#"<feColorMatrix values="0 1 0 0 0 0 0 1 0 0 1 0 0 0 0 0 0 0 1 0"/>"#, "#4080c080"),
        "40602080"
    );
    assert_eq!(result(r#"<feColorMatrix values="1 0 0 0 0 0 1 0 0 0 0 0 1 0 0 0 0 0 127 0"/>"#), "4080c0ff");
    assert_eq!(result(r#"<feColorMatrix type="luminanceToAlpha"/>"#), "00000077");
    assert_eq!(
        result(
            r#"<feComponentTransfer><feFuncR type="table" tableValues="1 0"/><feFuncG type="discrete" tableValues="0 1"/><feFuncB type="linear" slope=".5" intercept=".25"/></feComponentTransfer>"#
        ),
        "bfffa0ff"
    );
    assert_eq!(
        result_in(
            r#"<feComponentTransfer><feFuncR type="gamma" exponent="2"/><feFuncA type="linear" slope="0" intercept="1"/></feComponentTransfer>"#,
            "#80808080"
        ),
        "408080ff"
    );
    assert_eq!(
        result(
            r#"<feComponentTransfer><feFuncR type="linear" slope="0"/><feFuncR type="gamma" amplitude=".5" exponent="2" offset=".25"/></feComponentTransfer>"#
        ),
        "4880c0ff"
    );
    let mix = r##"<feFlood flood-color="#fff" flood-opacity=".5"/><feComposite in2="SourceGraphic"/>"##;
    assert_eq!(result_in(mix, "#000"), "808080ff");
    for space in ["linearRGB", "auto", "bogus"] {
        assert_eq!(result_of(mix, "#000", space), "bcbcbcff", "{space}")
    }
    assert_eq!(
        color(format!(
            r#"<g color-interpolation-filters="sRGB"><filter id="f">{mix}</filter></g><rect width="1" height="1" filter="url(#f)"/>"#
        )),
        "808080ff"
    );
    for (steps, expected) in [(r##"<feFlood flood-color="#4080c0"/>"##, "4080c0ff"), ("<feOffset/>", "20406080")] {
        assert_eq!(result_of(steps, "#4080c080", "linearRGB"), expected, "{steps}")
    }
    for (mode, expected) in [
        ("normal", "ff8000ff"),
        ("multiply", "404000ff"),
        ("screen", "ffc0c0ff"),
        ("darken", "408000ff"),
        ("lighten", "ff80c0ff"),
        ("overlay", "808081ff"),
        ("difference", "bf00c0ff"),
        ("exclusion", "bf7fc0ff"),
        ("color-dodge", "ffffc0ff"),
        ("color-burn", "400200ff"),
        ("soft-light", "808091ff"),
        ("bogus", "ff8000ff"),
        ("hue", "a86828ff"),
        ("saturation", "158affff"),
        ("color", "c26200ff"),
        ("luminosity", "64a4e4ff"),
    ] {
        assert_eq!(
            result(&format!(r##"<feFlood flood-color="#ff8000"/><feBlend in2="SourceGraphic" mode="{mode}"/>"##)),
            expected,
            "{mode}"
        );
    }
    for (mode, expected) in [
        ("hard-light", "ff9100ff"),
        ("soft-light", "003cffff"),
        ("color-dodge", "0082ffff"),
        ("color-burn", "0000ffff"),
        ("Multiply", "001800ff"),
    ] {
        assert_eq!(
            result_in(
                &format!(r##"<feFlood flood-color="#ffc000"/><feBlend in2="SourceGraphic" mode="{mode}"/>"##),
                "#0020ff"
            ),
            expected,
            "{mode}"
        );
    }
    assert_eq!(result(r##"<feFlood flood-color="#808080"/><feBlend in2="SourceGraphic" mode="hue"/>"##), "747474ff");
    assert_eq!(
        result(
            r#"<feFlood flood-opacity="0" result="a"/><feFlood flood-color="red"/><feBlend in2="a" mode="multiply"/>"#
        ),
        "ff0000ff"
    );
    assert_eq!(result(r#"<feFlood flood-opacity="0"/><feBlend in2="SourceGraphic" mode="multiply"/>"#), "4080c0ff");
    for step in [
        r#"<feColorMatrix values="0 0 0 0 0 0 0 0 0 0 0 0 1 0 0 0 0 0 0 1"/>"#,
        r#"<feComponentTransfer><feFuncA type="linear" intercept="1"/></feComponentTransfer>"#,
    ] {
        check(
            format!(
                r#"{}<rect x="1" width="1" height="1" fill="blue" filter="url(#f)"/>"#,
                filter_in(step, r#"x="0" y="0" width="3" height="2" filterUnits="userSpaceOnUse""#)
            ),
            ["KBK...", "KKK...", "......", "......"],
        );
    }
    for (function, expected) in [
        ("brightness(50%)", "204060ff"),
        ("contrast(0)", "808080ff"),
        ("invert(2)", "bf7f3fff"),
        ("opacity(.5)", "20406080"),
        ("grayscale(300%)", "777777ff"),
        ("saturate(2)", "0989ffff"),
        ("hue-rotate(90deg)", "c05caeff"),
        ("hue-rotate(100grad)", "c05caeff"),
        ("hue-rotate(1.5707963rad)", "c05caeff"),
        ("hue-rotate(.25turn)", "c05caeff"),
        ("sepia(0)", "4080c0ff"),
        ("sepia(2)", "a08e6fff"),
        ("invert(1) brightness(50%)", "604020ff"),
        ("none", "4080c0ff"),
        ("blur(3)", "4080c0ff"),
        ("blur(1px 1px)", "4080c0ff"),
        ("bogus(1)", "4080c0ff"),
        ("url(#none) invert(1)", "bf7f3fff"),
    ] {
        assert_eq!(
            color(format!(r##"<rect width="1" height="1" fill="#4080c0" filter="{function}"/>"##)),
            expected,
            "{function}"
        );
    }
}

#[test]
fn filters_that_are_not_drawn_leave_the_shape() {
    let red = ["RR...."; 4];
    let shape = r#"<rect width="2" height="4" fill="red" filter="url(#f)"/>"#;
    let none = ["......"; 4];
    check(shape, red);
    check(
        format!(
            "{}{shape}",
            filter(r#"<feTurbulence baseFrequency=".1"/><feComposite in2="SourceGraphic" operator="in"/>"#)
        ),
        red,
    );
    check(
        format!(
            "{}{shape}",
            filter_in(r#"<feBogus/><feOffset in="BackgroundImage" dx="1"/>"#, r#"x="0" y="0" width="2" height="1""#)
        ),
        [".RR..."; 4],
    );
    check(format!("{}{shape}", filter("")), none);
    check(format!("{}{shape}", filter_in("<feOffset/>", r#"width="0""#)), none);
    check(
        format!(
            r#"{}<g filter="url(#f)"/>"#,
            filter_in(
                r#"<feFlood flood-color="red"/>"#,
                r#"x="0" y="0" width="2" height="4" filterUnits="userSpaceOnUse""#
            )
        ),
        red,
    );
    check(
        r#"<clipPath id="c"><rect width="2" height="4" filter="opacity(0)"/></clipPath><rect width="6" height="4" fill="red" clip-path="url(#c)"/>"#,
        red,
    );
}

#[test]
fn text_has_filters() {
    let text = |body: &str, attributes: &str| format!(r#"<text font-size="1" fill="red" {attributes}>{body}</text>"#);
    let moved = filter(r#"<feOffset dx="1" dy="1"/>"#);
    let none = "......";
    check(format!("{moved}{}", text("a b", r#"x="1" y="2" filter="url(#f)""#)), [none, none, "..R.R.", none]);
    check(
        format!(
            r#"{moved}<g filter="url(#f)"><rect width="1" height="1" fill="blue"/>{}</g>"#,
            text("a", r#"x="2" y="1""#)
        ),
        [none, ".B.R..", none, none],
    );
    check(
        format!(
            "{}{}",
            filter_in(r#"<feOffset dx="1"/>"#, r#"x="0" y="0" width="1" height="1""#),
            text("ab", r#"x="1" y="2" filter="url(#f)""#)
        ),
        [none, "..R...", none, none],
    );
    check(text("a b", r#"y="1" filter="drop-shadow(1px 1px blue)""#), ["R.R...", ".B.B..", none, none]);
    check(text("a", r#"x="-3" y="1" filter="drop-shadow(5px 1px blue)""#), [none, "..B...", none, none]);
    check(text("\u{1EBF}", r#"x="1" y="3" filter="drop-shadow(1px 1px blue)""#), [none, ".R....", ".RB...", "..B..."]);
    check(
        text("a", r#"x="3" y="2" rotate="180" filter="drop-shadow(-1px 1px blue)""#),
        [none, none, "..R...", ".B...."],
    );
    check(
        text("a", r#"x="1" y="3" stroke="red" stroke-width="2" filter="drop-shadow(2px 0 blue)""#),
        [none, "RRRBB.", "RRRBB.", "RRRBB."],
    );
    check(
        format!(
            r#"<g filter="drop-shadow(0 2px lime)">{}</g>"#,
            text("a", r#"y="1" filter="drop-shadow(1px 0 blue)""#)
        ),
        ["RB....", none, "GG....", none],
    );
    check(
        format!(
            r##"<defs>{}</defs><use href="#t" x="1" filter="drop-shadow(1px 1px blue)"/>"##,
            text("a", r#"id="t" y="1""#)
        ),
        [".R....", "..B...", none, none],
    );
    check(
        format!(r#"<g transform="rotate(90)">{}</g>"#, text("a", r#"x="1" y="-1" filter="drop-shadow(1px 1px blue)""#)),
        [none, ".R....", "B.....", none],
    );
    check(
        format!(
            "{}{}{}",
            filter(r#"<feFlood flood-color="red"/>"#),
            text("", r#"filter="url(#f)""#),
            text("\u{5D0}", r#"y="1" filter="url(#f)""#)
        ),
        [none; 4],
    );
}

#[test]
fn markers_have_filters() {
    let red = r#"<rect width="9" height="9" fill="red"/>"#;
    let marker_in = |body: &str, attributes: &str| {
        format!(
            r#"<marker id="m" markerWidth="2" markerHeight="1" markerUnits="userSpaceOnUse" {attributes}>{body}</marker>"#
        )
    };
    let marker = |body: &str| marker_in(body, "");
    let none = "......";
    let shadow = r#"<path d="M1 1h1" marker-end="url(#m)" filter="drop-shadow(1px 1px blue)"/>"#;
    check(
        format!(
            r#"{}{}<g filter="url(#f)"><path d="M0 0h2" marker-end="url(#m)"/></g>"#,
            marker(red),
            filter(r#"<feOffset dx="1" dy="1"/>"#)
        ),
        [none, "...RR.", none, none],
    );
    check(format!("{}{shadow}", marker(red)), [none, "..RR..", "...BB.", none]);
    check(
        format!("{}{shadow}", marker_in(r#"<rect x="1" width="2" height="1" fill="red"/>"#, r#"overflow="visible""#)),
        [none, "...RR.", "....BB", none],
    );
    check(
        format!("{}{shadow}", marker(r#"<rect width="1" height="1" fill="red" filter="drop-shadow(1px 0 lime)"/>"#)),
        [none, "..RG..", "...BB.", none],
    );
    check(
        format!(
            r#"{}<path d="M3 1h1" marker-start="url(#m)" filter="drop-shadow(1px 1px blue)"/>"#,
            marker_in(r#"<text y="1" font-size="1" fill="red">a</text>"#, r#"orient="90""#)
        ),
        [none, "..R...", "...B..", none],
    );
}
