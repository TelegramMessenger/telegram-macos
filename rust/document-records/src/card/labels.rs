use crate::card::property::Property;
use crate::links::{host, percent_decoded};
use crate::signs::{each, lower, split_once, starts_with};
use std::borrow::Cow;

const HOME: &str = "_$!<Home>!$_";
const WORK: &str = "_$!<Work>!$_";
const OTHER: &str = "_$!<Other>!$_";
const HOME_PAGE: &str = "_$!<HomePage>!$_";
const HIDDEN_LINK: &str = "x-apple:";

pub(super) fn v21_type(label: &str, postal: bool) -> &str {
    let Some(custom) = label.strip_prefix("X-").or_else(|| label.strip_prefix("x-")) else { return label };
    if postal && custom.eq_ignore_ascii_case("OTHER") {
        return OTHER;
    }
    if !custom.is_empty() && custom.bytes().all(|byte| byte.is_ascii_alphanumeric() || byte == b'-') {
        return custom;
    }
    label
}

fn place<'a>(property: &Property<'a>) -> Option<&'a str> {
    let places = [("HOME", HOME), ("WORK", WORK), ("OTHER", OTHER)];
    places.into_iter().find(|(name, _)| property.has_type(name)).map(|(_, label)| label)
}

pub(crate) fn of_a_phone<'a>(property: &Property<'a>) -> &'a str {
    let has = |name| property.has_type(name);
    match () {
        _ if has("IPHONE") => "iPhone",
        _ if has("CELL") || has("MOBILE") => "_$!<Mobile>!$_",
        _ if has("PAGER") => "_$!<Pager>!$_",
        _ if has("MAIN") => "_$!<Main>!$_",
        _ if has("FAX") && has("HOME") => "_$!<HomeFAX>!$_",
        _ if has("FAX") && !has("WORK") && has("OTHER") => "_$!<OtherFAX>!$_",
        _ if has("FAX") => "_$!<WorkFAX>!$_",
        _ => place(property)
            .or_else(|| property.type_besides(&["VOICE", "PREF", "INTERNET", "VALUE", "TEXT"]))
            .unwrap_or_default(),
    }
}

pub(crate) fn of_an_address<'a>(property: &Property<'a>) -> &'a str {
    let (names, standard) = if property.name == "URL" {
        (&["INTERNET", "PREF", "HOMEPAGE"][..], HOME_PAGE)
    } else {
        (&["INTERNET", "PREF"][..], "")
    };
    place(property).or_else(|| property.type_besides(names)).unwrap_or(standard)
}

pub(crate) fn of_a_place<'a>(property: &Property<'a>) -> &'a str {
    match () {
        _ if place(property).is_none() && property.has_type("DOM") => "DOM",
        _ => {
            place(property).or_else(|| property.type_besides(&["POSTAL", "PARCEL", "INTL", "PREF"])).unwrap_or_default()
        }
    }
}

pub(crate) fn profile<'a>(value: Cow<'a, str>, property: &Property<'a>) -> (Cow<'a, str>, Cow<'a, str>) {
    let named = property.parameter("X-SERVICE-TYPE").or_else(|| property.parameter("SERVICE-TYPE"));
    let service = named.or_else(|| property.type_besides(&["PREF"])).unwrap_or_default();
    let is_hidden = starts_with(&value, HIDDEN_LINK);
    let service = match &*lower(service) {
        "twitter" => "Twitter".into(),
        "facebook" => "Facebook".into(),
        "linkedin" => "LinkedIn".into(),
        "" if is_hidden => "".into(),
        "" => each(value.clone(), |value| {
            each(host(value).unwrap_or_default(), |host| {
                if starts_with(host, "www.") { host[4..].into() } else { host.into() }
            })
        }),
        _ => service.into(),
    };
    let value = if is_hidden { each(value, |value| percent_decoded(&value[HIDDEN_LINK.len()..])) } else { value };
    (service, value)
}

fn known_service(service: &str) -> Cow<'_, str> {
    match &*lower(service) {
        "skype" => "Skype".into(),
        "xmpp" | "jabber" => "Jabber".into(),
        "aim" => "AIM".into(),
        "telegram" => "Telegram".into(),
        "icq" => "ICQ".into(),
        "msnim" => "MSN".into(),
        "ymsgr" => "Yahoo".into(),
        "gtalk" => "GoogleTalk".into(),
        "qq" => "QQ".into(),
        "matrix" => "Matrix".into(),
        "sip" => "SIP".into(),
        _ => service.into(),
    }
}

pub(crate) fn messenger<'a>(
    name: &str,
    value: impl FnOnce() -> Cow<'a, str>,
    property: &Property<'a>,
) -> Option<(Cow<'a, str>, Cow<'a, str>)> {
    let service = match name {
        "X-AIM" => "AIM",
        "X-JABBER" => "Jabber",
        "X-ICQ" => "ICQ",
        "X-GADUGADU" => "GaduGadu",
        "X-GROUPWISE" => "GroupWise",
        "X-SKYPE" | "X-SKYPE-USERNAME" => "Skype",
        "X-MSN" => "MSN",
        "X-YAHOO" => "Yahoo",
        "X-GOOGLE-TALK" | "X-GOOGLE TALK" | "X-GTALK" => "GoogleTalk",
        "X-IRC" => "IRC",
        "X-SMS" => "SMS",
        "X-MEANWHILE" => "Meanwhile",
        "X-NETMEETING" => "NetMeeting",
        "X-QQ" => "QQ",
        "X-TWITTER" => "Twitter",
        "X-MATRIX" => "Matrix",
        "X-MS-IMADDRESS" => "IM",
        "X-SIP" => "SIP",
        "IMPP" => {
            let value = value();
            let service = match property.parameter("X-SERVICE-TYPE") {
                Some(service) => known_service(service),
                None => each(value.clone(), |value| {
                    split_once(value, b':').map_or("".into(), |(service, _)| known_service(service))
                }),
            };
            let user = each(value, |value| match split_once(value, b':') {
                Some((_, user)) if user.starts_with("//") => user.into(),
                Some((scheme, user))
                    if user.contains('%')
                        && matches!(&*lower(scheme), "xmpp" | "skype" | "aim" | "msnim" | "ymsgr" | "x-apple") =>
                {
                    percent_decoded(user)
                }
                Some((_, user)) => user.into(),
                None => value.into(),
            });
            return Some((service, user));
        }
        _ => return None,
    };
    Some((service.into(), value()))
}
