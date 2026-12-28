#![forbid(unsafe_code)]

use xkb_rules::{Error, Registry};

#[test]
fn attributes_and_non_ascii_names_leave_the_path_intact() {
    let rules = "<xkbConfigRegistry><layoutList><layout><описание/><configItem id='1'><name>de</name><languageList><iso639Id>deu</iso639Id></languageList></configItem></layout></layoutList></xkbConfigRegistry>";
    let parsed = Registry::parse(rules.as_bytes()).unwrap();
    assert_eq!(parsed.languages("de"), ["de"]);
    let broken = rules.replace("<описание/>", "<имя></имена>");
    assert_eq!(Registry::parse(broken.as_bytes()).unwrap_err(), Error::InvalidXml);
}
