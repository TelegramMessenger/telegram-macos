use loom_bridge::{LoomBridgeAnswer, bytes};

fn encode(input: &[u8]) -> Option<Vec<u8>> {
    let entries = xkb_rules::parse_ordered(input).ok()?;
    let mut output = Vec::new();
    for (name, codes) in entries {
        output.extend_from_slice(name.as_bytes());
        for code in codes {
            output.push(0xFF);
            output.extend_from_slice(code.as_bytes());
        }
        output.push(0xFE);
    }
    Some(output)
}

fn parse(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| (id == 0).then(|| encode(input)).flatten())
}

loom_bridge::border! { answer telegram_xkb_rules_parse = parse; }

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ordered_records_include_empty_languages_and_repeated_layouts() {
        let xml = b"<xkbConfigRegistry><layoutList><layout><configItem><name>us</name><languageList><iso639Id>eng</iso639Id></languageList></configItem><configItem><name>us</name></configItem></layout></layoutList></xkbConfigRegistry>";
        assert_eq!(encode(xml).unwrap(), b"us\xFFen\xFEus\xFE");
        assert!(encode(&xml[..xml.len() - 1]).is_none());
        assert!(encode(b"<rules/>").is_none());
    }
}
