use telegram_canvas_editing::{Color, Tool, ToolSettings};

#[test]
fn settings_start_with_the_pen_and_the_color_and_size_of_each_tool() {
    let settings = ToolSettings::default();
    assert_eq!(settings.tool, Tool::Pen);
    assert_ne!(settings, ToolSettings::new(Tool::Marker));
    let colors = Tool::ALL.map(|tool| settings.state(tool).color.hex_string());
    assert_eq!(colors, ["FF453A", "FF8A00", "FFD60A", "34C759", "FFFFFF", "FFFFFF"]);
    assert_eq!(Tool::ALL.map(|tool| settings.state(tool).size), [0.23, 0.23, 0.75, 0.4, 0.5, 0.5]);
    assert_eq!(Tool::ALL.map(Tool::has_color), [true, true, true, true, false, false]);
    assert_eq!(Tool::ALL.map(Tool::filter_distance), [2.0, 2.0, 3.0, 3.0, 2.0, 2.0]);
}

#[test]
fn saved_tools_keep_their_numbers_and_the_order_of_their_values() {
    let mut saved = [None; 6];
    saved[0] = Some([0.1, 0.2, 0.3, 0.4, 0.5]);
    saved[5] = Some([1.0, 1.0, 1.0, 1.0, 0.75]);
    let settings = ToolSettings::saved(saved, 5);
    assert_eq!(settings.tool, Tool::Eraser);
    assert_eq!(settings.state(Tool::Pen).color, Color { red: 0.1, green: 0.2, blue: 0.3, alpha: 0.4 });
    assert_eq!((settings.state(Tool::Pen).size, settings.state(Tool::Eraser).size), (0.5, 0.75));
    assert_eq!(settings.state(Tool::Neon), Tool::Neon.default_state());
    assert_eq!(settings.saved_states()[0], [0.1, 0.2, 0.3, 0.4, 0.5]);
    assert_eq!(ToolSettings::saved(settings.saved_states().map(Some), 5), settings);
}

#[test]
fn damaged_values_fall_back_to_the_defaults_of_their_tool_only() {
    let mut saved = [None; 6];
    saved[3] = Some([0.0, 0.0, 0.0, 1.0, 7.0]);
    saved[4] = Some([0.0, 0.0, 0.0, 1.0, -7.0]);
    let settings = ToolSettings::saved(saved, 6);
    assert_eq!(settings.tool, Tool::Pen);
    for tool in [Tool::Pen, Tool::Arrow, Tool::Marker, Tool::Eraser] {
        assert_eq!(settings.state(tool), tool.default_state());
    }
    assert_eq!([settings.state(Tool::Neon).color, settings.state(Tool::Blur).color], [Color::BLACK; 2]);
    assert_eq!([settings.state(Tool::Neon).size, settings.state(Tool::Blur).size], [1.0, 0.0]);
    assert_eq!(ToolSettings::saved([None; 6], -1), ToolSettings::default());
}

#[test]
fn a_color_is_read_from_hex_rounded_and_clamped_for_hex_and_stored_by_component() {
    let color = Color::rgb(0x336699).with_alpha(0.5);
    assert_eq!([color.red, color.green, color.blue, color.alpha], [0.2, 0.4, 0.6, 0.5]);
    assert_eq!(color.with_alpha(1.0), Color::rgb(0x336699));
    assert_eq!(color.hex_string(), "336699");
    assert_eq!(Color { red: 1.4, green: -0.2, blue: 0.501, alpha: 1.0 }.hex_string(), "FF0080");
    assert_eq!(Color::rgb(0xff0000).lightness(), 0.2126);
    assert_eq!(Color::rgb(0x00ff00).lightness(), 0.7152);
    assert_eq!(Color::rgb(0x0000ff).lightness(), 0.0722);
}
