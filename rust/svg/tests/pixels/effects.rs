use super::support::{NoFonts, check, colors, file, render};
use telegram_svg::color::Limits;

#[test]
fn patterns_repeat_their_tile() {
    let tile = r#"<rect width="1" height="1" fill="red"/><rect x="1" y="1" width="1" height="1" fill="blue"/>"#;
    let all = r#"<rect width="6" height="4" fill="url(#p)"/>"#;
    let checks = ["R.R.R.", ".B.B.B", "R.R.R.", ".B.B.B"];
    let pattern_in = |attributes: &str, body: &str| format!(r#"<pattern id="p" {attributes}>{body}</pattern>"#);
    let pattern = |attributes: &str| pattern_in(attributes, tile);
    let units = r#"width="2" height="2" patternUnits="userSpaceOnUse""#;
    check(format!("{}{all}", pattern(units)), checks);
    check(format!("{}{all}", pattern(&format!(r#"{units} x="1" y="-1""#))), ["B.B.B.", ".R.R.R", "B.B.B.", ".R.R.R"]);
    check(format!("{}{all}", pattern(r#"width="33.33333%" height=".5""#)), checks);
    check(
        format!(
            "{}{all}",
            pattern_in(
                r#"width="1" height="1" patternContentUnits="objectBoundingBox""#,
                r#"<rect width=".5" height=".5" fill="red"/>"#
            )
        ),
        ["RRR...", "RRR...", "......", "......"],
    );
    check(
        format!("{}{all}", pattern(&format!(r#"{units} patternTransform="scale(2 1)""#))),
        ["RR..RR", "..BB..", "RR..RR", "..BB.."],
    );
    check(
        format!(
            "{}{all}",
            pattern_in(&format!(r#"{units} viewBox="0 0 4 4""#), r#"<rect width="2" height="4" fill="red"/>"#)
        ),
        ["R.R.R."; 4],
    );
    check(
        format!("{}{all}", pattern(&format!(r#"{units} patternTransform="rotate(90)""#))),
        [".R.R.R", "B.B.B.", ".R.R.R", "B.B.B."],
    );
    check(
        format!(
            r#"<pattern id="q" {units}>{tile}</pattern>{}<path d="M0 1h6" stroke="url(#p)" stroke-width="2"/>"#,
            pattern_in(r##"href="#q" x="0""##, "")
        ),
        ["R.R.R.", ".B.B.B", "......", "......"],
    );
    check(
        format!(
            r#"<pattern id="q" {units}>{tile}</pattern>{}{all}"#,
            pattern_in(
                r#"width="3" height="4" patternUnits="userSpaceOnUse""#,
                r#"<rect width="2" height="4" fill="url(#q)"/>"#
            )
        ),
        ["R..R..", ".B..B.", "R..R..", ".B..B."],
    );
    check(
        format!(
            r#"{}<g opacity=".5"><rect width="6" height="1" fill="url(#p)"/></g><rect y="1" width="6" height="1" fill="url(#p)" fill-opacity=".5"/>"#,
            pattern(units)
        ),
        ["r.r.r.", ".b.b.b", "......", "......"],
    );
    for body in [
        pattern_in(units, ""),
        pattern(r#"width="0" height="1""#),
        pattern(r#"width="-1" height="1""#),
        pattern(&format!(r#"{units} patternTransform="matrix(1 1 1 1 0 0)""#)),
        pattern_in(r##"href="#p" width="1" height="1""##, ""),
    ] {
        check(format!("{body}{}", all.replace("url(#p)", "url(#p) blue")), ["BBBBBB"; 4])
    }
    check(
        format!(
            r#"{}<rect width="2" height="2" fill="url(#p)"/><rect x="2" width="4" height="2" fill="url(#p)"/>"#,
            pattern_in(
                &format!(r#"{units} patternContentUnits="objectBoundingBox""#),
                r#"<rect width=".5" height="1" fill="red"/>"#
            )
        ),
        ["R.RRRR", "R.RRRR", "......", "......"],
    );
    check(
        format!(
            "{}{all}",
            pattern_in(
                &format!(r#"{units} patternContentUnits="objectBoundingBox" viewBox="0 0 8 8""#),
                r#"<rect width="50%" height="8" fill="red"/>"#
            )
        ),
        ["R.R.R."; 4],
    );
    check(
        format!(
            "{}{all}",
            pattern_in(
                r#"width="3" height="2" patternUnits="userSpaceOnUse" viewBox="0 0 1 1" preserveAspectRatio="xMaxYMin""#,
                r#"<rect width="1" height="1" fill="red"/>"#
            )
        ),
        [".RR.RR"; 4],
    );
    check(
        format!(
            "{}{all}",
            pattern_in(
                r#"width="9000" height="9000" patternUnits="userSpaceOnUse" display="none""#,
                r#"<rect width="9000" height="9000" fill="red"/>"#
            )
        ),
        ["RRRRRR"; 4],
    );
    check(format!("{}{all}", pattern_in(units, r#"<rect width="2" height="2" fill="url(#p) red"/>"#)), ["RRRRRR"; 4]);
}

#[test]
fn the_region_of_a_mask_cuts_away_pixels() {
    let white = r##"<rect width="6" height="4" fill="#fff"/>"##;
    let red = r#"<rect width="6" height="4" fill="red" mask="url(#m)"/>"#;
    check(
        format!(r#"<mask id="m" maskUnits="userSpaceOnUse" x="1" y="1" width="2" height="50%">{white}</mask>{red}"#),
        ["......", ".RR...", ".RR...", "......"],
    );
    check(format!(r#"<mask id="m" x=".5" y="0" width=".5" height="1">{white}</mask>{red}"#), ["...RRR"; 4]);
    check(format!(r#"<mask id="m" width="0">{white}</mask>{red}"#), ["......"; 4]);
    check(format!(r#"<mask id="m">{white}</mask>{red}"#), ["RRRRRR"; 4]);
    check(
        format!(
            r#"<mask id="m" x="0" y="0" width="1" height="1">{white}</mask><rect x="2" y="1" width="2" height="2" fill="red" stroke="blue" stroke-width="2" mask="url(#m)"/>"#
        ),
        ["......", "..BB..", "..BB..", "......"],
    );
    let edges = [6, 9].map(|side| {
        let body = format!(
            r#"<mask id="m" maskUnits="userSpaceOnUse" x="0" y="0" width="{side}" height="{side}">{white}</mask>{red}"#
        );
        render(file(body), &NoFonts, None, 1.2, Limits::PICTURE).unwrap().0.pixels
    });
    check(r#"<svg x=".5" width="2" height="4"><rect x="-1" width="9" height="9" fill="red"/></svg>"#, ["rRr..."; 4]);
    assert_eq!(edges[0], edges[1]);
}

#[test]
fn clip_shapes_of_a_style() {
    fn check_shape<const ROWS: usize>(shape: &str, rows: [&str; ROWS]) {
        check(format!(r#"<rect width="6" height="4" fill="red" style="clip-path: {shape}"/>"#), rows);
    }
    check_shape("inset(1px)", ["......", ".RRRR.", ".RRRR.", "......"]);
    check_shape("inset(0 50% 25% 1px)", [".RR...", ".RR...", ".RR...", "......"]);
    check_shape("polygon(0 0, 50% 0, 50% 100%, 0 100%)", ["RRR..."; 4]);
    check_shape(
        "polygon(evenodd, 0 0, 6px 0, 6px 4px, 0 4px, 0 0, 1px 1px, 5px 1px, 5px 3px, 1px 3px, 1px 1px)",
        ["RRRRRR", "R....R", "R....R", "RRRRRR"],
    );
    check_shape("circle(99px at left top)", ["RRRRRR"; 4]);
    check_shape("circle(0)", ["......"; 4]);
    check_shape("ellipse(99px 99px at 1px 100%)", ["RRRRRR"; 4]);
    let sheet = r#"<rect x="2" y="1" width="4" height="2" fill="red""#;
    for (shape, path) in [
        ("circle()", r#"<circle cx="4" cy="2" r="1"/>"#),
        ("circle(farthest-side at right 1px)", r#"<circle cx="6" cy="2" r="4"/>"#),
        ("CIRCLE(50% at 1px bottom)", r#"<circle cx="3" cy="3" r="1.5811388"/>"#),
        ("circle(1px at bottom left)", r#"<circle cx="2" cy="3" r="1"/>"#),
        ("circle(1px at left)", r#"<circle cx="2" cy="2" r="1"/>"#),
        ("circle(1px at top)", r#"<circle cx="4" cy="1" r="1"/>"#),
        ("circle(1px at top bottom)", r#"<rect width="6" height="4"/>"#),
        ("ellipse(1px 2px at center top)", r#"<ellipse cx="4" cy="1" rx="1" ry="2"/>"#),
        ("inset(0 1.5px 1px)", r#"<rect x="3.5" y="1" width="1" height="1"/>"#),
        ("inset(60%)", ""),
        ("inset(0 round 1px)", r#"<rect x="2" y="1" width="4" height="2" rx="1"/>"#),
        ("polygon(0 0, 100% 50%, 50% 100%)", r#"<path d="M2 1L6 2L4 3"/>"#),
        ("circle(1px 1px)", r#"<rect width="6" height="4"/>"#),
        ("ellipse(1px)", r#"<rect width="6" height="4"/>"#),
        ("polygon(0 0, 100%, 50% 100%)", r#"<rect width="6" height="4"/>"#),
    ] {
        assert_eq!(
            colors(format!(r#"{sheet} style="clip-path: {shape}"/>"#)),
            colors(format!(r#"<clipPath id="c">{path}</clipPath>{sheet} clip-path="url(#c)"/>"#)),
            "{shape}"
        );
    }
    for shape in ["bogus(1)", "circle(-1px)", "polygon(1px)", "inset()", "none", "circle", "path('M0 0')"] {
        check_shape(shape, ["RRRRRR"; 4])
    }
}

#[test]
fn blend_modes_of_groups() {
    let red = r#"<rect width="6" height="4" fill="red"/>"#;
    check(
        format!(
            r#"{red}<rect width="2" height="4" fill="lime" style="mix-blend-mode:multiply"/><rect x="2" width="2" height="4" fill="lime" style="mix-blend-mode:screen"/>"#
        ),
        ["KK<ffff00ff><ffff00ff>RR"; 4],
    );
    for group in [r#"style="isolation:isolate""#, r#"style="clip-path:inset(0)""#, r#"clip-path="url(#c)""#] {
        check(
            format!(
                r#"{red}<clipPath id="c"><rect width="2" height="4"/></clipPath><g {group}><rect width="2" height="4" fill="lime" style="mix-blend-mode:multiply"/></g>"#
            ),
            ["GGRRRR"; 4],
        );
    }
    assert_eq!(
        colors(format!(
            r#"{red}<g opacity=".5"><rect width="2" height="4" fill="lime" style="mix-blend-mode:multiply"/></g>"#
        )),
        colors(format!(r#"{red}<g opacity=".5"><rect width="2" height="4" fill="lime"/></g>"#))
    );
    check(
        format!(r#"{red}<g><rect width="2" height="4" fill="lime" style="mix-blend-mode:multiply"/></g>"#),
        ["KKRRRR"; 4],
    );
    check(
        format!(
            r#"{red}<g style="mix-blend-mode:difference"><rect width="3" height="4" fill="blue"/><rect width="2" height="4" fill="red"/></g>"#
        ),
        ["KK<ff00ffff>RRR"; 4],
    );
    check(r#"<rect width="2" height="4" fill="lime" style="mix-blend-mode:multiply"/>"#, ["GG...."; 4]);
    check(
        format!(r#"{red}<rect width="2" height="4" fill="lime" style="mix-blend-mode:screen;mix-blend-mode:bogus"/>"#),
        ["<ffff00ff><ffff00ff>RRRR"; 4],
    );
}

#[test]
fn paint_servers_of_text_and_markers() {
    let none = "......";
    let stripes = r#"<rect width="1" height="9" fill="red"/><rect x="1" width="1" height="9" fill="blue"/></pattern>"#;
    let boxes = format!(r#"<pattern id="p" width=".5" height="1">{stripes}"#);
    let plain = &format!(r#"<pattern id="p" width="2" height="4" patternUnits="userSpaceOnUse">{stripes}"#);
    check(format!(r#"{boxes}<text y="1" font-size="1" fill="url(#p)">ab c</text>"#), ["RB.B..", none, none, none]);
    check(
        format!(r#"{boxes}<text y="1" font-size="1" fill="lime">ab<tspan fill="url(#p)">cd</tspan></text>"#),
        ["GGRB..", none, none, none],
    );
    check(
        format!(r#"{plain}<text x="1" y="3" font-size="1" fill="none" stroke="url(#p)" stroke-width="2">a</text>"#),
        [none, "RBR...", "RBR...", "RBR..."],
    );
    check(
        format!(
            r#"{plain}<text y="1" font-size="1" fill="url(#p)" opacity=".5">ab</text><text y="2" font-size="1" fill="url(#none) lime">a</text>"#
        ),
        ["rb....", "G.....", none, none],
    );
    check(
        format!(r#"{plain}<text x="1" y="1" font-size="1" fill="url(#p)" filter="drop-shadow(0 2px lime)">ab</text>"#),
        [".BR...", none, ".GG...", none],
    );
    check(
        r#"<pattern id="p" width="2" height="2" patternUnits="userSpaceOnUse"><text y="1" font-size="1" fill="red">a</text></pattern><rect width="6" height="4" fill="url(#p)"/>"#,
        ["R.R.R.", none, "R.R.R.", none],
    );
    let ramp = &r#"<linearGradient id="g" x2="6" gradientUnits="userSpaceOnUse"><stop offset=".5" stop-color="red"/><stop offset=".5" stop-color="blue"/></linearGradient>"#.to_string();
    for (paint, server) in [("fill", plain), ("stroke", plain), ("fill", ramp), ("stroke", ramp)] {
        let marker = format!(
            r#"<marker id="m" markerWidth="2" markerHeight="1" markerUnits="userSpaceOnUse"><rect width="9" height="9" fill="context-{paint}"/></marker>"#
        );
        let line = format!(
            r#"<path d="M1 1h1" style="fill:none;{paint}:url(#{})" stroke-width="0" marker-end="url(#m)""#,
            if server == plain { "p" } else { "g" }
        );
        check(format!("{server}{marker}{line}/>"), [none, "..RB..", none, none]);
        check(
            format!(r#"{server}{marker}{line} filter="drop-shadow(0 1px lime)"/>"#),
            [none, "..RB..", "..GG..", none],
        );
        check(
            format!(
                "{server}{}{line}/>",
                marker
                    .replace(
                        r#"<rect width="9" height="9""#,
                        r#"<rect width="2" height="1" filter="drop-shadow(0 1px lime)""#
                    )
                    .replace(" id", r#" overflow="visible" id"#)
            ),
            [none, "..RB..", "..GG..", none],
        );
    }
}

#[test]
fn text_has_blend_modes_masks_and_clip_shapes() {
    let none = "......";
    let red = "RRRRRR";
    let field = r#"<rect width="6" height="4" fill="red"/>"#;
    let white = r##"<rect width="6" height="4" fill="#fff"/>"##;
    check(
        format!(
            r#"{field}<text y="1" font-size="1" fill="lime" style="mix-blend-mode:multiply">ab</text><text y="2" font-size="1" fill="lime" style="mix-blend-mode:screen">a<tspan fill="blue">b</tspan></text>"#
        ),
        ["KKRRRR", "<ffff00ff><ff00ffff>RRRR", red, red],
    );
    check(
        format!(
            r#"{field}<g style="isolation:isolate"><text y="1" font-size="1" fill="lime" style="mix-blend-mode:multiply">ab</text></g>"#
        ),
        ["GGRRRR", red, red, red],
    );
    check(
        format!(
            r#"{field}<marker id="m" markerWidth="2" markerHeight="1" markerUnits="userSpaceOnUse"><rect width="9" height="9" fill="lime"/></marker><path d="M0 0h2" marker-end="url(#m)" style="mix-blend-mode:multiply"/>"#
        ),
        ["RRKKRR", red, red, red],
    );
    check(
        r##"<mask id="m" maskUnits="userSpaceOnUse" x="1" y="0" width="2" height="4"><text y="1" font-size="1" fill="#fff">abcd</text></mask><rect width="6" height="4" fill="red" mask="url(#m)"/>"##,
        [".RR...", none, none, none],
    );
    check(
        format!(
            r#"<mask id="m" x=".5" y="0" width=".5" height="1">{white}</mask><text y="1" font-size="1" fill="red" mask="url(#m)">abcd</text>"#
        ),
        ["..RR..", none, none, none],
    );
    check(
        r#"<text y="1" font-size="1" fill="red" style="clip-path:inset(0 50% 0 0)">abcd</text>"#,
        ["RR....", none, none, none],
    );
    check(
        r#"<text x="1" y="3" font-size="1" fill="red" stroke="red" stroke-width="2" style="clip-path:inset(0 2px 0 0)" filter="drop-shadow(3px 0 blue)">ab</text>"#,
        [none, "RRR...", "RRR...", "RRR..."],
    );
}
