use telegram_plugin_composer::{choice_wire, resolve_choice, Choice, Rgb, Slot};

fn packet(colors: [Option<Rgb>; 3], samples: &[Rgb]) -> Vec<u8> {
    let mut input = Vec::new();
    for color in colors {
        input.push(u8::from(color.is_some()));
        for value in color.unwrap_or(Rgb([0.; 3])).0 { input.extend(value.to_le_bytes()); }
    }
    for sample in samples { for value in sample.0 { input.extend(value.to_le_bytes()); } }
    input
}

#[test]
fn choice_packet_preserves_custom_identity_and_refuses_malformed_input() {
    let white = Rgb([1.; 3]);
    let dark = Rgb([0.; 3]);
    let slot = Slot { text: Some(white), ..Slot::default() };
    assert_eq!(resolve_choice(&slot, &[dark]), Choice::CustomDark);
    let mut result = [255];
    let input = packet([Some(white), None, None], &[dark]);
    assert!(choice_wire(&input, &mut result));
    assert_eq!(result, [3]);
    assert!(!choice_wire(&input[..input.len()-1], &mut result));
    assert!(!choice_wire(&input, &mut []));
    let mut invalid = input.clone(); invalid[25] = 2;
    assert!(choice_wire(&invalid, &mut result));
    assert_eq!(result, [1]);
    invalid[25] = 9;
    assert!(!choice_wire(&invalid, &mut result));
    let input = packet([None, None, None], &[]);
    assert!(choice_wire(&input, &mut result));
    assert_eq!(result, [0]);
}
