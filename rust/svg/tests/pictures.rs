use telegram_svg::color::{ColorPicture, FontFace, FontReader, FontStyle};
use telegram_svg::{
    Command, Error, MonochromeImage, MonochromeOptions, Picture, Playback, PreparedOptions, SlotImage,
    layout_of_slots, neat_slot, prepare, prepared_size, render_monochrome, render_prepared,
};

fn svg_framed(body: &str, frame: &str) -> Vec<u8> {
    format!("<svg xmlns=\"http://www.w3.org/2000/svg\" {frame}>{body}</svg>").into_bytes()
}

fn svg(body: &str) -> Vec<u8> {
    svg_framed(body, "viewBox=\"0 0 100 100\"")
}

fn drawn_bounds(image: &MonochromeImage) -> Option<[usize; 4]> {
    let mut left = usize::MAX;
    let mut right = 0;
    let mut top = usize::MAX;
    let mut bottom = 0;
    for y in 0..image.height {
        for x in 0..image.width {
            if image.pixels[(y * image.width + x) * 4 + 3] > 127 {
                left = left.min(x);
                right = right.max(x);
                top = top.min(y);
                bottom = bottom.max(y);
            }
        }
    }
    (left != usize::MAX).then(|| [left, top, right - left + 1, bottom - top + 1])
}

fn is_read(text: &[u8]) -> bool {
    Picture::read(text, None).is_ok()
}

#[test]
fn only_well_formed_documents_are_read() {
    let root = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 9 9\">";
    let deep = |count| format!("{root}{}{}</svg>", "<g>".repeat(count), "</g>".repeat(count));
    let header = "\u{FEFF}<?xml version='1.0' encoding=\"utf-8\" standalone='no'?><!-- a --><!DOCTYPE svg>";
    for text in [
        format!("{root}</svg>"),
        format!("{header}{root}</svg>\n<!-- b --><?end?>"),
        format!("{root}<a b='&lt;&#x41;&#0000000065;&amp;'/><![CDATA[ <b> ]]></svg >"),
        deep(256),
    ] {
        assert!(is_read(text.as_bytes()), "{text}");
    }
    for rest in [
        "",
        "</svg></svg>",
        "</svg><g/>",
        "</svg>a",
        "<g></a></svg>",
        "<g a=1/></svg>",
        "<g a='1' a='1'/></svg>",
        "<g a='1'b='1'/></svg>",
        "<g a='<'/></svg>",
        "&unknown;</svg>",
        "& </svg>",
        "&#0;</svg>",
        "]]></svg>",
        "<!-- a -- b --></svg>",
        "<!-- </svg>",
        "<![CDATA[ </svg>",
        "\u{1}</svg>",
    ] {
        assert!(!is_read(format!("{root}{rest}").as_bytes()), "{rest}");
    }
    for text in ["".into(), format!(" <?xml version='1.0'?>{root}</svg>"), format!("<?xml?>{root}</svg>"), deep(257)] {
        assert!(!is_read(text.as_bytes()), "{text}");
    }
}

#[test]
fn text_that_is_not_utf8_is_refused() {
    let broken: [&[u8]; 9] = [
        &[0x80],
        &[0xC0, 0xAF],
        &[0xC2],
        &[0xE0, 0x9F, 0x80],
        &[0xED, 0xA0, 0x80],
        &[0xF0, 0x8F, 0x80, 0x80],
        &[0xF4, 0x90, 0x80, 0x80],
        &[0xFF],
        &[0xF0, 0x9F, 0x98],
    ];
    for (open, close) in [("<path d=\"M0 0h5v5\" id=\"", "\"/>"), ("<!-- ", " -->"), ("<title>", "</title>")] {
        let file =
            |text: &[u8]| [b"<svg viewBox=\"0 0 9 9\">", open.as_bytes(), text, close.as_bytes(), b"</svg>"].concat();
        assert!(is_read(&file("é".as_bytes())));
        for text in broken {
            assert_eq!(prepare(&file(text), None), Err(Error::Refused), "{text:?} {open}");
        }
    }
}

#[test]
fn an_attribute_that_is_there_twice_is_refused() {
    for count in [2, 8, 9, 40] {
        let names: Vec<String> = (0..count).map(|index| format!("a{index}=\"1\"")).collect();
        let names = names.join(" ");
        assert!(is_read(&svg(&format!("<rect {names}/>"))));
        for again in [0, count - 1] {
            assert!(!is_read(&svg(&format!("<rect {names} a{again}=\"2\"/>"))));
        }
    }
}

#[test]
fn deep_and_long_documents_fit_a_small_stack() {
    const COUNT: usize = 200_000;
    let line = "l1 1".repeat(COUNT);
    let gradients: String = (0..2000)
        .map(|index| {
            format!(
                "<linearGradient id=\"g{index}\"><stop/></linearGradient><path fill=\"url(#g{index})\" d=\"M0 0h9v9\"/>"
            )
        })
        .collect();
    let bodies = [
        format!("<path style=\"{}\" d=\"M0 0{line}\"/>", "style:".repeat(COUNT)),
        gradients,
        format!("<path transform=\"{}\" d=\"M0 0h9v9\"/>", "translate(1 2) ".repeat(COUNT)),
        "<g opacity=\".5\">".repeat(255) + "<path d=\"M0 0h9v9\"/>" + &"</g>".repeat(255),
    ];
    let too_deep = "<g opacity=\".5\">".repeat(COUNT) + "<path d=\"M0 0h9v9\"/>";
    let read = move || {
        bodies.iter().all(|body| Picture::read(&svg(body), None).is_ok_and(|picture| picture.width == 100.0))
            && prepare(&svg(&too_deep), None).is_err()
    };
    let thread = std::thread::Builder::new().stack_size(256 << 10).spawn(read);
    assert!(thread.expect("a thread").join().expect("no panic"));
}

#[test]
fn slots_have_their_places() {
    let slots: String = (0..9)
        .map(|index| (index % 3 * 30 + 10, index / 3 * 30 + 10))
        .map(|(x, y)| format!("<rect x=\"{x}\" y=\"{y}\" width=\"20\" height=\"20\" fill=\"#FF00FF\"/>"))
        .collect();
    let data = svg(&format!("<g id=\"GiftPatterns\">{slots}</g>"));
    let layout = layout_of_slots(&data, 100.0, 100.0, None).expect("a layout");
    let first = &layout.slots[0];
    assert_eq!([first.x, first.y, first.width, first.height], [10.0, 70.0, 20.0, 20.0]);
    assert_eq!((layout.slots.len(), layout.scale, layout.x, layout.y), (9, 1.0, 0.0, 0.0));
    let outside = svg("<rect fill=\"#f0f\" width=\"5\" height=\"5\"/>");
    assert_eq!(layout_of_slots(&outside, 100.0, 100.0, None), Err(Error::Refused));
    assert_eq!((-6..6).map(|hash| neat_slot(9, hash)).collect::<Vec<_>>(), [1, 2, 0, 0, 0, 1, 2, 3, 4, 5, 6, 2]);
    assert_eq!([0, 1, 2, 3].map(|count| neat_slot(count, 4)), [0, 0, 1, 2]);
    for count in [(1 << 63) - 1, 1 << 63, (1 << 63) + 1, usize::MAX] {
        assert!([i64::MIN, -1, 0, 4, i64::MAX].iter().all(|hash| neat_slot(count, *hash) < count));
    }
    let pattern_options = MonochromeOptions {
        size: [100.0, 100.0],
        hides_slots: true,
        is_upright: true,
        use_picture_size_when_zero: false,
        text_hash: 0,
        seed: 42,
        ..MonochromeOptions::default()
    };
    assert_eq!(drawn_bounds(&render_monochrome(&data, &pattern_options, &[]).expect("empty slots")), None);
    let red_px = [0u8, 0, 255, 255].repeat(64);
    let neat = neat_slot(9, 0);
    for is_pattern in [false, true] {
        let slot_img = SlotImage { width: 8, height: 8, is_pattern, pixels: &red_px };
        let stamped = render_monochrome(&data, &pattern_options, &[slot_img]).expect("stamped");
        for slot in 0..9 {
            let middle = ((slot / 3 * 30 + 20) * 100 + slot % 3 * 30 + 20) * 4;
            assert_eq!(stamped.pixels[middle + 3], if slot == neat { 0 } else { 255 }, "{is_pattern} {slot}");
            assert_eq!(
                stamped.pixels[middle + 2],
                if slot == neat || is_pattern { 0 } else { 255 },
                "{is_pattern} {slot}"
            );
        }
        assert!(
            (0..100).all(|i| stamped.pixels[(5 * 100 + i) * 4 + 3] == 0 && stamped.pixels[(i * 100 + 35) * 4 + 3] == 0)
        );
    }
}

#[test]
fn slots_are_hidden_in_any_case() {
    let mark = "<rect width=\"100\" height=\"100\" FILL=\"#Ff00fF\" fill=\"#F0f\"/>";
    for (name, is_shown) in [("GiftPatterns", false), ("giftpatterns", false), ("other", true)] {
        let data = svg(&format!("<g id=\"{name}\">{mark}</g>"));
        let picture = Picture::read_without_slots(&data, None).expect("a picture");
        assert_eq!(picture.shapes.iter().any(|shape| shape.has_fill), is_shown, "{name}");
    }
    let slots = |count| svg(&format!("<g id=\"GiftPatterns\">{}</g>", mark.repeat(count)));
    assert!(Picture::read_without_slots(&slots(4096), None).is_ok());
    assert!(Picture::read_without_slots(&slots(4097), None).is_err());
    assert!(layout_of_slots(&slots(4097), 100.0, 100.0, None).is_err());
}

#[test]
fn the_working_memory_limit_holds() {
    let shapes = "<rect class=\"a\" width=\"40\" height=\"80\"/>".repeat(20);
    let styled = svg(&format!("<style>.a{{{}}}</style>{shapes}", "fill:none;".repeat(30)));
    assert_eq!(prepare(&styled, Some(32 * 1024)), Err(Error::MemoryLimit));
    assert!(prepare(&styled, Some(1024 * 1024)).is_ok());
    let long = svg(&format!("<path d=\"M0 0{}\"/>", "h1".repeat(3000)));
    assert_eq!(prepare(&long, Some(200 * 1024)), Err(Error::MemoryLimit));
    assert_eq!(prepare(&vec![b' '; (1 << 26) + 1], None), Err(Error::Refused));
    let comment = svg(&format!("<!--{}-->", " ".repeat(1 << 26)));
    assert_eq!(prepare(&comment, None), Err(Error::MemoryLimit));
}

#[test]
fn deep_document_fits_a_small_stack() {
    const COUNT: usize = 200_000;
    let body = "<g opacity=\".5\">".repeat(COUNT) + "<path d=\"M0 0h9v9\"/>";
    let doc = format!("<svg viewBox=\"0 0 9 9\">{body}</svg>").into_bytes();
    let thread = std::thread::Builder::new()
        .stack_size(256 << 10)
        .spawn(move || telegram_svg::Document::read(&doc, None).is_ok_and(|d| d.width == 9.0));
    assert!(thread.expect("a thread").join().expect("no panic"));
}

#[test]
fn a_shape_moves_by_its_transform_once() {
    for shape in [
        "path d=\"M1 2h5v6z\"",
        "rect x=\"1\" y=\"2\" width=\"5\" height=\"6\"",
        "circle cx=\"4\" cy=\"5\" r=\"3\"",
        "ellipse cx=\"4\" cy=\"5\" rx=\"3\" ry=\"2\"",
        "line stroke=\"#000\" x1=\"1\" y1=\"2\" x2=\"5\" y2=\"6\"",
        "polyline points=\"1,2 6,2 6,8\"",
        "polygon points=\"1,2 6,2 6,8\"",
    ] {
        let drawn = |body: &str| prepare(&svg(body), None).expect("a picture");
        let moved = drawn(&format!("<g transform=\"matrix(2 0 0 3 20 10)\"><{shape}/></g>"));
        assert_ne!(moved, drawn(&format!("<{shape}/>")), "{shape}");
        for name in ["transform=\"matrix(2 0 0 3 20 10)\"", "style=\"transform:matrix(2 0 0 3 20 10)\""] {
            assert_eq!(drawn(&format!("<{shape} {name}/>")), moved, "{shape} {name}");
        }
    }
}

#[test]
fn a_fill_and_a_stroke_have_their_own_opacity() {
    let levels = |look: &str| {
        let data = svg(&format!("<g {look}><path d=\"M1 2h5v6z\" stroke=\"#000\"/></g>"));
        let prepared = prepare(&data, None).expect("a picture");
        let commands = Playback::new(&prepared).expect("a size");
        commands
            .filter_map(|command| match command {
                Command::FillStyle(opacity) | Command::StrokeStyle { opacity, .. } => Some(opacity),
                _ => None,
            })
            .collect::<Vec<_>>()
    };
    assert_eq!(levels(""), [255, 255]);
    assert_eq!(levels("fill-opacity=\".2\""), [51, 255]);
    assert_eq!(levels("stroke-opacity=\"20%\""), [255, 51]);
    assert_eq!(levels("style=\"opacity:.5;fill-opacity:.4;stroke-opacity:.8\""), [51, 102]);
    assert_eq!(levels("fill-opacity=\"7\" stroke-opacity=\"-1\""), [255, 0]);
}

#[test]
fn a_stroke_width_in_em_knows_the_font_size_of_its_shape() {
    let shape = "d=\"M1 2h5v6z\" stroke=\"#000\"";
    let width = |body: &str| {
        let prepared = prepare(&svg(body), None).expect("a picture");
        Playback::new(&prepared).expect("a size").find_map(|command| match command {
            Command::StrokeStyle { width, .. } => Some(width),
            _ => None,
        })
    };
    for look in [
        "stroke-width=\".5em\" font-size=\"16\"",
        "font-size=\"16\" stroke-width=\".5em\"",
        "style=\"stroke-width:.5em;font-size:16px\"",
    ] {
        assert_eq!(width(&format!("<path {look} {shape}/>")), Some(8.0), "{look}");
        assert_eq!(width(&format!("<g {look}><path {shape}/></g>")), Some(8.0), "{look}");
    }
}

#[test]
fn the_look_of_a_gradient_stays_in_the_gradient() {
    let drawn = |look: &str| {
        let gradient = format!("<linearGradient id=\"a\" {look}><stop {look}/></linearGradient>");
        prepare(&svg(&format!("{gradient}<rect width=\"9\" height=\"9\" fill=\"url(#a)\"/>")), None)
    };
    for look in ["fill-opacity=\".1\"", "opacity=\".1\"", "style=\"fill-opacity:.1;transform:scale(2)\""] {
        assert_eq!(drawn(look), drawn(""), "{look}");
    }
}

#[test]
fn a_moved_shape_stands_in_its_frame_and_both_opacities_are_equally_light() {
    use telegram_svg::{MonochromeOptions, render_monochrome};

    let data = br##"<svg xmlns="http://www.w3.org/2000/svg" width="144" height="40" viewBox="0 0 144 40">
  <path d="M31 11h18v18h-18z" fill="none" stroke="#000" stroke-width="2"/>
  <path d="M12 12h16v16h-16z" transform="translate(20 0)"/>
  <path d="M84 12h16v16h-16z" opacity=".25"/>
  <path d="M116 12h16v16h-16z" fill-opacity=".25"/>
</svg>"##;
    let image = render_monochrome(data, &MonochromeOptions::default(), &[]).expect("four shapes");
    let row = &image.pixels[20 * image.width * 4..][..image.width * 4];
    let alphas = [20, 40, 60, 92, 124].map(|x| row[x * 4 + 3]);
    assert_eq!(alphas, [0, 255, 0, 64, 64]);
}

#[test]
fn monochrome_render_covers_colors_orientation_slots_and_work_limits() {
    use telegram_svg::{MonochromeOptions, SlotImage, render_monochrome};

    let rect = svg("<rect width=\"50\" height=\"100\" opacity=\"0.5\"/>");
    let plain = render_monochrome(
        &rect,
        &MonochromeOptions { size: [4.0, 4.0], ..MonochromeOptions::default() },
        &[],
    )
    .expect("plain");
    assert_eq!(&plain.pixels[0..4], &[0, 0, 0, 128]);
    assert_eq!(&plain.pixels[12..16], &[0, 0, 0, 0]);

    for look in ["fill-opacity=\"0.5\"", "fill=\"none\" stroke=\"#000\" stroke-width=\"100\" stroke-opacity=\"0.5\""] {
        let data = svg(&format!("<rect width=\"50\" height=\"100\" {look}/>"));
        let options = MonochromeOptions { size: [4.0, 4.0], ..MonochromeOptions::default() };
        let image = render_monochrome(&data, &options, &[]).expect("an opacity of its own");
        assert_eq!(&image.pixels[0..4], &[0, 0, 0, 128], "{look}");
    }

    let colored = render_monochrome(
        &rect,
        &MonochromeOptions {
            size: [4.0, 4.0],
            background: Some([1.0, 0.0, 0.0, 1.0]),
            foreground: [0.0, 0.0, 1.0],
            ..MonochromeOptions::default()
        },
        &[],
    )
    .expect("colored");
    assert_eq!(&colored.pixels[0..4], &[128, 0, 128, 255]);
    assert_eq!(&colored.pixels[12..16], &[0, 0, 255, 255]);

    let pattern_plain = render_monochrome(
        &rect,
        &MonochromeOptions {
            size: [4.0, 4.0],
            hides_slots: true,
            is_upright: true,
            use_picture_size_when_zero: false,
            ..MonochromeOptions::default()
        },
        &[],
    )
    .expect("pattern plain");
    assert_eq!(&pattern_plain.pixels[0..4], &[0, 0, 0, 128]);
    assert_eq!(&pattern_plain.pixels[12..16], &[0, 0, 0, 0]);

    let bar = svg("<rect width=\"100\" height=\"25\"/>");
    let upright = render_monochrome(
        &bar,
        &MonochromeOptions { size: [100.0, 100.0], hides_slots: true, is_upright: true, ..MonochromeOptions::default() },
        &[],
    )
    .expect("upright");
    assert_eq!(drawn_bounds(&upright), Some([0, 0, 100, 25]));

    let flipped = render_monochrome(
        &bar,
        &MonochromeOptions { size: [100.0, 100.0], ..MonochromeOptions::default() },
        &[],
    )
    .expect("flipped");
    assert_eq!(drawn_bounds(&flipped), Some([0, 75, 100, 25]));

    let doubled = render_monochrome(
        &bar,
        &MonochromeOptions { size: [0.0, 0.0], scale: 2.0, use_picture_size_when_zero: true, ..MonochromeOptions::default() },
        &[],
    )
    .expect("doubled");
    assert_eq!((doubled.width, doubled.height), (200, 200));
    assert_eq!(drawn_bounds(&doubled), Some([0, 150, 200, 50]));

    let many_rects = svg(&"<rect width=\"100\" height=\"100\"/>".repeat(20));
    let full = render_monochrome(
        &many_rects,
        &MonochromeOptions { size: [100.0, 100.0], ..MonochromeOptions::default() },
        &[],
    )
    .expect("full");
    assert!(full.work >= 20 * 625);
    let exact = render_monochrome(
        &many_rects,
        &MonochromeOptions { size: [100.0, 100.0], most_work: full.work, ..MonochromeOptions::default() },
        &[],
    )
    .expect("exact");
    assert_eq!(exact.work, full.work);
    assert_eq!(
        render_monochrome(
            &many_rects,
            &MonochromeOptions { size: [100.0, 100.0], most_work: full.work - 1, ..MonochromeOptions::default() },
            &[],
        ),
        Err(Error::Refused)
    );

    let slots: String = (0..9)
        .map(|i| format!("<rect x=\"{}\" y=\"{}\" width=\"20\" height=\"20\" fill=\"#FF00FF\"/>", i % 3 * 30 + 10, i / 3 * 30 + 10))
        .collect();
    let doc = svg(&format!("<g id=\"GiftPatterns\">{slots}</g>"));
    let red_px = [0u8, 0, 255, 255].repeat(64);
    let slot_img = SlotImage { width: 8, height: 8, is_pattern: false, pixels: &red_px };
    let stamped = render_monochrome(
        &doc,
        &MonochromeOptions {
            size: [100.0, 100.0],
            hides_slots: true,
            is_upright: true,
            use_picture_size_when_zero: false,
            text_hash: 0,
            seed: 42,
            ..MonochromeOptions::default()
        },
        &[slot_img],
    )
    .expect("stamped");
    let neat = neat_slot(9, 0);
    for slot in 0..9 {
        let mid = ((slot / 3 * 30 + 20) * 100 + slot % 3 * 30 + 20) * 4;
        assert_eq!(stamped.pixels[mid + 3], if slot == neat { 0 } else { 255 });
        assert_eq!(stamped.pixels[mid + 2], if slot == neat { 0 } else { 255 });
    }
}

#[test]
fn damaged_pictures_are_refused_or_drawn() {
    struct NoFonts;
    impl FontReader for NoFonts {
        fn fonts(&self, _: FontStyle) -> Vec<Box<dyn FontFace + '_>> {
            Vec::new()
        }
    }

    let pictures = [
        r#"<path d="M0 0C10 20 30 40 50 60S70 80 90 10Q5 5 15 25T35 15A10 20 30 1 0 50 50Z"/>"#,
        r#"<style>.a{fill:#f0f;stroke:#123456;stroke-width:2}</style><g class="a" transform="translate(1 2) rotate(30) scale(2)"><rect width="10" height="10" rx="2"/></g>"#,
        r##"<g id="GiftPatterns"><rect x="1" y="2" width="9" height="9" fill="#ff00ff"/><rect x="20" y="2" width="9" height="9" fill="#f0f"/></g>"##,
        r##"<radialGradient id="r"><stop stop-color="#fff"/><stop offset="1"/></radialGradient><clipPath id="c"><circle cx="3" cy="2" r="2"/></clipPath><g clip-path="url(#c)"><path d="M0 0C2 4 4 0 6 4z" fill="url(#r)" stroke="#123"/></g>"##,
    ]
    .map(|body| svg_framed(body, "viewBox=\"0 0 16 16\""));
    let mut state: u64 = 0x5EED_CAFE_BABE_1234;
    let mut next = |limit: usize| -> usize {
        state ^= state << 13;
        state ^= state >> 7;
        state ^= state << 17;
        (state % limit as u64) as usize
    };
    let mono_opts = MonochromeOptions { size: [16.0, 16.0], ..MonochromeOptions::default() };
    let nano_opts = MonochromeOptions {
        size: [16.0, 16.0],
        hides_slots: true,
        is_upright: true,
        use_picture_size_when_zero: false,
        ..MonochromeOptions::default()
    };
    let prep_opts = PreparedOptions { size: [16.0, 16.0], ..PreparedOptions::default() };
    for round in 0..1000 {
        let mut bytes = pictures[round % pictures.len()].clone();
        let edits = next(5);
        for _ in 0..=edits {
            if bytes.is_empty() {
                continue;
            }
            let place = next(bytes.len());
            match next(4) {
                0 => bytes[place] = next(256) as u8,
                1 => {
                    let end = bytes.len().min(place + 1 + next(8));
                    bytes.drain(place..end);
                }
                2 => bytes.insert(place, next(256) as u8),
                _ => {
                    let end = bytes.len().min(place + next(40));
                    let chunk = bytes[place..end].to_vec();
                    bytes.splice(place..place, chunk);
                }
            }
        }
        if let Ok(prepared) = prepare(&bytes, None)
            && prepared_size(&prepared).is_some()
        {
            assert!(render_prepared(&prepared, &prep_opts).is_ok(), "round {round}");
        }
        let _ = render_monochrome(&bytes, &mono_opts, &[]);
        let _ = render_monochrome(&bytes, &nano_opts, &[]);
        let _ = layout_of_slots(&bytes, 16.0, 16.0, None);
        if let Ok(picture) = ColorPicture::read(bytes)
            && let Ok(sized) = picture.with_readers(Some(&NoFonts), None)
        {
            let _ = sized.image(1.0);
        }
    }
}

#[test]
fn monochrome_and_prepared_fit_and_center_patterns() {
    let canvas = [200.0, 400.0];
    for (width, height) in [(1440, 2960), (512, 512), (100, 100), (100, 50), (3000, 1000)] {
        let side = width.min(height) / 5;
        let frame = format!("viewBox=\"0 0 {width} {height}\"");
        let full = svg_framed(&format!("<rect width=\"{width}\" height=\"{height}\"/>"), &frame);
        let mark = svg_framed(
            &format!(
                "<rect x=\"{}\" y=\"{}\" width=\"{side}\" height=\"{side}\"/>",
                (width - side) / 2,
                (height - side) / 2
            ),
            &frame,
        );
        let modes: [(&str, usize, fn(&[u8], [f64; 2]) -> MonochromeImage); 4] = [
            ("pattern", 1, |data, size| {
                render_monochrome(
                    data,
                    &MonochromeOptions {
                        size,
                        hides_slots: true,
                        is_upright: true,
                        use_picture_size_when_zero: false,
                        ..MonochromeOptions::default()
                    },
                    &[],
                )
                .unwrap()
            }),
            ("pattern at 2x", 2, |data, size| {
                render_monochrome(
                    data,
                    &MonochromeOptions {
                        size,
                        scale: 2.0,
                        hides_slots: true,
                        is_upright: true,
                        use_picture_size_when_zero: false,
                        ..MonochromeOptions::default()
                    },
                    &[],
                )
                .unwrap()
            }),
            ("prepared", 1, |data, size| {
                let prepared = prepare(data, None).unwrap();
                render_prepared(&prepared, &PreparedOptions { size, ..PreparedOptions::default() }).unwrap()
            }),
            ("tinted", 1, |data, size| {
                render_monochrome(data, &MonochromeOptions { size, ..MonochromeOptions::default() }, &[]).unwrap()
            }),
        ];
        for (name, scale, render) in modes {
            let label = format!("{name} {width}x{height}");
            assert_eq!(drawn_bounds(&render(&full, canvas)), Some([0, 0, 200 * scale, 400 * scale]), "{label}");
            let [x, y, w, h] = drawn_bounds(&render(&mark, canvas)).expect(&label);
            let mid_x = x as f64 + w as f64 / 2.0;
            let mid_y = y as f64 + h as f64 / 2.0;
            assert!((mid_x - 100.0 * scale as f64).abs() <= 1.5 * scale as f64, "{label}: mid_x={mid_x}");
            assert!((mid_y - 200.0 * scale as f64).abs() <= 1.5 * scale as f64, "{label}: mid_y={mid_y}");
        }
    }
}

#[test]
fn absurd_sizes_stay_bounded() {
    let sizes = ["0", "-1", "0.001", "1e-30", "1e9", "1e30", "3e38", "1e300", "nan", "inf", ""];
    let canvas = [40.0, 80.0];
    let nano_opts = MonochromeOptions {
        size: canvas,
        hides_slots: true,
        is_upright: true,
        use_picture_size_when_zero: false,
        ..MonochromeOptions::default()
    };
    let mono_opts = MonochromeOptions { size: canvas, ..MonochromeOptions::default() };
    let prep_opts = PreparedOptions { size: canvas, ..PreparedOptions::default() };
    for width in sizes {
        for height in sizes.into_iter().chain(["80"]) {
            let data = svg_framed(
                "<g id=\"GiftPatterns\"><rect width=\"10\" height=\"10\" fill=\"#f0f\"/></g><path d=\"M0 0L1e30 1e39 40 80\" stroke=\"#000\" stroke-width=\"1e30\"/>",
                &format!("viewBox=\"0 0 {width} {height}\""),
            );
            for image in [
                render_monochrome(&data, &nano_opts, &[]).ok(),
                render_monochrome(&data, &mono_opts, &[]).ok(),
                prepare(&data, None).ok().and_then(|prepared| render_prepared(&prepared, &prep_opts).ok()),
            ]
            .into_iter()
            .flatten()
            {
                assert_eq!((image.width, image.height), (40, 80), "{width}x{height}");
            }
            let _ = layout_of_slots(&data, canvas[0], canvas[1], None);
        }
    }
    let shape = svg("<rect width=\"9\" height=\"9\"/>");
    for size in [
        [0.0, 5.0],
        [-3.0, 5.0],
        [20000.0, 1.0],
        [5000.0, 5000.0],
        [f64::NAN, 5.0],
        [f64::INFINITY, 5.0],
    ] {
        assert!(
            render_monochrome(&shape, &MonochromeOptions { size, ..nano_opts }, &[]).is_err(),
            "{size:?}"
        );
    }
    assert!(render_monochrome(b"<svg><rect></svg>", &nano_opts, &[]).is_err());
    assert!(render_monochrome(&[60, 0xFF, 62], &nano_opts, &[]).is_err());
}

#[test]
fn coverage_is_the_area_of_the_shape() {
    let opts = MonochromeOptions {
        size: [100.0, 100.0],
        hides_slots: true,
        is_upright: true,
        use_picture_size_when_zero: false,
        ..MonochromeOptions::default()
    };
    let area = |body: &str| -> f64 {
        let image = render_monochrome(&svg(body), &opts, &[]).expect(body);
        image.pixels.chunks_exact(4).map(|pixel| f64::from(pixel[3]) / 255.0).sum()
    };
    let line = |d: &str, more: &str| format!("<path fill=\"none\" stroke=\"#000\" stroke-width=\"10\" {more} d=\"{d}\"/>");
    let expected: [(String, f64); 22] = [
        ("<rect x=\"10.25\" y=\"10.5\" width=\"30.5\" height=\"20.25\"/>".into(), 617.625),
        ("<circle cx=\"50\" cy=\"50\" r=\"30\"/>".into(), 2827.4),
        ("<path d=\"M10 10h80L50 90z\"/>".into(), 3200.0),
        ("<path d=\"M10 10h60v60H10zM30 30h60v60H30z\"/>".into(), 5600.0),
        ("<path fill-rule=\"evenodd\" d=\"M10 10h60v60H10zM30 30h60v60H30z\"/>".into(), 4000.0),
        ("<path d=\"M10 10h60v60H10zM20 60h40V20H20z\"/>".into(), 2000.0),
        (line("M20 50h60", ""), 600.0),
        (line("M20 50h60", "stroke-linecap=\"square\""), 700.0),
        (line("M20 50h60", "stroke-linecap=\"round\""), 678.5),
        (line("M20 20h40v40", ""), 800.0),
        (line("M20 20h40v40", "stroke-linejoin=\"round\""), 794.6),
        (line("M20 20h40v40", "stroke-linejoin=\"bevel\""), 787.5),
        (line("M20 20h40v40h-40z", ""), 1600.0),
        (line("M20 80L50 20L80 80", "stroke-miterlimit=\"1\""), 1301.6),
        (line("M50 20a30 30 0 1 1-0.1 0z", ""), 1885.0),
        (line("M50 50h0", "stroke-linecap=\"round\""), 78.5),
        (line("M50 50h0", ""), 0.0),
        ("<path d=\"M0 0L1e9 5e8V1e9H0z\"/>".into(), 7500.0),
        (line("M20 50h60z", "stroke-linecap=\"square\""), 600.0),
        (line("M20 50h60z", "stroke-linejoin=\"round\""), 678.5),
        (line("M50 50a2 2 0 1 1-0.1 0z", "stroke-linejoin=\"bevel\""), 153.9),
        ("<path d=\"M0 50L100 51V50L0 51z\"/>".into(), 50.0),
    ];
    for (body, value) in expected {
        let got = area(&body);
        let tolerance = (value * 0.004).max(1.5);
        assert!((got - value).abs() <= tolerance, "{body}: got {got}, expected {value}");
    }
    let crossed = svg_framed("<path d=\"M0 0L9 9H0L9 0z\"/>", "viewBox=\"0 0 9 9\"");
    let crossed_image = render_monochrome(&crossed, &MonochromeOptions { size: [9.0, 9.0], ..opts }, &[]).unwrap();
    assert_eq!(crossed_image.pixels[40 * 4 + 3], 128);
}

#[test]
fn shape_far_beyond_canvas_covers_it() {
    let opts = MonochromeOptions { size: [20.0, 20.0], ..MonochromeOptions::default() };
    for shape in [
        "<path d=\"M-1e9 -1e9H1e9V1e9H-1e9Z\"/>",
        "<path d=\"M-1e9 10H1e9\" stroke=\"#000\" stroke-width=\"1e6\"/>",
    ] {
        let image = render_monochrome(&svg_framed(shape, "viewBox=\"0 0 20 20\""), &opts, &[]).unwrap();
        assert!(image.pixels.chunks_exact(4).all(|pixel| pixel[3] == 255), "{shape}");
    }
}

#[test]
fn huge_numbers_do_not_stop_the_canvas() {
    let opts = MonochromeOptions { size: [40.0, 80.0], ..MonochromeOptions::default() };
    let ends = ["butt", "round", "square"];
    let corners = ["miter", "round", "bevel"];
    for shape in [
        "<path d=\"M0 0C3e38 0 0 0 1 1\"/>",
        "<path d=\"M-3e38 3e38C3e38 -3e38 3e38 3e38 0 0\"/>",
        "<circle r=\"3e38\"/>",
        "<path d=\"M0 0h1e-30\"/>",
    ] {
        for (index, width) in ["1e-30", "1e16", "3e38"].into_iter().enumerate() {
            let line = shape.replace(
                "/>",
                &format!(
                    " stroke=\"#000\" stroke-width=\"{width}\" stroke-linecap=\"{}\" stroke-linejoin=\"{}\"/>",
                    ends[index], corners[index]
                ),
            );
            for body in [shape, line.as_str()] {
                let image = render_monochrome(&svg(body), &opts, &[]).expect(body);
                assert_eq!((image.width, image.height), (40, 80));
            }
        }
    }
    let gift_pixels = [0u8, 0, 0, 255].repeat(64);
    let gift = SlotImage { width: 8, height: 8, is_pattern: false, pixels: &gift_pixels };
    let nano_opts = MonochromeOptions {
        size: [40.0, 80.0],
        hides_slots: true,
        is_upright: true,
        use_picture_size_when_zero: false,
        ..MonochromeOptions::default()
    };
    for slot in [
        "y=\"-1e300\" width=\"9\" height=\"1.5e301\"",
        "x=\"-1e300\" width=\"1.5e301\" height=\"9\"",
        "width=\"1e-300\" height=\"9\"",
        "width=\"1e300\" height=\"1e300\"",
        "x=\"1e999\" width=\"9\" height=\"9\"",
        "width=\"-9\" height=\"9\"",
        "width=\"nan\" height=\"9\"",
    ] {
        let data = svg(&format!(
            "<g id=\"GiftPatterns\">{}</g>",
            format!("<rect fill=\"#f0f\" {slot}/>").repeat(9)
        ));
        assert!(render_monochrome(&data, &nano_opts, &[gift]).is_ok(), "{slot}");
    }
}

#[test]
fn pictures_needing_too_much_work_are_refused() {
    let gift_pixels = [255u8, 255, 255, 255];
    let gift = SlotImage { width: 1, height: 1, is_pattern: false, pixels: &gift_pixels };
    let shape_cases = [
        ("points", 16 * 400, svg(&format!("<path d=\"M0 -9{}\"/>", "h1".repeat(400)))),
        ("curves", 16 * 50, svg("<path d=\"M0 -900C400 -100 900 -100 900 -900\"/>")),
        (
            "round corners",
            16 * 400,
            svg(&format!(
                "<path d=\"M0 -900{}\" fill=\"none\" stroke=\"#000\" stroke-width=\"90\" stroke-linejoin=\"round\"/>",
                "h9v-9".repeat(20)
            )),
        ),
        ("rows of edges", 100 * 40, svg(&format!("<path d=\"M-99 0{}\"/>", "v100v-100".repeat(20)))),
        ("painted pixels", 20 * 625, svg(&"<rect width=\"100\" height=\"100\"/>".repeat(20))),
    ];
    for (name, least, data) in shape_cases {
        let draw = |most_work| {
            render_monochrome(
                &data,
                &MonochromeOptions { size: [100.0, 100.0], most_work, ..MonochromeOptions::default() },
                &[],
            )
            .map(|image| image.work)
        };
        let needed = draw(1 << 24).expect(name);
        assert!(needed >= least, "{name}: {needed} < {least}");
        assert_eq!(draw(needed), Ok(needed), "{name}");
        assert_eq!(draw(needed - 1), Err(Error::Refused), "{name}");
    }
    let gift_slots = svg(&format!(
        "<g id=\"GiftPatterns\">{}</g>",
        "<rect width=\"100\" height=\"100\" fill=\"#FF00FF\"/>".repeat(21)
    ));
    let draw_gifts = |most_work| {
        render_monochrome(
            &gift_slots,
            &MonochromeOptions {
                size: [100.0, 100.0],
                hides_slots: true,
                is_upright: true,
                use_picture_size_when_zero: false,
                most_work,
                ..MonochromeOptions::default()
            },
            &[gift],
        )
        .map(|image| image.work)
    };
    let needed = draw_gifts(1 << 24).expect("gifts");
    assert!(needed >= 20 * 625, "gifts: {needed}");
    assert_eq!(draw_gifts(needed), Ok(needed));
    assert_eq!(draw_gifts(needed - 1), Err(Error::Refused));
}
