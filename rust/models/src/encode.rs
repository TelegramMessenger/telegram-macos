use crate::payload::Payload;

const MAGIC: u32 = 0x334D_4754;
const DOUBLE_SIDED: u32 = 1;
const NORMALS: u32 = 1;
const TEXCOORDS: u32 = 2;
const SKIN: u32 = 4;

impl Payload {
    pub(crate) fn requires_version2(&self) -> bool {
        self.skeleton.is_some()
            || !self.animations.is_empty()
            || self.meshes.iter().any(|mesh| !mesh.joint_indices.is_empty() || !mesh.joint_weights.is_empty())
    }

    pub fn encode(&self) -> Vec<u8> {
        let version2 = self.requires_version2();
        let mut writer = Writer(Vec::with_capacity(crate::validate::estimated_size(self).unwrap_or(0)));
        writer.u32(MAGIC);
        writer.u32(if version2 { 2 } else { 1 });
        writer.u32(self.materials.len() as u32);
        writer.u32(self.textures.len() as u32);
        writer.u32(self.meshes.len() as u32);
        if version2 {
            writer.u32(self.skeleton.as_ref().map_or(0, |joints| joints.len() as u32));
            writer.u32(self.animations.len() as u32);
            writer.u32(0);
        }
        for material in &self.materials {
            writer.floats(&material.color);
            writer.floats(&[material.metalness, material.roughness]);
            writer.u32(material.texture as u32);
            writer.u32(material.lighting as u32);
            writer.u32(if material.double_sided { DOUBLE_SIDED } else { 0 });
        }
        for texture in &self.textures {
            writer.u32(texture.width as u32);
            writer.u32(texture.height as u32);
            writer.0.extend_from_slice(&texture.pixels);
        }
        for mesh in &self.meshes {
            let skinned = version2 && !mesh.joint_indices.is_empty();
            let mut flags = 0;
            if !mesh.normals.is_empty() {
                flags |= NORMALS;
            }
            if !mesh.texcoords.is_empty() {
                flags |= TEXCOORDS;
            }
            if skinned {
                flags |= SKIN;
            }
            writer.u32((mesh.positions.len() / 3) as u32);
            writer.u32((mesh.indices.len() / 3) as u32);
            writer.u32(flags);
            writer.u32(mesh.material as u32);
            writer.floats(&mesh.positions);
            writer.floats(&mesh.normals);
            writer.floats(&mesh.texcoords);
            if skinned {
                writer.u16s(&mesh.joint_indices);
                writer.floats(&mesh.joint_weights);
            }
            writer.u32s(&mesh.indices);
        }
        if version2 {
            for joint in self.skeleton.iter().flatten() {
                writer.string(&joint.name);
                writer.u32(joint.parent as u32);
                writer.floats(&joint.translation);
                writer.floats(&joint.rotation);
                writer.floats(&joint.scale);
                writer.floats(&joint.inverse_bind);
            }
            for clip in &self.animations {
                writer.string(&clip.name);
                writer.u32(clip.duration.to_bits());
                writer.u32(clip.tracks.len() as u32);
                writer.u32(0);
                for track in &clip.tracks {
                    let flags = u32::from(!track.translations.is_empty())
                        | u32::from(!track.rotations.is_empty()) << 1
                        | u32::from(!track.scales.is_empty()) << 2;
                    writer.u32(track.joint);
                    writer.u32(track.times.len() as u32);
                    writer.u32(flags);
                    writer.floats(&track.times);
                    writer.floats(&track.translations);
                    writer.floats(&track.rotations);
                    writer.floats(&track.scales);
                }
            }
        }
        writer.0
    }
}

struct Writer(Vec<u8>);

impl Writer {
    fn u32(&mut self, value: u32) {
        self.0.extend_from_slice(&value.to_le_bytes());
    }

    fn u16s(&mut self, values: &[u16]) {
        self.0.reserve(std::mem::size_of_val(values));
        self.0.extend(values.iter().flat_map(|value| value.to_le_bytes()));
    }

    fn u32s(&mut self, values: &[u32]) {
        self.0.reserve(std::mem::size_of_val(values));
        self.0.extend(values.iter().flat_map(|value| value.to_le_bytes()));
    }

    fn floats(&mut self, values: &[f32]) {
        self.0.reserve(std::mem::size_of_val(values));
        self.0.extend(values.iter().flat_map(|value| value.to_bits().to_le_bytes()));
    }

    fn string(&mut self, value: &str) {
        self.u32(value.len() as u32);
        self.0.extend_from_slice(value.as_bytes());
    }
}
