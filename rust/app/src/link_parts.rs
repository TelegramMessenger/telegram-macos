use loom_bridge::{LoomBridgeAnswer, border, bytes};
use telegram_link_parts::{
    Address, Options, Query, encode_address, encode_link, encode_query, fields, outside_address, scheme_link,
    telegram_address, web_link, without_subdomain,
};

border! {
    answer telegram_link_parts = run;
    answer telegram_link_query = run_query;
}

pub(crate) fn run(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let has = |bit: u32| id >> bit & 1 == 1;
        let options = Options {
            has_context: has(0),
            has_open_info: has(1),
            has_source: has(2),
        };
        if has(4) {
            return Some(encode_address(&telegram_address(fields(input)?.first().copied()??)));
        }
        if has(5) {
            let [Some(link), host, scheme] = fields(input)?[..] else { return None };
            return Some(encode_address(&without_subdomain(link, host, scheme.is_some()).unwrap_or_else(|| link.to_owned())));
        }
        if has(6) {
            let parts = fields(input)?;
            let (&[scheme, host, path, bare], items) = parts.split_first_chunk::<4>()?;
            let items = items.chunks_exact(2).filter_map(|item| Some((item[0]?, item[1]))).collect();
            let address = Address { scheme, host, path: path?, is_bare: bare.is_some(), items };
            return address.link(options, has(7)).as_ref().map(encode_link);
        }
        let address = std::str::from_utf8(input).ok()?;
        if has(3) {
            return Some(outside_address(address).into_bytes());
        }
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
