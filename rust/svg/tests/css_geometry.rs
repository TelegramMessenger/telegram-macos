use telegram_svg::color::ColorPicture;

fn painted(style: &str, body: &str) -> Vec<u8> {
    let text = format!("<svg xmlns='http://www.w3.org/2000/svg' width='40' height='40'><style>{style}</style>{body}</svg>");
    let picture = ColorPicture::read(text.into_bytes()).expect("a picture");
    picture.image(1.0).expect("an image").pixels
}

fn shape(body: &str) -> Vec<u8> {
    painted("", body)
}

#[test]
fn css_sets_the_shape_of_a_rectangle_a_circle_and_an_ellipse() {
    let rectangle = shape("<rect x='5' y='6' width='20' height='10' rx='3' ry='3'/>");
    assert_eq!(painted(".a{x:5px;y:6px;width:20px;height:10px;rx:3px;ry:3px}", "<rect class='a'/>"), rectangle);
    assert_eq!(shape("<rect style='x:5px;y:6px;width:20px;height:10px;rx:3px;ry:3px'/>"), rectangle);
    let circle = shape("<circle cx='20' cy='20' r='10'/>");
    assert_eq!(painted(".a{cx:20px;cy:20px;r:10px}", "<circle class='a'/>"), circle);
    let ellipse = shape("<ellipse cx='20' cy='20' rx='15' ry='8'/>");
    assert_eq!(painted(".a{cx:50%;cy:50%;rx:15;ry:8}", "<ellipse class='a'/>"), ellipse);
}

#[test]
fn css_wins_over_the_attribute_and_a_value_that_is_not_a_length_does_not() {
    let wide = shape("<rect width='30' height='10'/>");
    assert_eq!(painted(".a{width:30px}", "<rect class='a' width='10' height='10'/>"), wide);
    for value in ["auto", "abc", "-5px", "calc(1px + 2px)", "3rem", "inherit"] {
        let style = format!(".a{{width:{value}}}");
        assert_eq!(painted(&style, "<rect class='a' width='30' height='10'/>"), wide, "{value}");
    }
}

#[test]
fn a_width_or_height_without_a_unit_in_a_style_sheet_keeps_the_attribute() {
    let small = shape("<rect width='10' height='10'/>");
    let wide = shape("<rect width='30' height='20'/>");
    assert_eq!(painted(".a{width:30;height:20}", "<rect class='a' width='10' height='10'/>"), small);
    assert_eq!(painted(".a{width:30;height:20}", "<rect class='a'/>"), shape(""));
    assert_eq!(painted(".a{width:0}", "<rect class='a' width='10' height='10'/>"), shape(""));
    assert_eq!(shape("<rect style='width:30;height:20' width='10' height='10'/>"), wide);
    assert_eq!(painted(".a{x:5;y:6}", "<rect class='a' width='10' height='10'/>"), shape("<rect x='5' y='6' width='10' height='10'/>"));
}

#[test]
fn a_rule_of_an_ancestor_of_the_definitions_does_not_size_a_used_shape() {
    let body = "<defs class='o'><rect id='r' class='a'/></defs><use href='#r' x='5' y='5'/>";
    assert_eq!(painted(".o .a{width:20px;height:12px}", body), shape(""));
}

#[test]
fn a_number_that_a_browser_refuses_is_not_a_length() {
    let small = shape("<rect width='10' height='10'/>");
    for value in ["1.2.3px", "1+2px", "20.px", "++20px", ".px"] {
        let style = format!(".a{{width:{value}}}");
        assert_eq!(painted(&style, "<rect class='a' width='10' height='10'/>"), small, "{value}");
    }
}

#[test]
fn css_accepts_negative_coordinates_and_rejects_negative_sizes() {
    let shifted_rect = shape("<rect x='-5' y='-4' width='20' height='16'/>");
    assert_eq!(
        painted(".a{x:-5px;y:-4px}", "<rect class='a' x='10' y='10' width='20' height='16'/>"),
        shifted_rect
    );
    assert_eq!(
        shape("<rect style='x:-5px;y:-4px' x='10' y='10' width='20' height='16'/>"),
        shifted_rect
    );
    assert_eq!(
        painted(".a{x:-12.5%;y:-10%}", "<rect class='a' x='10' y='10' width='20' height='16'/>"),
        shifted_rect
    );
    assert_eq!(
        shape("<rect style='x:-5;y:-4' x='10' y='10' width='20' height='16'/>"),
        shifted_rect
    );

    let shifted_circle = shape("<circle cx='-5' cy='-4' r='16'/>");
    assert_eq!(
        painted(".a{cx:-5px;cy:-4px}", "<circle class='a' cx='20' cy='20' r='16'/>"),
        shifted_circle
    );
    assert_eq!(
        shape("<circle style='cx:-5px;cy:-4px' cx='20' cy='20' r='16'/>"),
        shifted_circle
    );

    let rect = shape("<rect x='10' y='10' width='20' height='16'/>");
    for value in ["--5px", "-+5px", "+-5px", "1-2px", "-px", "-.px"] {
        let style = format!(".a{{x:{value}}}");
        assert_eq!(painted(&style, "<rect class='a' x='10' y='10' width='20' height='16'/>"), rect, "{value}");
    }

    let circle = shape("<circle cx='20' cy='20' r='10'/>");
    assert_eq!(painted(".a{r:-5px}", "<circle class='a' cx='20' cy='20' r='10'/>"), circle);
    let rounded = shape("<rect x='5' y='6' width='20' height='12' rx='4' ry='4'/>");
    for property in ["rx", "ry", "width", "height"] {
        let style = format!(".a{{{property}:-5px}}");
        assert_eq!(
            painted(&style, "<rect class='a' x='5' y='6' width='20' height='12' rx='4' ry='4'/>"),
            rounded,
            "{property}"
        );
    }
}
