use telegram_canvas_editing::{Bubble, Color, Content, Item, Shape, Vector, wire};

const RECORDED: [&str; 24] = [
    "....0...................",
    "....00..................",
    "....000.................",
    "..6000000...............",
    "...6000000.......4......",
    "..0060000000....44..5...",
    "..00060000000....4......",
    "..000060000000..4.......",
    ".000000600000..14...5...",
    "..000000600001114...5...",
    "...00000061111142...5...",
    ".....00001611124222.5...",
    "......00011612422222....",
    "........011162422225....",
    "....33...11116222222....",
    "...333....1144622252....",
    ".333333...1442222522....",
    "..33333...4412255222....",
    "..333334441..552222.....",
    "..444445..55...222.6....",
    "..4333555...........6...",
    "...33................6..",
    "........................",
    "........................",
];

const WHITE: Color = Color { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };

fn item(content: Content, position: [f64; 2], scale: f64, rotation: f64, mirrored: bool) -> Item {
    Item { id: 0, payload: 0, position, scale, rotation, mirrored, reference: [800.0, 600.0], measured: [0.0, 0.0], content }
}

fn vector(kind: u8, line_width: f64, start: [f64; 2], end: [f64; 2], mid: [f64; 2]) -> Item {
    item(Content::Vector(Vector { kind, color: WHITE, line_width, start, end, mid }), [0.0, 0.0], 1.0, 0.0, false)
}

fn drawing() -> Vec<Item> {
    let shape = Shape { kind: 0, draw: 0, color: WHITE, line_width: 0.5, size: [300.0, 200.0] };
    let bubble = Bubble { draw: 0, color: WHITE, line_width: 0.5, size: [240.0, 120.0], tail: [0.3, 80.0] };
    vec![
        item(Content::Shape(shape), [250.0, 200.0], 1.2, 0.5, true),
        item(Content::Bubble(bubble), [420.0, 300.0], 1.0, -0.3, true),
        item(Content::Sticker { base: [220.0, 220.0], camera_inset: true }, [550.0, 380.0], 1.1, 0.4, false),
        item(Content::Sticker { base: [200.0, 80.0], camera_inset: false }, [150.0, 450.0], 0.8, 1.1, false),
        vector(0, 0.6, [80.0, 500.0], [600.0, 90.0], [0.5, 0.2]),
        vector(1, 0.3, [700.0, 100.0], [200.0, 520.0], [0.4, -0.25]),
        vector(2, 0.2, [60.0, 80.0], [740.0, 560.0], [0.5, 0.0]),
    ]
}

#[test]
fn a_story_point_finds_the_element_the_swift_test_found() {
    let items = drawing();
    for (row, recorded) in RECORDED.iter().enumerate() {
        let found: String = (0..24)
            .map(|column| {
                let point = [(f64::from(column) + 0.5) / 24.0, (row as f64 + 0.5) / 24.0];
                telegram_canvas_editing::topmost(&items, point)
                    .map_or('.', |index| char::from_digit(index as u32, 10).unwrap_or('?'))
            })
            .collect();
        assert_eq!(&found, recorded, "row {row}");
    }
}

#[test]
fn a_damaged_story_question_is_refused() {
    let mut output = [0; 8];
    assert!(!wire::hit(&[0; 7], &mut output));
    assert!(!wire::hit(&[0; 16], &mut output));
    assert!(!wire::hit(&[0; 24], &mut output));
}
