/// Classes of the line-number columns that code viewers draw beside the code. The numbers are not
/// part of the code, so a copy of the lines leaves them out (as the browser does with `user-select: none`).
const GUTTERS: [&[u8]; 9] = [
    b"blob-num",
    b"line_num",
    b"diff-line-num",
    b"lines-num",
    b"linenos",
    b"rouge-gutter",
    b"line-numbers-rows",
    b"hljs-ln-numbers",
    b"input_prompt",
];

pub(super) fn has_gutter_class(classes: &[u8]) -> bool {
    classes.split(|byte| byte.is_ascii_whitespace()).any(|name| GUTTERS.contains(&name))
}
