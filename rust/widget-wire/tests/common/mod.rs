use telegram_widget_wire::reply::Reply;

pub fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

pub fn dump(reply: &Reply) -> String {
    let text = |t: &Option<String>| t.as_ref().map_or("-".into(), |t| format!("+{}", hex(t.as_bytes())));
    let numbers = |n: &Option<Vec<i64>>| {
        n.as_ref().map_or("-".into(), |n| format!("+{}", n.iter().map(i64::to_string).collect::<Vec<_>>().join(",")))
    };
    let diagnostics: String = reply
        .diagnostics
        .iter()
        .map(|d| format!("[{}]", d.iter().map(|f| format!("+{}", hex(f.as_bytes()))).collect::<Vec<_>>().join(",")))
        .collect();
    format!(
        "{} {} {} {} {} {} {diagnostics}",
        text(&reply.text),
        numbers(&reply.canvas_ids),
        numbers(&reply.canvas_keys),
        reply.nodes,
        text(&reply.stopped),
        reply.cpu_ms.to_bits()
    )
}
