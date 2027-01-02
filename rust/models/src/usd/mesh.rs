use super::stage::Stage;
use super::symbols::{EMPTY, Sym};
use super::value::{Numbers, Value, exact_int};
use crate::Error;
use crate::source::ABSENT;
use std::rc::Rc;

#[derive(Clone)]
pub struct FloatArray(Rc<Value>);

impl FloatArray {
    pub fn into_vec(self) -> Vec<f32> {
        match Rc::try_unwrap(self.0) {
            Ok(Value::Numbers(Numbers::F32(values), _)) => values,
            Ok(Value::Numbers(other, _)) => (0..other.len()).map(|index| other.get_f32(index)).collect(),
            Ok(_) => Vec::new(),
            Err(shared) => match &*shared {
                Value::Numbers(Numbers::F32(values), _) => values.clone(),
                Value::Numbers(other, _) => (0..other.len()).map(|index| other.get_f32(index)).collect(),
                _ => Vec::new(),
            },
        }
    }

    pub fn len(&self) -> usize {
        match &*self.0 {
            Value::Numbers(values, _) => values.len(),
            _ => 0,
        }
    }

    pub fn get(&self, index: usize) -> f32 {
        match &*self.0 {
            Value::Numbers(values, _) => values.get_f32(index),
            _ => 0.0,
        }
    }
}

#[derive(Clone)]
pub struct IntArray(Rc<Value>);

impl IntArray {
    pub fn len(&self) -> usize {
        match &*self.0 {
            Value::Numbers(values, _) => values.len(),
            _ => 1,
        }
    }

    pub fn get_f32(&self, index: usize) -> f32 {
        match &*self.0 {
            Value::Numbers(values, _) => values.get_f32(index),
            Value::Number(value) => *value as f32,
            _ => 0.0,
        }
    }

    #[inline]
    pub fn get(&self, index: usize) -> i64 {
        match &*self.0 {
            Value::Numbers(values, _) => values.get_int(index),
            Value::Number(value) => exact_int(*value),
            _ => -1,
        }
    }

    pub fn as_i32(&self) -> Option<&[i32]> {
        match &*self.0 {
            Value::Numbers(Numbers::I32(values), _) => Some(values),
            _ => None,
        }
    }
}

pub struct Faces {
    pub counts: IntArray,
    pub indices: IntArray,
    starts: Vec<u32>,
    pub triangles_only: bool,
}

impl Faces {
    #[inline]
    pub fn start(&self, face: usize) -> usize {
        if self.triangles_only { face * 3 } else { self.starts[face] as usize }
    }
}

#[derive(Clone, Copy, PartialEq)]
pub enum Interpolation {
    Constant,
    Uniform,
    Vertex,
    FaceVarying,
    Absent,
}

pub struct Primvar {
    pub name: Sym,
    pub values: Option<FloatArray>,
    pub indices: Option<IntArray>,
    pub interpolation: Interpolation,
}

impl Primvar {
    pub fn none() -> Primvar {
        Primvar { name: EMPTY, values: None, indices: None, interpolation: Interpolation::Absent }
    }

    #[inline]
    pub fn index(&self, position: i64, face: usize, corner: usize) -> u32 {
        let mut element = match self.interpolation {
            Interpolation::Constant => 0,
            Interpolation::Uniform => face as i64,
            Interpolation::Vertex => position,
            Interpolation::FaceVarying => corner as i64,
            Interpolation::Absent => return ABSENT,
        };
        if let Some(indices) = &self.indices {
            if element < 0 || element >= indices.len() as i64 {
                return ABSENT;
            }
            element = indices.get(element as usize);
        }
        u32::try_from(element).unwrap_or(ABSENT)
    }
}

pub fn floats(stage: &Stage, node: u32, name: Sym, width: usize) -> Option<FloatArray> {
    let value = stage.value_rc(node, name)?;
    let Value::Numbers(values, found) = &*value else { return None };
    if *found != width && !values.is_empty() {
        return None;
    }
    Some(FloatArray(value))
}

pub fn integers(stage: &Stage, node: u32, name: Sym) -> Option<IntArray> {
    let value = stage.value_rc(node, name)?;
    matches!(&*value, Value::Numbers(..) | Value::Number(_)).then_some(IntArray(value))
}

pub fn faces(stage: &Stage, node: u32, max_triangles: usize) -> Result<Option<Faces>, Error> {
    let known = &stage.symbols.known;
    let (Some(counts), Some(indices)) =
        (integers(stage, node, known.face_vertex_counts), integers(stage, node, known.face_vertex_indices))
    else {
        return Ok(None);
    };
    let mut starts: Vec<u32> = Vec::new();
    let mut start = 0usize;
    let mut triangles = 0usize;
    let mut triangles_only = true;
    let total = indices.len();
    let fast = counts.as_i32();
    for index in 0..counts.len() {
        let count = match fast {
            Some(values) => i64::from(values[index]),
            None => counts.get(index),
        };
        if count < 0 || count > (total - start) as i64 {
            return Ok(None);
        }
        if triangles_only && count != 3 {
            triangles_only = false;
            starts.reserve(counts.len());
            starts.extend((0..index).map(|face| face as u32 * 3));
        }
        if !triangles_only {
            starts.push(start as u32);
        }
        start += count as usize;
        triangles += (count - 2).max(0) as usize;
        if triangles > max_triangles {
            return Err(Error::TooComplex);
        }
    }
    Ok(Some(Faces { counts, indices, starts, triangles_only }))
}

pub fn primvar(stage: &Stage, node: u32, name: &str, width: usize, fallback: Interpolation) -> Option<Primvar> {
    let symbol = stage.symbols.find(name)?;
    let interpolation = stage.attribute(node, symbol)?.interpolation;
    let values = floats(stage, node, symbol, width)?;
    if values.len() == 0 {
        return None;
    }
    let interpolation = match interpolation.map(|text| stage.text(text)) {
        Some("constant") => Interpolation::Constant,
        Some("uniform") => Interpolation::Uniform,
        Some("vertex" | "varying") => Interpolation::Vertex,
        Some("faceVarying") => Interpolation::FaceVarying,
        _ => fallback,
    };
    let indices = stage.symbols.find(&format!("{name}:indices")).and_then(|symbol| integers(stage, node, symbol));
    Some(Primvar { name: symbol, values: Some(values), indices, interpolation })
}

pub fn texture_coordinates(stage: &Stage, node: u32) -> Option<Primvar> {
    let mut names: Vec<String> =
        ["primvars:st", "primvars:st0", "primvars:UVMap"].iter().map(|name| name.to_string()).collect();
    for property in stage.property_names(node) {
        let text = stage.text(property);
        if text.starts_with("primvars:")
            && stage
                .attribute(node, property)
                .is_some_and(|attribute| stage.text(attribute.type_name).starts_with("texCoord2"))
        {
            names.push(text.to_string());
        }
    }
    names.iter().find_map(|name| primvar(stage, node, name, 2, Interpolation::Vertex))
}
