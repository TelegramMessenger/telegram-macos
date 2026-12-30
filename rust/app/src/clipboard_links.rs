use loom_bridge::{LoomBridgeAnswer, bytes};
use telegram_clipboard_links::{Link, read as read_links};

pub fn read(format: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if format > 1 {
            return None;
        }
        let mut output = Vec::with_capacity(input.len());
        read_links(input, format == 1, |link| {
            let (kind, text) = match link {
                Link::File(path, directory) => (u8::from(directory), path),
                Link::Web { ref url, .. } => (2, url.as_str()),
            };
            output.push(kind);
            output.extend_from_slice(text.as_bytes());
            output.push(0xff);
        });
        Some(output)
    })
}
