use std::borrow::Cow;
use std::collections::BTreeMap;

const SCALED: &[(&str, i64)] = &[
    ("pageInset", 20),
    ("rowInset", 14),
    ("headerInset", 34),
    ("sectionGap", 20),
    ("listRowHeight", 40),
    ("cardCornerRadius", 20),
    ("pickerRowHeight", 42),
    ("pickerRowPhoto", 32),
    ("pickerRowInset", 10),
    ("menuIconGap", 6),
    ("tooltipPadH", 12),
    ("tooltipPadV", 6),
    ("profileCardWidth", 674),
    ("profileCardRadius", 26),
];

const FIXED: &[(&str, i64)] = &[
    ("tooltipGap", 4),
    ("tooltipEdge", 10),
    ("modalHeaderHeight", 56),
    ("modalFooterHeight", 60),
    ("alertWidth", 280),
    ("alertOptionsWidth", 350),
    ("profileValueLeading", 14),
    ("profileValueSize", 0),
    ("profileColoredBody", 1),
    ("profileCompactHeader", 0),
    ("profileAvatarSize", 120),
    ("profileMediaList", 0),
    ("profileFieldLayout", 0),
    ("profileGiftGlass", 1),
    ("walletCardFlight", 0),
    ("giftDetailWidth", 0),
    ("modalCloseTrailing", 0),
    ("toastMeasureInWindow", 0),
    ("chatStackBack", 0),
    ("messageMenuLayout", 0),
    ("compactPlayer", 0),
    ("storyFilesFirst", 0),
    ("chatDateCalendar", 0),
    ("datePillFullWidth", 0),
    ("messageShareAlways", 0),
    ("folderSettingsLayout", 0),
    ("proxySettingsLayout", 0),
    ("languagePackLayout", 0),
    ("accountInfoLayout", 0),
    ("dataStorageLayout", 0),
    ("notificationSettingsLayout", 0),
    ("mediaSendDialog", 0),
];

pub fn styled_prelude<'a>(source: &'a str, tokens: &BTreeMap<String, i64>) -> Cow<'a, str> {
    if tokens.is_empty() {
        return source.into();
    }
    let density = tokens.get("density").copied().unwrap_or(100).clamp(80, 125);
    let mut changes = BTreeMap::new();
    for &(name, default) in SCALED {
        let value = tokens.get(name).copied().unwrap_or((default * density + 50) / 100);
        if value != default {
            changes.insert(name, (default.to_string(), value));
        }
    }
    for &(name, default) in FIXED {
        if let Some(&value) = tokens.get(name)
            && value != default
        {
            changes.insert(name, (default.to_string(), value));
        }
    }
    if let Some(&value) = tokens.get("infoInset") {
        changes.insert("infoInset", ("pageInset".to_owned(), value));
    }
    if changes.is_empty() {
        return source.into();
    }
    let mut output = String::new();
    let mut cursor = 0;
    for (offset, _) in source.match_indices("let ") {
        let start = offset + 4;
        let rest = &source[start..];
        let Some((name, suffix)) = rest.split_once(' ') else { continue };
        let Some((old, new)) = changes.get(name) else { continue };
        let Some(value) = suffix.strip_prefix("= ") else { continue };
        if value.strip_prefix(old).is_some_and(|tail| tail.starts_with('\n')) {
            if cursor == 0 {
                output.reserve(source.len());
            }
            let at = source.len() - value.len();
            output.push_str(&source[cursor..at]);
            output.push_str(&new.to_string());
            cursor = at + old.len();
        }
    }
    if cursor == 0 {
        return source.into();
    }
    output.push_str(&source[cursor..]);
    Cow::Owned(output)
}
