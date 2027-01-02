use telegram_document_text::html;

fn text(data: &str) -> String {
    let plain = html::read(data.as_bytes(), false, |_| false).unwrap();
    let sanitized = html::read(data.as_bytes(), true, |_| false).unwrap();
    assert_eq!(plain.text, sanitized.text);
    String::from_utf8(plain.text).unwrap()
}

#[test]
fn legend_of_a_fieldset_stands_on_its_own_line() {
    let data = "<form><fieldset><legend>Delivery</legend><label>Street</label> <input type=text> Main 1</fieldset>\
<fieldset><legend><b>Payment</b></legend>Card</fieldset></form>";
    assert_eq!(text(data), "Delivery\nStreet Main 1\nPayment\nCard\n");
}

#[test]
fn legend_without_a_fieldset_is_a_line_too() {
    assert_eq!(text("before<legend>Title</legend>after"), "before\nTitle\nafter");
}
