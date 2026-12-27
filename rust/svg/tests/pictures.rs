use telegram_svg::{Error, Picture, layout_of_slots, neat_slot, prepare};

fn svg(body: &str) -> Vec<u8> {
    format!("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 100 100\">{body}</svg>").into_bytes()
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
    let read =
        move || bodies.iter().all(|body| Picture::read(&svg(body), None).is_ok_and(|picture| picture.width == 100.0));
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
