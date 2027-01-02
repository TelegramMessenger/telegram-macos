/// First and last presentation form of each Arabic letter, with the letters they stand for.
const FORMS: &[(u32, u32, &str)] = &[
    (0xfb50, 0xfb51, "\u{671}"),
    (0xfb56, 0xfb59, "\u{67e}"),
    (0xfb66, 0xfb69, "\u{679}"),
    (0xfb7a, 0xfb7d, "\u{686}"),
    (0xfb88, 0xfb89, "\u{688}"),
    (0xfb8a, 0xfb8b, "\u{698}"),
    (0xfb8c, 0xfb8d, "\u{691}"),
    (0xfb8e, 0xfb91, "\u{6a9}"),
    (0xfb92, 0xfb95, "\u{6af}"),
    (0xfbfc, 0xfbff, "\u{6cc}"),
    (0xfdf2, 0xfdf2, "\u{627}\u{644}\u{644}\u{647}"),
    (0xfe70, 0xfe71, "\u{64b}"),
    (0xfe72, 0xfe72, "\u{64c}"),
    (0xfe74, 0xfe74, "\u{64d}"),
    (0xfe76, 0xfe77, "\u{64e}"),
    (0xfe78, 0xfe79, "\u{64f}"),
    (0xfe7a, 0xfe7b, "\u{650}"),
    (0xfe7c, 0xfe7d, "\u{651}"),
    (0xfe7e, 0xfe7f, "\u{652}"),
    (0xfe80, 0xfe80, "\u{621}"),
    (0xfe81, 0xfe82, "\u{622}"),
    (0xfe83, 0xfe84, "\u{623}"),
    (0xfe85, 0xfe86, "\u{624}"),
    (0xfe87, 0xfe88, "\u{625}"),
    (0xfe89, 0xfe8c, "\u{626}"),
    (0xfe8d, 0xfe8e, "\u{627}"),
    (0xfe8f, 0xfe92, "\u{628}"),
    (0xfe93, 0xfe94, "\u{629}"),
    (0xfe95, 0xfe98, "\u{62a}"),
    (0xfe99, 0xfe9c, "\u{62b}"),
    (0xfe9d, 0xfea0, "\u{62c}"),
    (0xfea1, 0xfea4, "\u{62d}"),
    (0xfea5, 0xfea8, "\u{62e}"),
    (0xfea9, 0xfeaa, "\u{62f}"),
    (0xfeab, 0xfeac, "\u{630}"),
    (0xfead, 0xfeae, "\u{631}"),
    (0xfeaf, 0xfeb0, "\u{632}"),
    (0xfeb1, 0xfeb4, "\u{633}"),
    (0xfeb5, 0xfeb8, "\u{634}"),
    (0xfeb9, 0xfebc, "\u{635}"),
    (0xfebd, 0xfec0, "\u{636}"),
    (0xfec1, 0xfec4, "\u{637}"),
    (0xfec5, 0xfec8, "\u{638}"),
    (0xfec9, 0xfecc, "\u{639}"),
    (0xfecd, 0xfed0, "\u{63a}"),
    (0xfed1, 0xfed4, "\u{641}"),
    (0xfed5, 0xfed8, "\u{642}"),
    (0xfed9, 0xfedc, "\u{643}"),
    (0xfedd, 0xfee0, "\u{644}"),
    (0xfee1, 0xfee4, "\u{645}"),
    (0xfee5, 0xfee8, "\u{646}"),
    (0xfee9, 0xfeec, "\u{647}"),
    (0xfeed, 0xfeee, "\u{648}"),
    (0xfeef, 0xfef0, "\u{649}"),
    (0xfef1, 0xfef4, "\u{64a}"),
    (0xfef5, 0xfef6, "\u{644}\u{622}"),
    (0xfef7, 0xfef8, "\u{644}\u{623}"),
    (0xfef9, 0xfefa, "\u{644}\u{625}"),
    (0xfefb, 0xfefc, "\u{644}\u{627}"),
];

/// The text with every Arabic presentation form replaced by the letters it stands for.
pub(super) fn folded(text: &str) -> std::borrow::Cow<'_, str> {
    let find = |c: char| FORMS.iter().find(|&&(first, last, _)| (first..=last).contains(&u32::from(c)));
    if !text.chars().any(|c| u32::from(c) >= 0xfb50 && find(c).is_some()) {
        return text.into();
    }
    text.chars()
        .fold(String::new(), |mut out, c| {
            match find(c) {
                Some(&(_, _, base)) => out.push_str(base),
                None => out.push(c),
            }
            out
        })
        .into()
}
