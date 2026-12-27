#[path = "../tests/common/mod.rs"]
mod common;

use common::{dump, hex};
use std::io::{Read, Write};
use telegram_widget_wire::reply::{Reply, decode, encode};

fn hash(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xcbf2_9ce4_8422_2325, |hash, &byte| (hash ^ u64::from(byte)).wrapping_mul(0x100_0000_01b3))
}

fn built(spec: &[u8]) -> Reply {
    let n: Vec<i64> = std::str::from_utf8(spec).unwrap().split(' ').map(|n| n.parse().unwrap()).collect();
    let text = |length: i64| (length >= 0).then(|| "a".repeat(length as usize));
    let numbers = |count: i64| (count >= 0).then(|| (0..count).map(|i| i * -7).collect());
    Reply {
        text: text(n[0]),
        stopped: text(n[1]),
        canvas_ids: numbers(n[2]),
        canvas_keys: numbers(n[3]),
        nodes: n[2] - n[3],
        cpu_ms: n[0] as f64 / 3.0,
        diagnostics: (0..n[4]).map(|_| vec!["b".repeat(n[6] as usize); n[5] as usize]).collect(),
    }
}

fn main() {
    let mut input = Vec::new();
    std::io::stdin().read_to_end(&mut input).unwrap();
    let mut out = std::io::BufWriter::new(std::io::stdout().lock());
    let mut rest = &input[..];
    while let Some((head, tail)) = rest.split_first_chunk::<9>() {
        let length = u32::from_le_bytes([head[1], head[2], head[3], head[4]]) as usize;
        let maximum = u32::from_le_bytes([head[5], head[6], head[7], head[8]]) as usize;
        let (payload, tail) = tail.split_at(length);
        rest = tail;
        if head[0] == b'd' {
            match decode(payload, maximum) {
                Some(reply) => writeln!(out, "{} {}", dump(&reply), hex(&encode(&reply))),
                None => writeln!(out, "none"),
            }
        } else {
            let bytes = encode(&built(payload));
            writeln!(out, "{} {:x}", bytes.len(), hash(&bytes))
        }
        .unwrap();
    }
}
