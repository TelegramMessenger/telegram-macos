use telegram_document_text::html;

fn text(data: &str) -> String {
    let plain = html::read(data.as_bytes(), false, |_| false).unwrap();
    let sanitized = html::read(data.as_bytes(), true, |_| false).unwrap();
    assert_eq!(plain.text, sanitized.text);
    String::from_utf8(plain.text).unwrap()
}

#[test]
fn a_select_with_a_chosen_option_pastes_only_that_option() {
    assert_eq!(text("<p>Size: <select><option>S<option selected>M<option>L</select> ok</p>"), "Size: M ok\n");
    let closed = r#"<label>Country</label> <select name="c"><option value="de">Germany</option><option value="fr" selected="selected">France</option></select>"#;
    assert_eq!(text(closed), "Country France");
    assert_eq!(text("<select><option selected>A<option selected>B<option>C</select>"), "B");
}

#[test]
fn groups_and_second_selects_count_their_own_options() {
    let data =
        "<select><optgroup label=g><option>a<option selected>b</optgroup></select> <select><option>c<option>d</select>";
    assert_eq!(text(data), "b cd");
    assert_eq!(text("<select><option selected>x</select><p>after <option>y</p>"), "x\nafter y\n");
}

#[test]
fn a_select_without_a_chosen_option_is_left_as_before() {
    assert_eq!(text("<p>x <select><option>o1<option>o2</select> y</p>"), "x o1o2 y\n");
}
