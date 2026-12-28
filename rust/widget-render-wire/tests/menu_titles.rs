use telegram_widget_render_wire::{Category, Item, ItemKind, Menu, Rect, ascii_menu_title_wire};

#[test]
fn batched_ascii_titles_match_menu_and_reject_invalid_wire() {
    let texts = [
        String::new(),
        String::from("a\0\n\x7fb"),
        (0..4096).map(|i| (i % 128) as u8 as char).collect(),
        "x".repeat(4096),
    ];
    let items: Vec<_> = texts
        .iter()
        .map(|title| Item { kind: ItemKind::Option, title: title.as_str(), enabled: true, selected: false })
        .collect();
    let expected =
        Menu::bounded(&items, Rect { x: 0.0, y: 0.0, width: 10.0, height: 10.0 }, 100.0, 100.0, |_| Category::Other)
            .unwrap();
    let input: Vec<_> =
        texts.iter().flat_map(|text| (text.len() as u16).to_le_bytes().into_iter().chain(text.bytes())).collect();
    let mut output = vec![0; texts.len() * 258];
    assert!(ascii_menu_title_wire(texts.len() as u64, &input, &mut output));
    for (record, item) in output.chunks_exact(258).zip(expected.items) {
        let count = u16::from_le_bytes(record[..2].try_into().unwrap()) as usize;
        assert_eq!(&record[2..2 + count], item.title.as_bytes());
        assert!(count <= 256);
    }
    for bytes in [&[2, 0, 65][..], &[1, 0, 255], &[0, 0, 1], &[0, 17]] {
        assert!(!ascii_menu_title_wire(1, bytes, &mut output[..258]));
    }
    assert!(!ascii_menu_title_wire(0, &[], &mut output));
    assert!(!ascii_menu_title_wire(257, &input, &mut output));
    assert!(!ascii_menu_title_wire(1, &[0, 0], &mut output[..257]));
}
