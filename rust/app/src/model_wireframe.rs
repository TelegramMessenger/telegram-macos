use loom_bridge::{LoomBridgeAnswer, border, find, keep};
use std::num::NonZeroUsize;
use telegram_model_wireframe::{Mesh, MeshInput, wireframe as make_wireframe};

border! {
    answer telegram_model_wireframe_build = build;
}

border! {
    fill telegram_model_wireframe_meta = meta;
    fill telegram_model_wireframe_part = part;
}

struct Words<'a> {
    rest: &'a [[u8; 4]],
}

impl<'a> Words<'a> {
    fn next_u32(&mut self) -> Option<u32> {
        let (&head, tail) = self.rest.split_first()?;
        self.rest = tail;
        Some(u32::from_ne_bytes(head))
    }

    fn take_u32(&mut self, count: usize) -> Option<Vec<u32>> {
        let (head, tail) = self.rest.split_at_checked(count)?;
        self.rest = tail;
        Some(head.iter().map(|&word| u32::from_ne_bytes(word)).collect())
    }

    fn take_f32(&mut self, count: usize) -> Option<Vec<f32>> {
        let (head, tail) = self.rest.split_at_checked(count)?;
        self.rest = tail;
        Some(head.iter().map(|&word| f32::from_ne_bytes(word)).collect())
    }
}

pub fn build(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |built: &Vec<Mesh>| built.len(),
        || {
            let (chunks, []) = input.as_chunks::<4>() else {
                return None;
            };
            let mut reader = Words { rest: chunks };
            let half_width = f32::from_bits(reader.next_u32()?);
            let most_triangles = NonZeroUsize::new(usize::try_from(reader.next_u32()?).ok()?)?;
            let mesh_count = usize::try_from(reader.next_u32()?).ok()?;
            if mesh_count > 4096 || mesh_count.checked_mul(5)? > reader.rest.len() {
                return None;
            }
            let mut owned = Vec::with_capacity(mesh_count);
            for _ in 0..mesh_count {
                let material = reader.next_u32()? as i32;
                let pos_len = usize::try_from(reader.next_u32()?).ok()?;
                let nor_len = usize::try_from(reader.next_u32()?).ok()?;
                let tex_len = usize::try_from(reader.next_u32()?).ok()?;
                let idx_len = usize::try_from(reader.next_u32()?).ok()?;
                let positions = reader.take_f32(pos_len)?;
                let normals = reader.take_f32(nor_len)?;
                let texcoords = reader.take_f32(tex_len)?;
                let indices = reader.take_u32(idx_len)?;
                owned.push((material, positions, normals, texcoords, indices));
            }
            if !reader.rest.is_empty() {
                return None;
            }
            let inputs: Vec<MeshInput<'_>> = owned
                .iter()
                .map(
                    |(material, positions, normals, texcoords, indices)| MeshInput {
                        positions,
                        normals,
                        texcoords,
                        indices,
                        material: *material,
                    },
                )
                .collect();
            make_wireframe(&inputs, half_width, most_triangles).ok()
        },
    )
}

pub fn meta(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if !input.is_empty() {
        return false;
    }
    let Some(meshes) = find::<Vec<Mesh>>(id) else {
        return false;
    };
    let Some(needed) = meshes.len().checked_mul(20) else {
        return false;
    };
    if output.len() != needed {
        return false;
    }
    for (dst, mesh) in output.chunks_exact_mut(20).zip(meshes.iter()) {
        let Ok(p) = u32::try_from(mesh.positions.len()) else {
            return false;
        };
        let Ok(n) = u32::try_from(mesh.normals.len()) else {
            return false;
        };
        let Ok(t) = u32::try_from(mesh.texcoords.len()) else {
            return false;
        };
        let Ok(i) = u32::try_from(mesh.indices.len()) else {
            return false;
        };
        dst[0..4].copy_from_slice(&(mesh.material as u32).to_ne_bytes());
        dst[4..8].copy_from_slice(&p.to_ne_bytes());
        dst[8..12].copy_from_slice(&n.to_ne_bytes());
        dst[12..16].copy_from_slice(&t.to_ne_bytes());
        dst[16..20].copy_from_slice(&i.to_ne_bytes());
    }
    true
}

fn copy_f32(src: &[f32], output: &mut [u8]) -> bool {
    let Some(needed) = src.len().checked_mul(4) else {
        return false;
    };
    if output.len() != needed {
        return false;
    }
    for (dst, &v) in output.chunks_exact_mut(4).zip(src.iter()) {
        dst.copy_from_slice(&v.to_ne_bytes());
    }
    true
}

fn copy_u32(src: &[u32], output: &mut [u8]) -> bool {
    let Some(needed) = src.len().checked_mul(4) else {
        return false;
    };
    if output.len() != needed {
        return false;
    }
    for (dst, &v) in output.chunks_exact_mut(4).zip(src.iter()) {
        dst.copy_from_slice(&v.to_ne_bytes());
    }
    true
}

pub fn part(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Ok(header) = <[u8; 8]>::try_from(input) else {
        return false;
    };
    let mesh_index = u32::from_ne_bytes([header[0], header[1], header[2], header[3]]) as usize;
    let kind = u32::from_ne_bytes([header[4], header[5], header[6], header[7]]);
    let Some(meshes) = find::<Vec<Mesh>>(id) else {
        return false;
    };
    let Some(mesh) = meshes.get(mesh_index) else {
        return false;
    };
    match kind {
        0 => copy_f32(&mesh.positions, output),
        1 => copy_f32(&mesh.normals, output),
        2 => copy_f32(&mesh.texcoords, output),
        3 => copy_u32(&mesh.indices, output),
        _ => false,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn answer_parts(answer: LoomBridgeAnswer) -> Option<(u64, usize)> {
        let text = format!("{answer:?}");
        if !text.ends_with("state: 0 }") {
            return None;
        }
        let mut parts = text.split(['{', ':', ',']);
        let id = parts.nth(2)?.trim().parse().ok()?;
        let length = parts.nth(1)?.trim().parse().ok()?;
        Some((id, length))
    }

    #[test]
    fn wireframe_border_builds_and_validates() {
        let pos: [f32; 9] = [0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 0.0];
        let idx: [u32; 3] = [0, 1, 2];
        let mut words: Vec<u32> = vec![0.01f32.to_bits(), 100_000, 1, 2, 9, 0, 0, 3];
        words.extend(pos.iter().map(|v| v.to_bits()));
        words.extend(idx);
        let raw: Vec<u8> = words.iter().flat_map(|w| w.to_ne_bytes()).collect();
        let (id, count) = answer_parts(build(0, &raw)).unwrap();
        assert_eq!(count, 1);
        let mut info = [0u8; 20];
        assert!(meta(id, &[], &mut info));
        let got: Vec<u32> = info
            .chunks_exact(4)
            .map(|c| u32::from_ne_bytes(c.try_into().unwrap()))
            .collect();
        assert_eq!(got, [2, 18, 0, 0, 18]);
        let mut out_pos = vec![0u8; 18 * 4];
        let req = [0u32, 0u32].map(u32::to_ne_bytes).concat();
        assert!(part(id, &req, &mut out_pos));
        let mut out_idx = vec![0u8; 18 * 4];
        let req_idx = [0u32, 3u32].map(u32::to_ne_bytes).concat();
        assert!(part(id, &req_idx, &mut out_idx));
        assert!(!meta(id, &[0], &mut info));
        assert!(!part(id, &[0u8; 4], &mut out_pos));
        assert!(!part(
            id,
            &[0u32, 4u32].map(u32::to_ne_bytes).concat(),
            &mut out_pos
        ));
        assert!(answer_parts(build(0, &raw[..raw.len() - 4])).is_none());
        assert!(answer_parts(build(0, &[0u8; 3])).is_none());
    }
}
