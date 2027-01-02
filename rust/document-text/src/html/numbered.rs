use super::element::Element;

/// Code viewers that number the lines with a list: the numbers are list markers, not part of the code.
/// Google Code Prettify (StackOverflow): `<ol class="linenums">` with `<li class="L0">` ... `L9`;
/// GeSHi (Pastebin and many wikis): `<li class="li1">` and `<li class="li2">` around `<div class="de1">`. The class
/// alone is not enough, because Notes, Pages and TextEdit name every list item `li1`.
pub(super) fn is_code_number(element: Element, classes: &[u8]) -> bool {
    classes.split(|byte| byte.is_ascii_whitespace()).any(|name| match element {
        Element::Ol => name == b"linenums",
        _ => matches!(name, [b'L', b'0'..=b'9']),
    })
}

pub(super) fn is_geshi_line(classes: &[u8], content: &[u8]) -> bool {
    content.trim_ascii_start().starts_with(b"<div class=\"de")
        && classes.split(|byte| byte.is_ascii_whitespace()).any(|name| name == b"li1" || name == b"li2")
}
