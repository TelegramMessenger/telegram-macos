use loom_bridge::{LoomBridgeAnswer, border, bytes};
use telegram_link_parts::{Options, Query, encode_link, encode_query, outside_address, scheme_link, web_link};

border! {
    answer telegram_link_parts = run;
    answer telegram_link_query = run_query;
}

pub(crate) fn run(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let address = std::str::from_utf8(input).ok()?;
        let has = |bit: u32| id >> bit & 1 == 1;
        if has(3) {
            return Some(outside_address(address).into_bytes());
        }
        let options = Options {
            has_context: has(0),
            has_open_info: has(1),
            has_source: has(2),
        };
        let link = match usize::try_from(id >> 8).ok()? {
            0 => scheme_link(address, options),
            length => web_link(address, address.len().checked_sub(length - 1)?, options),
        };
        link.as_ref().map(encode_link)
    })
}

pub(crate) fn run_query(is_form: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let address = std::str::from_utf8(input).ok()?;
        Some(encode_query(&Query::read(address, is_form == 1)))
    })
}
