use telegram_proxy_rules::*;

fn text(hex: &str) -> String {
    let bytes = (0..hex.len() / 2).map(|at| u8::from_str_radix(&hex[2 * at..2 * at + 2], 16).unwrap_or_default());
    String::from_utf8(bytes.collect()).unwrap_or_default()
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn described(endpoint: Option<Endpoint>) -> String {
    endpoint.map_or("-".into(), |endpoint| format!("{} {}", hex(endpoint.host.as_bytes()), endpoint.port))
}

pub fn work(line: &str) -> Box<dyn Fn() -> String> {
    let fields: Vec<&str> = line.split('\t').collect();
    match fields[0] {
        "b" => {
            let (scheme, host, list) = (text(fields[1]), text(fields[2]), text(fields[5]));
            let style = if fields[4] == "w" { Style::Windows } else { Style::Environment };
            let port = fields[3].parse().ok();
            Box::new(move || {
                let target = Target { scheme: &scheme, host: &host, port };
                bypasses(target, &list, style).map_or("refused".into(), |answer| answer.to_string())
            })
        }
        "p" => {
            let (scheme, raw) = (text(fields[1]), text(fields[2]));
            Box::new(move || match parse_proxy_string(&raw, &scheme) {
                Err(Refused) => "refused".into(),
                Ok(Resolution::Direct) => "direct".into(),
                Ok(Resolution::Unavailable) => "unavailable".into(),
                Ok(Resolution::Socks5(endpoint)) => format!("socks {}", described(Some(endpoint))),
                Ok(Resolution::Http(endpoint)) => format!("http {}", described(Some(endpoint))),
            })
        }
        "e" => {
            let (value, needs, is_http) = (text(fields[3]), fields[2] == "1", fields[1] == "h");
            Box::new(move || {
                let endpoint = if is_http { http_endpoint(&value, needs) } else { socks_endpoint(&value, needs) };
                match (endpoint, strip_user_info(&value)) {
                    (Ok(endpoint), Ok(stripped)) => format!("{} {}", described(endpoint), hex(stripped.as_bytes())),
                    _ => "refused".into(),
                }
            })
        }
        _ => {
            let value = text(fields[1]);
            Box::new(move || {
                let bytes = ip_bytes(&value).map_or("-".into(), |bytes| hex(&bytes));
                let network = cidr(&value).map_or("-".into(), |(bytes, prefix)| format!("{} {prefix}", hex(&bytes)));
                format!("{bytes} {network}")
            })
        }
    }
}
