use loom_bridge::{LoomBridgeAnswer, bytes};
use telegram_windows_clipboard as clipboard;

pub fn read_unicode(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| Some(clipboard::decode_unicode(input)?.into_bytes()))
}

pub fn read_ansi(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| Some(clipboard::decode_ansi(input)?.into_owned().into_bytes()))
}

pub fn write_html(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if input.len() > clipboard::MAX_TEXT_BYTES {
            return None;
        }
        Some(clipboard::encode_html(std::str::from_utf8(input).ok()?))
    })
}

pub fn html_range(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    if output.len() != 8 {
        return false;
    }
    let Some(html) = clipboard::decode_html(input) else {
        return false;
    };
    let start = html.as_ptr().addr() - input.as_ptr().addr();
    let end = start + html.len();
    output[..4].copy_from_slice(&(start as u32).to_le_bytes());
    output[4..].copy_from_slice(&(end as u32).to_le_bytes());
    true
}

fn file_data(input: &[u8]) -> Option<Vec<u8>> {
    if input.len() > clipboard::MAX_PAYLOAD_BYTES {
        return None;
    }
    let paths = std::str::from_utf8(input.strip_suffix(&[0])?).ok()?;
    let data = clipboard::encode_files(paths.split('\0')).unwrap_or_default();
    (data.len() <= clipboard::MAX_PAYLOAD_BYTES).then_some(data)
}

pub fn write_files(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| file_data(input))
}

pub fn read_files(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let paths = clipboard::decode_files(input);
        (!paths.is_empty()).then(|| paths.join("\0").into_bytes())
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn html_range_counts_bytes_and_excludes_padding() {
        let mut range = [0; 8];
        let input = clipboard::encode_html("🙂");
        assert!(!html_range(0, &input, &mut range[..7]));
        assert!(html_range(0, &input, &mut range));
        assert_eq!(range, [139, 0, 0, 0, 143, 0, 0, 0]);
        assert!(html_range(0, b"abc\0\0", &mut range));
        assert_eq!(range, [0, 0, 0, 0, 3, 0, 0, 0]);
    }

    #[test]
    fn distinguish_filtered_files_from_an_incomplete_transfer() {
        assert_eq!(file_data(b"C:\\NUL\0"), Some(Vec::new()));
        assert_eq!(file_data(b"C:\\a\0D:\\b"), None);
        assert_eq!(file_data(b"C:\\a\0D:\\\xff\0"), None);
        let data = file_data(b"C:\\a\0C:\\NUL\0D:\\b\0").unwrap();
        assert_eq!(clipboard::decode_files(&data), ["C:\\a", "D:\\b"]);
    }
}
