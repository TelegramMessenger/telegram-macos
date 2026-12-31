use loom_model_payload::{Error, Limits, Model, decode};
use std::num::NonZeroUsize;
use telegram_model_wireframe::DEFAULT_MOST_TRIANGLES;
use telegram_models::viewer::{shown, wireframe};
use telegram_models::{Lighting, Material, Mesh, Payload, Texture, picture};

fn mesh(positions: &[f32], indices: &[u32], material: i32) -> Mesh {
    Mesh {
        positions: positions.to_vec(),
        normals: Vec::new(),
        texcoords: Vec::new(),
        indices: indices.to_vec(),
        material,
        joint_indices: Vec::new(),
        joint_weights: Vec::new(),
    }
}

fn material(alpha: f32, texture: i32, lighting: Lighting) -> Material {
    Material { color: [0.2, 0.3, 0.4, alpha], metalness: 0.25, roughness: 0.75, texture, lighting, double_sided: true }
}

fn texture(alpha: u8) -> Texture {
    Texture { width: 2, height: 1, pixels: vec![1, 2, 3, 255, 4, 5, 6, alpha] }
}

fn payload(meshes: Vec<Mesh>, materials: Vec<Material>, textures: Vec<Texture>) -> Vec<u8> {
    Payload { meshes, materials, textures, ..Payload::default() }.encode()
}

fn solid(bytes: &[u8]) -> Model<'_> {
    decode(bytes, Limits::STANDARD).expect("solid")
}

fn normals(positions: &[f32], indices: &[u32]) -> Vec<f32> {
    let made = shown(&payload(vec![mesh(positions, indices, -1)], vec![], vec![]), Limits::STANDARD).expect("shown");
    solid(&made.solid).meshes()[0].normals.floats().collect()
}

const TRIANGLE: [f32; 9] = [0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 0.0];

#[test]
fn shared_vertices_weight_normals_by_the_area_of_their_triangles() {
    let positions = [0.0, 0.0, 0.0, 0.0, 2.0, 0.0, 0.0, 0.0, 3.0, 4.0, 0.0, 0.0];
    assert_eq!(
        normals(&positions, &[0, 1, 2, 0, 3, 1]),
        [0.6, 0.0, 0.8, 0.6, 0.0, 0.8, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0]
    );
}

#[test]
fn winding_reverses_normals_and_opposing_faces_cancel() {
    let positions = [1.0, 2.0, 3.0, 2.0, 3.0, 3.0, 1.0, 3.0, 4.0];
    let component = 1.0 / 3.0f32.sqrt();
    let forward = normals(&positions, &[0, 1, 2]);
    assert_eq!(forward[..3], [component, -component, component]);
    assert_eq!(normals(&positions, &[0, 2, 1]), forward.iter().map(|value| -value).collect::<Vec<_>>());
    assert_eq!(normals(&positions, &[0, 1, 2, 0, 2, 1]), [0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0]);
}

#[test]
fn unusable_faces_do_not_change_the_normals_of_their_neighbours() {
    let far = [3e38, 0.0, 0.0, 0.0, 3e38, 0.0];
    let positions: Vec<f32> = TRIANGLE.into_iter().chain(far).collect();
    let expected = [[0.0, 0.0, 1.0]; 3].into_iter().chain([[0.0, 1.0, 0.0]; 2]).flatten().collect::<Vec<f32>>();
    assert_eq!(normals(&positions, &[0, 0, 1, 0, 3, 4, 0, 1, 2]), expected);
}

#[test]
fn the_model_is_centred_and_scaled_and_its_own_normals_stay() {
    let mut moved = mesh(&[5.0, 10.0, 15.0, 9.0, 10.0, 15.0, 5.0, 12.0, 15.0], &[0, 1, 2], -1);
    moved.normals = vec![1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0];
    moved.texcoords = vec![0.0, 0.0, 1.0, 0.25, 0.5, 1.0];
    let given = moved.normals.clone();
    let made = shown(&payload(vec![moved], vec![], vec![]), Limits::STANDARD).expect("shown");
    assert_eq!((made.unit, made.is_physical, made.is_clear), (0.5, false, false));
    let model = solid(&made.solid);
    let mesh = &model.meshes()[0];
    assert_eq!(mesh.positions.floats().collect::<Vec<_>>(), [-1.0, -0.5, 0.0, 1.0, -0.5, 0.0, -1.0, 0.5, 0.0]);
    assert_eq!(mesh.normals.floats().collect::<Vec<_>>(), given);
    assert_eq!(mesh.texcoords.floats().collect::<Vec<_>>(), [0.0, 1.0, 1.0, 0.75, 0.5, 0.0]);
    assert_eq!(mesh.indices.integers().collect::<Vec<_>>(), [0, 1, 2]);
}

#[test]
fn a_model_without_a_size_keeps_its_scale() {
    for size in [0.0, 1e-39] {
        let positions = TRIANGLE.map(|value| value * size);
        let made = shown(&payload(vec![mesh(&positions, &[0, 1, 2], -1)], vec![], vec![]), Limits::STANDARD);
        assert_eq!(made.expect("shown").unit, 1.0);
    }
}

#[test]
fn meshes_without_a_material_get_a_plain_one_while_there_is_room() {
    let full = Limits::STANDARD.materials;
    for (count, expected) in [(0, 0), (3, 3), (full - 1, full as i32 - 1), (full, -1)] {
        let materials = vec![material(1.0, -1, Lighting::Lambert); count];
        let made = shown(&payload(vec![mesh(&TRIANGLE, &[0, 1, 2], -1)], materials, vec![]), Limits::STANDARD);
        let made = made.expect("shown");
        let model = solid(&made.solid);
        assert_eq!(model.meshes()[0].material, expected);
        assert_eq!(model.materials().len(), (count + 1).min(full));
        if let Ok(index) = usize::try_from(expected) {
            let plain = &model.materials()[index];
            assert_eq!((plain.color, plain.metalness, plain.roughness), ([1.0; 4], 0.0, 1.0));
            assert_eq!((plain.texture, plain.lighting, plain.double_sided), (-1, Lighting::Blinn as u32, false));
        }
    }
}

#[test]
fn a_texture_replaces_the_color_and_only_physical_materials_keep_their_finish() {
    let materials = vec![material(1.0, 0, Lighting::Phong), material(1.0, -1, Lighting::PhysicallyBased)];
    let faces = vec![mesh(&TRIANGLE, &[0, 1, 2], 0), mesh(&TRIANGLE, &[0, 1, 2], 1)];
    let made = shown(&payload(faces, materials, vec![texture(250)]), Limits::STANDARD).expect("shown");
    assert_eq!((made.is_physical, made.is_clear), (true, false));
    let model = solid(&made.solid);
    let [textured, physical, _] = model.materials() else { panic!("materials") };
    assert_eq!((textured.color, textured.metalness, textured.roughness), ([1.0; 4], 0.0, 1.0));
    assert_eq!((textured.lighting, textured.double_sided), (Lighting::Phong as u32, true));
    assert_eq!((physical.color, physical.metalness, physical.roughness), ([0.2, 0.3, 0.4, 1.0], 0.25, 0.75));
    assert_eq!(physical.lighting, Lighting::PhysicallyBased as u32);
    assert_eq!(model.textures()[0].rgba, texture(250).pixels);
}

#[test]
fn one_clear_material_blends_and_makes_the_physical_ones_diffuse() {
    for (alpha, pixel, blends) in [(0.999, 255, true), (1.0, 249, true), (1.0, 250, false)] {
        let materials = vec![material(alpha, 0, Lighting::Blinn), material(1.0, -1, Lighting::PhysicallyBased)];
        let made = shown(
            &payload(vec![mesh(&TRIANGLE, &[0, 1, 2], 0)], materials, vec![texture(pixel)]),
            Limits::STANDARD,
        )
        .expect("shown");
        assert_eq!((made.is_physical, made.is_clear), (true, blends));
        let model = solid(&made.solid);
        assert_eq!(model.materials()[0].surface.coverage, if blends { 2 } else { 0 });
        let expected = if blends { Lighting::Lambert } else { Lighting::PhysicallyBased };
        assert_eq!(model.materials()[1].lighting, expected as u32);
        assert_eq!(model.materials()[1].surface.coverage, 0);
    }
}

#[test]
fn a_damaged_payload_is_refused() {
    let bytes = payload(vec![mesh(&TRIANGLE, &[0, 1, 3], -1)], vec![], vec![]);
    assert_eq!(shown(&bytes, Limits::STANDARD), Err(Error::Malformed));
    assert_eq!(wireframe(&bytes, 0.001, DEFAULT_MOST_TRIANGLES), Err(Error::Malformed));
}

#[test]
fn the_wireframe_draws_each_edge_and_is_bounded() {
    let faces = |bytes: &[u8]| solid(bytes).meshes()[0].indices.len() / 3;
    let repeated = |count: usize| payload(vec![mesh(&TRIANGLE, &[0, 1, 2].repeat(count), -1)], vec![], vec![]);
    let many = repeated(1000);
    for (most, expected) in [(1000, 1000), (999, 500), (100, 100), (30, 30)] {
        let wire = wireframe(&many, 0.001, NonZeroUsize::new(most).expect("limit")).expect("wire");
        assert_eq!(faces(&wire), 6 * expected);
    }
    assert_eq!(faces(&wireframe(&repeated(100_001), 0.001, DEFAULT_MOST_TRIANGLES).expect("wire")), 6 * 50_001);
}

#[test]
fn the_wireframe_keeps_materials_and_textures_and_may_have_no_meshes() {
    let materials = vec![material(0.5, 0, Lighting::Constant)];
    let made = shown(
        &payload(vec![mesh(&TRIANGLE, &[0, 0, 0], 0)], materials, vec![texture(255)]),
        Limits::STANDARD,
    )
    .expect("shown");
    let wire = wireframe(&made.solid, 0.001, DEFAULT_MOST_TRIANGLES).expect("wire");
    assert_eq!(wire[8..20], [2, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0]);
    let end = wire.len();
    assert_eq!(wire[20..end], made.solid[20..end]);
}

#[test]
fn a_picture_obeys_the_limits_and_must_be_an_image() {
    let png = [
        137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 1, 0, 0, 0, 1, 8, 6, 0, 0, 0, 31, 21,
        196, 137, 0, 0, 0, 11, 73, 68, 65, 84, 120, 156, 99, 248, 15, 4, 0, 9, 251, 3, 253, 251, 94, 107, 43, 0, 0, 0,
        0, 73, 69, 78, 68, 174, 66, 96, 130,
    ];
    let read = picture(&png, Limits::STANDARD).expect("picture");
    assert_eq!((read.width, read.height, read.pixels.len()), (1, 1, 4));
    assert_eq!(picture(b"not an image", Limits::STANDARD), None);
    assert_eq!(picture(&png, Limits { file_bytes: 64, ..Limits::STANDARD }), None);
}
