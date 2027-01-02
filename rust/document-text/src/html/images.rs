use super::tags::attribute;

const LONGEST_FORMULA: usize = 2_000;
const STYLES: [&str; 3] = ["{\\displaystyle ", "{\\textstyle ", "{\\scriptstyle "];

/// Wikipedia draws a formula as a picture whose alt text is the TeX source wrapped as `{\displaystyle ...}`.
pub(super) fn formula(tag: &[u8], alt: &[u8]) -> Option<String> {
    let classes = attribute(tag, b"class")?;
    let is_fallback =
        classes.split(|byte| byte.is_ascii_whitespace()).any(|name| name.starts_with(b"mwe-math-fallback"));
    if !is_fallback || alt.len() > LONGEST_FORMULA {
        return None;
    }
    let alt = str::from_utf8(alt).ok()?.trim();
    let inner = STYLES.iter().find_map(|style| alt.strip_prefix(style)).and_then(|rest| rest.strip_suffix('}'));
    let formula = inner.unwrap_or(alt).trim();
    (!formula.is_empty()).then(|| formula.split_whitespace().collect::<Vec<_>>().join(" "))
}
