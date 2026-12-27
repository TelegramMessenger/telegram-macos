use super::stage::Stage;
use super::value::NumberView;
use crate::Error;
use crate::math::{self, IDENTITY, Mat4};

const MAX_OPERATIONS: usize = 64;

pub const PI: f32 = f32::from_bits(0x4049_0fda);

pub fn matrix(values: &NumberView) -> Option<Mat4> {
    if values.len() != 16 {
        return None;
    }
    let mut result = [0.0; 16];
    for (index, slot) in result.iter_mut().enumerate() {
        *slot = values.get_f32(index);
    }
    Some(result)
}

pub fn translation(value: [f32; 3]) -> Mat4 {
    let mut result = IDENTITY;
    result[12] = value[0];
    result[13] = value[1];
    result[14] = value[2];
    result
}

pub fn scale(value: [f32; 3]) -> Mat4 {
    let mut result = [0.0; 16];
    result[0] = value[0];
    result[5] = value[1];
    result[10] = value[2];
    result[15] = 1.0;
    result
}

pub fn rotation(axis: usize, degrees: f32) -> Mat4 {
    let mut direction = [0.0; 3];
    direction[axis] = 1.0;
    math::matrix4_from_quaternion(math::quaternion_from_axis_angle(degrees * PI / 180.0, direction))
}

pub fn local(stage: &Stage, node: u32) -> Result<(Mat4, bool), Error> {
    let mut result = IDENTITY;
    let mut resets = false;
    let order = stage.value(node, stage.symbols.known.x_form_op_order).map(|value| value.names()).unwrap_or_default();
    if order.len() > MAX_OPERATIONS {
        return Err(Error::TooComplex);
    }
    for &entry in order {
        let entry = stage.text(entry);
        if entry == "!resetXformStack!" {
            resets = true;
            result = IDENTITY;
            continue;
        }
        let inverted = entry.starts_with("!invert!");
        let name = if inverted { &entry["!invert!".len()..] } else { entry };
        let mut parts = name.split(':').filter(|part| !part.is_empty());
        let (Some(first), Some(kind)) = (parts.next(), parts.next()) else { continue };
        if first != "xformOp" {
            continue;
        }
        let Some(values) = stage.value_named(node, name).and_then(|value| value.number_values()) else { continue };
        let Some(operation) = operation(kind, &values) else { continue };
        result = math::mul_mat4(&result, &if inverted { math::inverse4(&operation) } else { operation });
    }
    Ok((result, resets))
}

fn operation(kind: &str, values: &NumberView) -> Option<Mat4> {
    if values.len() > 16 {
        return None;
    }
    let floats: Vec<f32> = (0..values.len()).map(|index| values.get_f32(index)).collect();
    let vector = || (floats.len() == 3).then(|| [floats[0], floats[1], floats[2]]);
    match kind {
        "translate" => vector().map(translation),
        "scale" => vector().map(scale),
        "rotateX" | "rotateY" | "rotateZ" => {
            if floats.len() != 1 {
                return None;
            }
            let letter = kind.as_bytes()[kind.len() - 1];
            Some(rotation(usize::from(letter - b'X'), floats[0]))
        }
        "rotateXYZ" | "rotateXZY" | "rotateYXZ" | "rotateYZX" | "rotateZXY" | "rotateZYX" => {
            let angles = vector()?;
            let mut result = IDENTITY;
            for &letter in &kind.as_bytes()[kind.len() - 3..] {
                let axis = usize::from(letter - b'X');
                result = math::mul_mat4(&rotation(axis, angles[axis]), &result);
            }
            Some(result)
        }
        "orient" => {
            if floats.len() != 4 {
                return None;
            }
            Some(math::matrix4_from_quaternion(math::real_first_quaternion(floats[0], floats[1], floats[2], floats[3])))
        }
        "transform" => matrix(values),
        _ => None,
    }
}
