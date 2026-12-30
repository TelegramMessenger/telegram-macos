use telegram_file_rules::{Rules, suggested_name};

loom_bridge::border! {
    fill telegram_file_suggested_name = suggest;
}

fn suggestion(platform: u64, input: &[u8]) -> Option<String> {
    let rules = match platform {
        0 => Rules::Linux,
        1 => Rules::Windows,
        _ => return None,
    };
    let mut fields = input.split(|&byte| byte == 0xff).map(str::from_utf8);
    let name = fields.next()?.ok()?;
    let extensions = fields.collect::<Result<Vec<_>, _>>().ok()?;
    suggested_name(rules, name, &extensions)
}

fn suggest(platform: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(name) = suggestion(platform, input) else {
        return false;
    };
    let Some((bytes, rest)) = output.split_at_mut_checked(name.len()) else {
        return false;
    };
    let Some(end) = rest.first_mut() else {
        return false;
    };
    bytes.copy_from_slice(name.as_bytes());
    *end = 0;
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn fields_and_output_bounds() {
        let mut output = [0xaa; 10];
        assert!(suggest(1, b"CON\xffa\0b\xff.txt", &mut output));
        assert_eq!(&output[..9], b"_CON.txt\0");
        assert!(!suggest(1, b"CON\xfftxt", &mut output[..8]));
        assert!(suggest(0, b"a\0b\xff\xffpng", &mut output));
        assert_eq!(&output[..8], b"a_b.png\0");
        assert!(!suggest(2, b"a", &mut output));
        assert!(!suggest(0, b"a\xff\x80", &mut output));
        assert!(!suggest(0, b"", &mut output));
    }
}
