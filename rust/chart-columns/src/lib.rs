#![forbid(unsafe_code)]

mod color;
mod json;
mod number;
mod text;

use json::Json;
use std::collections::HashMap;
use std::rc::Rc;
use telegram_characters::canonical;

const REFERENCE_DATE: f64 = 978_307_200.0;

#[derive(Debug, PartialEq)]
pub struct Series {
    pub name: Rc<str>,
    pub color: Rc<str>,
    pub values: Vec<f64>,
}

#[derive(Debug, PartialEq)]
pub struct Chart {
    pub x: Vec<f64>,
    pub series: Vec<Series>,
}

pub fn read(text: &str) -> Option<Chart> {
    read_as(text, cfg!(target_vendor = "apple"))
}

/// `read` with the answers of an Apple system (`apple`) or of another one, so that both are tested.
#[doc(hidden)]
pub fn read_as(text: &str, apple: bool) -> Option<Chart> {
    let root = json::parse(text.as_bytes(), apple)?;
    let Json::Array(columns) = root.get("columns")? else {
        return None;
    };
    let columns = columns
        .iter()
        .map(|column| match column {
            Json::Array(items) => Some(items.as_slice()),
            _ => None,
        })
        .collect::<Option<Vec<_>>>()?;
    let count = columns.first()?.len();
    let types = strings(root.get("types")?, |kind| canonical(kind).into_owned())?;
    let names = strings(root.get("names")?, |name| Rc::<str>::from(name))?;
    let colors = strings(root.get("colors")?, |literal| color::color(literal).map(Rc::<str>::from))?;
    if count <= 1 {
        return None;
    }
    let mut chart = Chart { x: Vec::new(), series: Vec::new() };
    for column in columns {
        if column.len() != count {
            return None;
        }
        let Some(Json::String(id)) = column.first() else {
            return None;
        };
        let id = canonical(id);
        let values = column.iter().skip(1);
        match types.get(id.as_ref())?.as_str() {
            "x" => {
                chart.x = values.map(|value| number(value).map(seconds)).collect::<Option<_>>()?;
            }
            "line" | "bar" | "area" | "step" => {
                let name = Rc::clone(names.get(id.as_ref())?);
                let color = Rc::clone(colors.get(id.as_ref())?.as_ref()?);
                let values = values.map(number).collect::<Option<_>>()?;
                chart.series.push(Series { name, color, values });
            }
            _ => return None,
        }
    }
    (!chart.x.is_empty() && !chart.series.is_empty()).then_some(chart)
}

fn strings<T>(value: &Json, read: impl Fn(&str) -> T) -> Option<HashMap<String, T>> {
    let Json::Object(pairs) = value else {
        return None;
    };
    pairs
        .iter()
        .map(|(key, value)| match value {
            Json::String(value) => Some((canonical(key).into_owned(), read(value))),
            _ => None,
        })
        .collect()
}

fn number(value: &Json) -> Option<f64> {
    match value {
        Json::Number(number) => number.cast(),
        Json::Bool(flag) => Some(f64::from(u8::from(*flag))),
        Json::String(text) => text::double(text).filter(|value| value.is_finite()),
        _ => None,
    }
}

fn seconds(value: f64) -> f64 {
    let stamp = if value < 24.0 { value } else { value / 1000.0 };
    stamp - REFERENCE_DATE + REFERENCE_DATE
}
