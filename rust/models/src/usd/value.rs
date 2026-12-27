use super::symbols::Sym;
use std::rc::Rc;

#[derive(Clone, Debug, PartialEq)]
pub enum Numbers {
    F32(Vec<f32>),
    F64(Vec<f64>),
    I32(Vec<i32>),
}

impl Numbers {
    pub fn len(&self) -> usize {
        match self {
            Numbers::F32(values) => values.len(),
            Numbers::F64(values) => values.len(),
            Numbers::I32(values) => values.len(),
        }
    }

    pub fn is_empty(&self) -> bool {
        self.len() == 0
    }

    pub fn get(&self, index: usize) -> f64 {
        match self {
            Numbers::F32(values) => f64::from(values[index]),
            Numbers::F64(values) => values[index],
            Numbers::I32(values) => f64::from(values[index]),
        }
    }

    pub fn get_f32(&self, index: usize) -> f32 {
        match self {
            Numbers::F32(values) => values[index],
            Numbers::F64(values) => values[index] as f32,
            Numbers::I32(values) => values[index] as f32,
        }
    }

    pub fn get_int(&self, index: usize) -> i64 {
        match self {
            Numbers::I32(values) => i64::from(values[index]),
            other => exact_int(other.get(index)),
        }
    }
}

pub fn exact_int(value: f64) -> i64 {
    if value.is_finite() && value.fract() == 0.0 && (i64::MIN as f64..-(i64::MIN as f64)).contains(&value) {
        value as i64
    } else {
        -1
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Reference {
    pub asset: Sym,
    pub prim_path: Sym,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Value {
    None,
    Bool(bool),
    Number(f64),
    Str(Sym),
    Asset(Sym),
    Numbers(Numbers, usize),
    Strings(Vec<Sym>),
    References(Vec<Reference>),
    Dictionary(Vec<(Sym, Rc<Value>)>),
}

impl Value {
    pub fn count(&self) -> usize {
        match self {
            Value::Numbers(values, _) => values.len(),
            Value::Strings(values) => values.len(),
            Value::References(values) => values.len(),
            Value::Dictionary(values) => values.len(),
            _ => 1,
        }
    }

    pub fn double(&self) -> Option<f64> {
        match self {
            Value::Number(value) => Some(*value),
            Value::Bool(value) => Some(if *value { 1.0 } else { 0.0 }),
            Value::Numbers(values, _) if values.len() == 1 => Some(values.get(0)),
            _ => None,
        }
    }

    pub fn text(&self) -> Option<Sym> {
        match self {
            Value::Str(value) | Value::Asset(value) => Some(*value),
            Value::Strings(values) => values.first().copied(),
            _ => None,
        }
    }

    pub fn names(&self) -> &[Sym] {
        match self {
            Value::Strings(values) => values,
            Value::Str(value) => std::slice::from_ref(value),
            _ => &[],
        }
    }

    pub fn numbers(&self) -> Option<Numbers> {
        match self {
            Value::Numbers(values, _) => Some(values.clone()),
            Value::Number(value) => Some(Numbers::F64(vec![*value])),
            _ => None,
        }
    }

    pub fn number_values(&self) -> Option<NumberView<'_>> {
        match self {
            Value::Numbers(values, _) => Some(NumberView::Borrowed(values)),
            Value::Number(value) => Some(NumberView::Single([*value])),
            _ => None,
        }
    }
}

pub enum NumberView<'a> {
    Borrowed(&'a Numbers),
    Single([f64; 1]),
}

impl NumberView<'_> {
    pub fn len(&self) -> usize {
        match self {
            NumberView::Borrowed(values) => values.len(),
            NumberView::Single(_) => 1,
        }
    }

    pub fn get(&self, index: usize) -> f64 {
        match self {
            NumberView::Borrowed(values) => values.get(index),
            NumberView::Single(values) => values[index],
        }
    }

    pub fn get_f32(&self, index: usize) -> f32 {
        match self {
            NumberView::Borrowed(values) => values.get_f32(index),
            NumberView::Single(values) => values[index] as f32,
        }
    }

    pub fn part<const WIDTH: usize>(&self, start: usize) -> [f32; WIDTH] {
        if let NumberView::Borrowed(Numbers::F32(values)) = self
            && let Some(part) = values[start..].first_chunk()
        {
            return *part;
        }
        std::array::from_fn(|index| self.get_f32(start + index))
    }

    pub fn get_int(&self, index: usize) -> i64 {
        match self {
            NumberView::Borrowed(values) => values.get_int(index),
            NumberView::Single(values) => exact_int(values[index]),
        }
    }
}
