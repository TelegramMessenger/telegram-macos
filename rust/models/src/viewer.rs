use loom_model_payload::{Error, Limits, Material, Mesh, Model, Surface, Texture, Words, decode};
use std::num::NonZeroUsize;
use telegram_model_wireframe::{Mesh as Wire, MeshInput};

const BLINN: u32 = 0;
const PHYSICALLY_BASED: u32 = 1;
const LAMBERT: u32 = 2;
const BLEND: u32 = 2;
const SOLID_ALPHA: u8 = 250;

type Raw = [u8; 4];

#[derive(Clone, Debug, PartialEq)]
pub struct Shown {
    pub unit: f32,
    pub is_physical: bool,
    pub is_clear: bool,
    pub solid: Vec<u8>,
}

pub fn shown(payload: &[u8], limits: Limits) -> Result<Shown, Error> {
    let model = decode(payload, limits)?;
    let bounds = model.summary();
    let center: [f32; 3] = std::array::from_fn(|axis| (bounds.lower[axis] + bounds.upper[axis]) / 2.0);
    let mut reach = 0.0f32;
    for row in model.meshes().iter().flat_map(|mesh| mesh.positions.rows::<3>()) {
        for (value, middle) in row.iter().zip(center) {
            reach = reach.max((f32::from_le_bytes(*value) - middle).abs());
        }
    }
    let unit = if reach.is_normal() && (1.0 / reach).is_finite() { 1.0 / reach } else { 1.0 };

    let clear: Vec<bool> = model
        .textures()
        .iter()
        .map(|texture| texture.rgba.as_chunks::<4>().0.iter().any(|pixel| pixel[3] < SOLID_ALPHA))
        .collect();
    let mut materials: Vec<Material> = model.materials().iter().map(|material| surface(material, &clear)).collect();
    let is_clear = materials.iter().any(|material| material.surface.coverage == BLEND);
    let is_physical = materials.iter().any(|material| material.lighting == PHYSICALLY_BASED);
    if is_clear {
        for material in materials.iter_mut().filter(|material| material.lighting == PHYSICALLY_BASED) {
            material.lighting = LAMBERT;
        }
    }
    let mut spare = -1;
    if materials.len() < limits.materials {
        spare = materials.len() as i32;
        materials.push(plain());
    }

    let parts: Vec<_> = model
        .meshes()
        .iter()
        .map(|mesh| {
            let place = |row: &[Raw; 3]| -> [Raw; 3] {
                std::array::from_fn(|axis| ((f32::from_le_bytes(row[axis]) - center[axis]) * unit).to_le_bytes())
            };
            let positions: Vec<[Raw; 3]> = mesh.positions.rows::<3>().iter().map(place).collect();
            let computed = mesh.normals.is_empty().then(|| normals(mesh));
            let flip = |&[u, v]: &[Raw; 2]| [u, (1.0 - f32::from_le_bytes(v)).to_le_bytes()];
            let texcoords: Vec<[Raw; 2]> = mesh.texcoords.rows::<2>().iter().map(flip).collect();
            (positions, computed, texcoords)
        })
        .collect();
    let meshes = model
        .meshes()
        .iter()
        .zip(&parts)
        .map(|(mesh, (positions, computed, texcoords))| {
            geometry(
                Words::from_little_endian_words(positions.as_flattened()),
                computed.as_ref().map_or(mesh.normals, |rows| Words::from_little_endian_words(rows.as_flattened())),
                Words::from_little_endian_words(texcoords.as_flattened()),
                mesh.indices,
                if mesh.material < 0 { spare } else { mesh.material },
            )
        })
        .collect();
    let solid = Model::rigged(materials, textures(&model), meshes, Vec::new(), Vec::new()).encoded();
    Ok(Shown { unit, is_physical, is_clear, solid })
}

pub fn wireframe(solid: &[u8], half_width: f32, most_triangles: NonZeroUsize) -> Result<Vec<u8>, Error> {
    let model = decode(solid, Limits::STANDARD)?;
    let faces: Vec<Wire> = model
        .meshes()
        .iter()
        .map(|mesh| Wire {
            positions: mesh.positions.floats().collect(),
            normals: mesh.normals.floats().collect(),
            texcoords: mesh.texcoords.floats().collect(),
            indices: mesh.indices.integers().collect(),
            material: mesh.material,
        })
        .collect();
    let inputs: Vec<MeshInput> = faces.iter().map(Wire::as_input).collect();
    let frames = telegram_model_wireframe::wireframe(&inputs, half_width, most_triangles).unwrap_or_default();
    let parts: Vec<_> = frames
        .iter()
        .map(|frame| {
            let indices: Vec<Raw> = frame.indices.iter().map(|index| index.to_le_bytes()).collect();
            (raw(&frame.positions), raw(&frame.normals), raw(&frame.texcoords), indices, frame.material)
        })
        .collect();
    let meshes = parts
        .iter()
        .map(|(positions, normals, texcoords, indices, material)| {
            geometry(
                Words::from_little_endian_words(positions),
                Words::from_little_endian_words(normals),
                Words::from_little_endian_words(texcoords),
                Words::from_little_endian_words(indices),
                *material,
            )
        })
        .collect();
    let materials = model.materials().iter().map(|material| Material { ..*material }).collect();
    Ok(Model::rigged(materials, textures(&model), meshes, Vec::new(), Vec::new()).encoded())
}

fn surface(material: &Material<'_>, clear: &[bool]) -> Material<'static> {
    let texture = usize::try_from(material.texture).ok().and_then(|index| clear.get(index));
    let is_physical = material.lighting == PHYSICALLY_BASED;
    let alpha = material.color[3];
    let is_clear = alpha < 1.0 || texture == Some(&true);
    Material {
        color: if texture.is_some() { [1.0, 1.0, 1.0, alpha] } else { material.color },
        metalness: if is_physical { material.metalness } else { 0.0 },
        roughness: if is_physical { material.roughness } else { 1.0 },
        texture: material.texture,
        lighting: material.lighting,
        double_sided: material.double_sided,
        surface: Surface { coverage: if is_clear { BLEND } else { 0 }, ..Surface::default() },
        ..plain()
    }
}

fn plain() -> Material<'static> {
    Material {
        surface: Surface::default(),
        normal: None,
        finish: None,
        name: "",
        color: [1.0; 4],
        metalness: 0.0,
        roughness: 1.0,
        texture: -1,
        lighting: BLINN,
        double_sided: false,
    }
}

fn geometry<'a>(
    positions: Words<'a>,
    normals: Words<'a>,
    texcoords: Words<'a>,
    indices: Words<'a>,
    material: i32,
) -> Mesh<'a> {
    let none = Words::from_little_endian_words(&[]);
    Mesh {
        colors: &[],
        targets: Vec::new(),
        morph_weights: none,
        name: "",
        joint_indices: &[],
        joint_weights: none,
        cards: none,
        positions,
        normals,
        texcoords,
        material,
        indices,
    }
}

fn textures<'a>(model: &Model<'a>) -> Vec<Texture<'a>> {
    model.textures().iter().map(|texture| Texture { ..*texture }).collect()
}

fn raw(values: &[f32]) -> Vec<Raw> {
    values.iter().map(|value| value.to_le_bytes()).collect()
}

fn normals(mesh: &Mesh<'_>) -> Vec<[Raw; 3]> {
    let points = mesh.positions.rows::<3>();
    let mut sums = vec![[0.0f32; 3]; points.len()];
    for face in mesh.indices.rows::<3>() {
        let corners = face.map(|index| u32::from_le_bytes(index) as usize);
        let [a, b, c] = corners.map(|corner| points[corner].map(f32::from_le_bytes));
        let ab: [f32; 3] = std::array::from_fn(|axis| b[axis] - a[axis]);
        let ac: [f32; 3] = std::array::from_fn(|axis| c[axis] - a[axis]);
        let normal =
            [ab[1] * ac[2] - ab[2] * ac[1], ab[2] * ac[0] - ab[0] * ac[2], ab[0] * ac[1] - ab[1] * ac[0]];
        if normal.iter().all(|value| value.is_finite()) {
            for corner in corners {
                for (sum, value) in sums[corner].iter_mut().zip(normal) {
                    *sum += value;
                }
            }
        }
    }
    sums.into_iter()
        .map(|sum| {
            let length = (sum[0] * sum[0] + sum[1] * sum[1] + sum[2] * sum[2]).sqrt();
            let normal =
                if length > 0.0 && length.is_finite() { sum.map(|value| value / length) } else { [0.0, 1.0, 0.0] };
            normal.map(f32::to_le_bytes)
        })
        .collect()
}
