use crate::error::Error;
use crate::limits::Limits;
use crate::payload::{Joint, Payload};
use loom_model_payload::clip_key;
use std::collections::HashSet;

enum Fault {
    Limit,
    Malformed,
}

impl From<Fault> for Error {
    fn from(fault: Fault) -> Error {
        match fault {
            Fault::Limit => Error::TooComplex,
            Fault::Malformed => Error::Malformed,
        }
    }
}

fn all_finite(values: &[f32]) -> bool {
    let largest = values.iter().fold(0u32, |largest, value| largest.max(value.to_bits() & 0x7fff_ffff));
    largest < f32::INFINITY.to_bits()
}

fn valid_name(name: &str, max_bytes: usize) -> bool {
    !name.is_empty()
        && name.len() <= max_bytes
        && !name.bytes().any(|byte| byte < 32 || byte == 47 || byte == 92 || byte == 127)
}

fn valid_quaternion(q: [f32; 4]) -> bool {
    if !q.iter().all(|value| value.is_finite()) {
        return false;
    }
    let squared = q[0] * q[0] + q[1] * q[1] + q[2] * q[2] + q[3] * q[3];
    squared.is_finite() && (0.96..=1.04).contains(&squared)
}

fn valid_joint(joint: &Joint, count: usize, max_name: usize) -> bool {
    valid_name(&joint.name, max_name)
        && joint.parent >= -1
        && (joint.parent as i64) < count as i64
        && joint.translation.iter().all(|value| value.is_finite())
        && joint.scale.iter().all(|value| value.is_finite())
        && valid_quaternion(joint.rotation)
        && joint.inverse_bind.iter().all(|value| value.is_finite())
}

fn check_skeleton(joints: &[Joint], limits: &Limits) -> Result<(), Fault> {
    if joints.is_empty() {
        return Err(Fault::Malformed);
    }
    if joints.len() > limits.max_joints || joints.len() > u16::MAX as usize {
        return Err(Fault::Limit);
    }
    let count = joints.len();
    if !joints.iter().all(|joint| valid_joint(joint, count, limits.max_name_bytes)) {
        return Err(Fault::Malformed);
    }
    let mut visit = vec![0u8; count];
    for start in 0..count {
        if visit[start] != 0 {
            continue;
        }
        let mut current = start as i64;
        let mut steps = 0;
        while current >= 0 {
            let slot = current as usize;
            if visit[slot] == 1 {
                return Err(Fault::Malformed);
            }
            if visit[slot] == 2 {
                break;
            }
            visit[slot] = 1;
            steps += 1;
            if steps > count {
                return Err(Fault::Malformed);
            }
            let next = joints[slot].parent as i64;
            if next < 0 {
                break;
            }
            current = next;
        }
        let mut current = start as i64;
        while current >= 0 && visit[current as usize] == 1 {
            visit[current as usize] = 2;
            current = joints[current as usize].parent as i64;
        }
    }
    Ok(())
}

pub(crate) fn estimated_size(payload: &Payload) -> Option<usize> {
    let version2 = payload.requires_version2();
    let mut total: usize = if version2 { 32 } else { 20 };
    let mut add = |amount: usize| -> Option<()> {
        total = total.checked_add(amount)?;
        Some(())
    };
    add(payload.materials.len().checked_mul(36)?)?;
    for texture in &payload.textures {
        add(8)?;
        add(texture.pixels.len())?;
    }
    for mesh in &payload.meshes {
        add(16)?;
        add(mesh.positions.len().checked_mul(4)?)?;
        add(mesh.normals.len().checked_mul(4)?)?;
        add(mesh.texcoords.len().checked_mul(4)?)?;
        add(mesh.joint_indices.len().checked_mul(2)?)?;
        add(mesh.joint_weights.len().checked_mul(4)?)?;
        add(mesh.indices.len().checked_mul(4)?)?;
    }
    if let Some(joints) = &payload.skeleton {
        for joint in joints {
            add(4usize.checked_add(joint.name.len())?.checked_add(4 + 26 * 4)?)?;
        }
    }
    for clip in &payload.animations {
        add(4usize.checked_add(clip.name.len())?.checked_add(12)?)?;
        for track in &clip.tracks {
            add(12)?;
            add(track.times.len().checked_mul(4)?)?;
            add(track.translations.len().checked_mul(4)?)?;
            add(track.rotations.len().checked_mul(4)?)?;
            add(track.scales.len().checked_mul(4)?)?;
        }
    }
    Some(total)
}

pub fn validate(payload: &Payload, limits: &Limits) -> Result<(), Error> {
    check(payload, limits).map_err(Error::from)
}

fn check(payload: &Payload, limits: &Limits) -> Result<(), Fault> {
    match estimated_size(payload) {
        Some(size) if size <= limits.max_payload_bytes => {}
        _ => return Err(Fault::Limit),
    }
    if payload.materials.len() > limits.max_materials
        || payload.textures.len() > limits.max_textures
        || payload.meshes.len() > limits.max_meshes
    {
        return Err(Fault::Limit);
    }
    if payload.meshes.is_empty() {
        return Err(Fault::Malformed);
    }
    let joint_count = match &payload.skeleton {
        Some(joints) => {
            check_skeleton(joints, limits)?;
            joints.len()
        }
        None => 0,
    };
    if payload.animations.len() > limits.max_animation_clips {
        return Err(Fault::Limit);
    }
    if !payload.animations.is_empty() && joint_count == 0 {
        return Err(Fault::Malformed);
    }
    check_textures(payload, limits)?;
    check_materials(payload)?;
    check_meshes(payload, limits, joint_count)?;
    check_animations(payload, limits, joint_count)
}

fn check_textures(payload: &Payload, limits: &Limits) -> Result<(), Fault> {
    let mut bytes = 0usize;
    for texture in &payload.textures {
        let dimension = limits.max_texture_dimension;
        if texture.width < 1 || texture.height < 1 || texture.width > dimension || texture.height > dimension {
            return Err(Fault::Limit);
        }
        let expected = texture.width.checked_mul(texture.height).and_then(|pixels| pixels.checked_mul(4));
        if expected != Some(texture.pixels.len()) {
            return Err(Fault::Malformed);
        }
        bytes = match bytes.checked_add(texture.pixels.len()) {
            Some(next) if next <= limits.max_texture_bytes => next,
            _ => return Err(Fault::Limit),
        };
    }
    Ok(())
}

fn check_materials(payload: &Payload) -> Result<(), Fault> {
    let textures = payload.textures.len() as i64;
    for material in &payload.materials {
        let unit = |value: f32| value.is_finite() && (0.0..=1.0).contains(&value);
        if !material.color.iter().all(|value| unit(*value)) || !unit(material.metalness) || !unit(material.roughness) {
            return Err(Fault::Malformed);
        }
        if material.texture < -1 || material.texture as i64 >= textures {
            return Err(Fault::Malformed);
        }
    }
    Ok(())
}

fn check_meshes(payload: &Payload, limits: &Limits, joint_count: usize) -> Result<(), Fault> {
    let mut vertices = 0usize;
    let mut triangles = 0usize;
    for mesh in &payload.meshes {
        let vertex_count = mesh.positions.len() / 3;
        if vertex_count < 1
            || mesh.positions.len() != vertex_count * 3
            || mesh.indices.is_empty()
            || mesh.indices.len() % 3 != 0
        {
            return Err(Fault::Malformed);
        }
        if !(mesh.normals.is_empty() || mesh.normals.len() == vertex_count * 3)
            || !(mesh.texcoords.is_empty() || mesh.texcoords.len() == vertex_count * 2)
        {
            return Err(Fault::Malformed);
        }
        if mesh.joint_indices.is_empty() != mesh.joint_weights.is_empty() {
            return Err(Fault::Malformed);
        }
        if !mesh.joint_indices.is_empty()
            && (joint_count == 0
                || mesh.joint_indices.len() != vertex_count * 4
                || mesh.joint_weights.len() != vertex_count * 4)
        {
            return Err(Fault::Malformed);
        }
        if mesh.material < -1 || mesh.material as i64 >= payload.materials.len() as i64 {
            return Err(Fault::Malformed);
        }
        let next_vertices = vertices.checked_add(vertex_count);
        let next_triangles = triangles.checked_add(mesh.indices.len() / 3);
        match (next_vertices, next_triangles) {
            (Some(v), Some(t)) if v <= limits.max_vertices && t <= limits.max_triangles => {
                vertices = v;
                triangles = t;
            }
            _ => return Err(Fault::Limit),
        }
        if !all_finite(&mesh.positions) || !all_finite(&mesh.normals) || !all_finite(&mesh.texcoords) {
            return Err(Fault::Malformed);
        }
        check_skin(mesh, joint_count)?;
        let bound = vertex_count as u32;
        if mesh.indices.iter().fold(0u32, |largest, index| largest.max(*index)) >= bound {
            return Err(Fault::Malformed);
        }
    }
    Ok(())
}

fn check_skin(mesh: &crate::payload::Mesh, joint_count: usize) -> Result<(), Fault> {
    for (joints, weights) in
        mesh.joint_indices.as_chunks::<4>().0.iter().zip(mesh.joint_weights.as_chunks::<4>().0.iter())
    {
        if joints.iter().any(|joint| *joint as usize >= joint_count) {
            return Err(Fault::Malformed);
        }
        if weights.iter().any(|weight| !weight.is_finite() || *weight < 0.0 || *weight > 1.01) {
            return Err(Fault::Malformed);
        }
        let sum = weights[0] + weights[1] + weights[2] + weights[3];
        if !sum.is_finite() || (sum - 1.0).abs() > 0.02 {
            return Err(Fault::Malformed);
        }
    }
    Ok(())
}

fn check_animations(payload: &Payload, limits: &Limits, joint_count: usize) -> Result<(), Fault> {
    let mut total_keyframes = 0usize;
    let mut names = HashSet::new();
    for clip in &payload.animations {
        if !valid_name(&clip.name, limits.max_name_bytes) || !names.insert(clip_key(&clip.name)) {
            return Err(Fault::Malformed);
        }
        if !clip.duration.is_finite() || clip.duration < 0.0 || clip.duration > limits.max_animation_duration {
            return Err(Fault::Malformed);
        }
        if clip.tracks.len() > joint_count {
            return Err(Fault::Limit);
        }
        let mut seen = vec![false; joint_count];
        for track in &clip.tracks {
            let joint = track.joint as usize;
            if joint >= joint_count || seen[joint] {
                return Err(Fault::Malformed);
            }
            seen[joint] = true;
            let keys = track.times.len();
            if keys < 1 {
                return Err(Fault::Malformed);
            }
            if keys > limits.max_keyframes_per_track {
                return Err(Fault::Limit);
            }
            total_keyframes = match total_keyframes.checked_add(keys) {
                Some(next) if next <= limits.max_total_keyframes => next,
                _ => return Err(Fault::Limit),
            };
            let (has_t, has_r, has_s) =
                (!track.translations.is_empty(), !track.rotations.is_empty(), !track.scales.is_empty());
            if !(has_t || has_r || has_s) {
                return Err(Fault::Malformed);
            }
            if (has_t && track.translations.len() != keys * 3)
                || (has_r && track.rotations.len() != keys * 4)
                || (has_s && track.scales.len() != keys * 3)
            {
                return Err(Fault::Malformed);
            }
            let mut previous = -1.0f32;
            for time in &track.times {
                if !time.is_finite() || *time < 0.0 || *time > clip.duration + 0.01 || *time < previous {
                    return Err(Fault::Malformed);
                }
                previous = *time;
            }
            if !track.translations.iter().all(|value| value.is_finite())
                || !track.scales.iter().all(|value| value.is_finite())
            {
                return Err(Fault::Malformed);
            }
            if has_r && !track.rotations.as_chunks::<4>().0.iter().all(|q| valid_quaternion(*q)) {
                return Err(Fault::Malformed);
            }
        }
    }
    Ok(())
}
