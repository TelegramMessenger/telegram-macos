use loom_bridge::{LoomBridgeAnswer, border, bytes};
use std::str;
use telegram_chart_columns::read;

border! {
    answer telegram_chart_columns_read = read_chart;
}

fn push_bytes(out: &mut Vec<u8>, data: &[u8]) -> Option<()> {
    let len = u32::try_from(data.len()).ok()?;
    out.extend_from_slice(&len.to_le_bytes());
    out.extend_from_slice(data);
    Some(())
}

pub fn read_chart(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let text = str::from_utf8(input).ok()?;
        let chart = read(text)?;
        let point_count = u32::try_from(chart.x.len()).ok()?;
        let series_count = u32::try_from(chart.series.len()).ok()?;
        let mut out = Vec::with_capacity(
            8usize
                .checked_add(chart.x.len().checked_mul(8)?)?
                .checked_add(chart.series.len().checked_mul(chart.x.len().checked_mul(8)?.checked_add(32)?)?)?,
        );
        out.extend_from_slice(&point_count.to_le_bytes());
        out.extend_from_slice(&series_count.to_le_bytes());
        for value in &chart.x {
            out.extend_from_slice(&value.to_le_bytes());
        }
        for series in &chart.series {
            if series.values.len() != chart.x.len() {
                return None;
            }
            push_bytes(&mut out, series.name.as_bytes())?;
            push_bytes(&mut out, series.color.as_bytes())?;
            for value in &series.values {
                out.extend_from_slice(&value.to_le_bytes());
            }
        }
        Some(out)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use loom_bridge::find;

    fn answer_id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        if !text.ends_with("state: 0 }") {
            return None;
        }
        text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()
    }

    #[test]
    fn chart_columns_border_reads_and_refuses_invalid() {
        let json = r#"{"columns":[["x",0,23],["a",10,20]],"types":{"x":"x","a":"line"},"names":{"a":"Views"},"colors":{"a":"red#000000"}}"#;
        let id = answer_id(read_chart(0, json.as_bytes())).unwrap();
        let data = find::<Vec<u8>>(id).unwrap();
        assert_eq!(u32::from_le_bytes(data[0..4].try_into().unwrap()), 2);
        assert_eq!(u32::from_le_bytes(data[4..8].try_into().unwrap()), 1);
        assert_eq!(f64::from_le_bytes(data[8..16].try_into().unwrap()), 0.0);
        assert_eq!(f64::from_le_bytes(data[16..24].try_into().unwrap()), 23.0);
        assert!(answer_id(read_chart(0, b"")).is_none());
        assert!(answer_id(read_chart(0, &[0xff])).is_none());
        assert!(answer_id(read_chart(0, b"{}")).is_none());
    }
}
