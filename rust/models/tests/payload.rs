use loom_model_payload::{Error, Limits, decode};
use telegram_model_wireframe::DEFAULT_MOST_TRIANGLES;
use telegram_models::viewer::{shown, wireframe};
use telegram_models::{Clip, Joint, Lighting, Material, Mesh, Payload, Texture, Track};

fn sample() -> Payload {
    let mesh = |positions: &[f32], indices: &[u32], material| Mesh {
        positions: positions.to_vec(),
        normals: Vec::new(),
        texcoords: Vec::new(),
        indices: indices.to_vec(),
        material,
        joint_indices: Vec::new(),
        joint_weights: Vec::new(),
    };
    let mut triangle = mesh(&[0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 0.0], &[0, 1, 2], 1);
    triangle.normals = [0.0, 0.0, 1.0].repeat(3);
    triangle.texcoords = vec![0.0, 0.0, 1.0, 0.0, 0.0, 1.0];
    let quad = mesh(&[0.0, 0.0, 1.0, 1.0, 0.0, 1.0, 1.0, 1.0, 1.0, 0.0, 1.0, 1.0], &[0, 1, 2, 0, 2, 3], -1);
    let material = |color, texture, lighting| Material {
        color,
        metalness: 0.2,
        roughness: 0.7,
        texture,
        lighting,
        double_sided: texture == 0,
    };
    Payload {
        meshes: vec![triangle, quad],
        materials: vec![
            material([1.0, 0.5, 0.25, 1.0], -1, Lighting::PhysicallyBased),
            material([1.0, 1.0, 1.0, 0.5], 0, Lighting::Blinn),
        ],
        textures: vec![Texture { width: 2, height: 2, pixels: (0..16).collect() }],
        ..Payload::default()
    }
}

fn skinned() -> Payload {
    let mut payload = sample();
    payload.meshes.truncate(1);
    payload.meshes[0].joint_indices = vec![0, 0, 0, 0, 0, 1, 0, 0, 1, 0, 0, 0];
    payload.meshes[0].joint_weights = vec![1.0, 0.0, 0.0, 0.0, 0.5, 0.5, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0];
    let joint = |name: &str, parent, height: f32| {
        let mut inverse_bind = [0.0; 16];
        for at in [0, 5, 10, 15] {
            inverse_bind[at] = 1.0;
        }
        inverse_bind[13] = -height;
        Joint {
            name: name.to_owned(),
            parent,
            translation: [0.0, height, 0.0],
            rotation: [0.0, 0.0, 0.0, 1.0],
            scale: [1.0; 3],
            inverse_bind,
        }
    };
    payload.skeleton = Some(vec![joint("base", -1, 0.0), joint("tip", 0, 1.0)]);
    let half = std::f32::consts::FRAC_1_SQRT_2;
    payload.animations = vec![Clip {
        name: "bend".to_owned(),
        duration: 1.0,
        tracks: vec![Track {
            joint: 1,
            times: vec![0.0, 0.5, 1.0],
            translations: vec![0.0, 1.0, 0.0, 0.0, 1.1, 0.0, 0.0, 1.0, 0.0],
            rotations: vec![0.0, 0.0, 0.0, 1.0, 0.0, 0.0, half, half, 0.0, 0.0, 0.0, 1.0],
            scales: vec![1.0; 9],
        }],
    }];
    payload
}

fn refusal(bytes: &[u8], limits: Limits) -> Option<Error> {
    decode(bytes, limits).err()
}

fn refused(name: &str, mut payload: Payload, change: impl FnOnce(&mut Payload)) {
    assert_eq!(refusal(&payload.encode(), Limits::STANDARD), None, "{name}");
    change(&mut payload);
    assert!(refusal(&payload.encode(), Limits::STANDARD).is_some(), "{name}");
}

fn patched(bytes: &[u8], at: usize, value: u32) -> Vec<u8> {
    let mut bytes = bytes.to_vec();
    bytes[at..at + 4].copy_from_slice(&value.to_le_bytes());
    bytes
}

#[test]
fn both_versions_come_back_unchanged_and_refuse_every_other_length() {
    for (payload, version) in [(sample(), 1), (skinned(), 2)] {
        let bytes = payload.encode();
        assert_eq!(bytes[4], version);
        assert_eq!(decode(&bytes, Limits::STANDARD).expect("payload").encoded(), bytes);
        for length in 0..bytes.len() {
            assert!(refusal(&bytes[..length], Limits::STANDARD).is_some(), "{length}");
        }
        assert!(refusal(&[&bytes[..], &[0]].concat(), Limits::STANDARD).is_some());
    }
}

#[test]
fn huge_counts_are_refused() {
    let bytes = sample().encode();
    let mesh = 20 + 2 * 36 + 8 + 16;
    for value in [u32::MAX, i32::MAX as u32, 1_500_001] {
        assert!(refusal(&patched(&bytes, mesh, value), Limits::STANDARD).is_some());
        assert!(refusal(&patched(&bytes, mesh + 4, value), Limits::STANDARD).is_some());
    }
    assert_eq!(refusal(&patched(&bytes, 8, u32::MAX), Limits::STANDARD), Some(Error::LimitExceeded));
    assert_eq!(refusal(&patched(&bytes, 20 + 2 * 36, 4096), Limits::STANDARD), Some(Error::LimitExceeded));
}

#[test]
fn values_references_and_sizes_are_checked() {
    for value in [f32::NAN, f32::INFINITY, f32::NEG_INFINITY] {
        refused("position", sample(), |payload| payload.meshes[1].positions[4] = value);
        refused("normal", sample(), |payload| payload.meshes[0].normals[0] = value);
        refused("roughness", sample(), |payload| payload.materials[0].roughness = value);
    }
    refused("index", sample(), |payload| payload.meshes[0].indices[2] = 3);
    refused("material above", sample(), |payload| payload.meshes[0].material = 2);
    refused("material below", sample(), |payload| payload.meshes[0].material = -2);
    refused("texture", sample(), |payload| payload.materials[1].texture = 1);
    refused("pixels", sample(), |payload| payload.textures[0].pixels.truncate(15));
    refused("width", sample(), |payload| payload.textures[0].width = 2048);
    refused("texcoords", sample(), |payload| payload.meshes[0].texcoords.truncate(5));
    refused("positions", sample(), |payload| payload.meshes[0].positions.truncate(8));
    refused("no meshes", sample(), |payload| payload.meshes.clear());
}

#[test]
fn skeletons_weights_and_clips_are_checked() {
    let joints = |payload: &mut Payload, change: fn(&mut [Joint])| change(payload.skeleton.as_mut().expect("joints"));
    refused("cycle", skinned(), |payload| joints(payload, |joints| joints[0].parent = 1));
    refused("self", skinned(), |payload| joints(payload, |joints| joints[1].parent = 1));
    refused("rotation", skinned(), |payload| joints(payload, |joints| joints[0].rotation = [0.0; 4]));
    refused("name", skinned(), |payload| joints(payload, |joints| joints[0].name = "bad\0name".to_owned()));
    refused("joint", skinned(), |payload| payload.meshes[0].joint_indices[0] = 9);
    refused("weight", skinned(), |payload| payload.meshes[0].joint_weights[0] = 0.5);
    refused("negative", skinned(), |payload| payload.meshes[0].joint_weights[..2].copy_from_slice(&[-0.2, 1.2]));
    refused("order", skinned(), |payload| payload.animations[0].tracks[0].times = vec![0.0, 0.8, 0.4]);
    refused("duration", skinned(), |payload| payload.animations[0].tracks[0].times = vec![0.0, 0.5, 2.0]);
    refused("track", skinned(), |payload| {
        let track = payload.animations[0].tracks[0].clone();
        payload.animations[0].tracks.push(track);
    });
}

#[test]
fn an_event_lies_within_its_clip() {
    let mut bytes = skinned().encode();
    let clip = bytes.windows(4).rposition(|name| name == b"bend").expect("clip");
    bytes[clip + 12] = 1;
    for (time, is_refused) in [(1.0f32, false), (5.0, true)] {
        let event = [&bytes[..], &time.to_le_bytes(), &4u32.to_le_bytes(), b"late"].concat();
        assert_eq!(refusal(&event, Limits::STANDARD).is_some(), is_refused);
    }
}

#[test]
fn limits_the_reserved_word_and_the_version_are_checked() {
    let bytes = skinned().encode();
    for limits in [
        Limits { joints: 1, ..Limits::STANDARD },
        Limits { clips: 0, ..Limits::STANDARD },
        Limits { payload_bytes: 64, ..Limits::STANDARD },
    ] {
        assert_eq!(refusal(&bytes, limits), Some(Error::LimitExceeded));
    }
    assert!(refusal(&patched(&bytes, 4, 4), Limits::STANDARD).is_some());
    assert!(refusal(&patched(&bytes, 28, 1), Limits::STANDARD).is_some());
}

#[test]
fn twenty_thousand_damaged_payloads_are_refused_or_shown() {
    let base = sample().encode();
    let extremes = [0, 1, 2, 3, 0x7fff_ffff, 0x8000_0000, 0xffff_ffff, 0xffff_fffe, 0x7f80_0000, 0x7fc0_0000];
    let mut state = 0x9e37_79b9_7f4a_7c15u64;
    let mut random = |below: usize| {
        state ^= state << 13;
        state ^= state >> 7;
        state ^= state << 17;
        (state % below as u64) as usize
    };
    let mut accepted = 0;
    for _ in 0..20_000 {
        let mut bytes = base.clone();
        for _ in 0..=random(4) {
            let at = random(bytes.len() - 4);
            match random(3) {
                0 => bytes[at] ^= 1 << random(8),
                1 => bytes = patched(&bytes, at, extremes[random(extremes.len())]),
                _ => bytes[at] = random(256) as u8,
            }
        }
        if decode(&bytes, Limits::STANDARD).is_ok() {
            accepted += 1;
            let made = shown(&bytes, Limits::STANDARD).expect("shown");
            if decode(&made.solid, Limits::STANDARD).is_ok() {
                wireframe(&made.solid, 0.001, DEFAULT_MOST_TRIANGLES).expect("wire");
            }
        }
    }
    assert!(accepted > 0);
}

#[test]
fn preview_refuses_empty_mesh_lists_and_partial_vertices() {
    let header = [0x334d_4754u32, 1, 0, 0, 0].map(u32::to_le_bytes);
    assert_eq!(decode(header.as_flattened(), Limits::STANDARD).err(), Some(Error::Empty));
    for positions in [&[1f32, 2., 3., -4., 5., -6., 100., 200.][..], &[1., 2.]] {
        let mut data = header.as_flattened().to_vec();
        data[16] = 1;
        data.extend([(positions.len() / 3) as u32, 1, 0, u32::MAX].map(u32::to_le_bytes).as_flattened());
        data.extend(positions.iter().flat_map(|value| value.to_le_bytes()));
        data.extend([0; 12]);
        assert!(decode(&data, Limits::STANDARD).is_err(), "{positions:?}");
    }
}

#[test]
fn preview_plugin_imports_both_robot_containers_with_six_clips() {
    let import = |binary| loom_gltf::encoded_payload(&loom_gltf::robot(binary), Limits::PLUGIN.into(), None).unwrap();
    let bytes = import(true);
    assert_eq!(bytes, import(false));
    assert_eq!(&bytes[20..24], &[19, 0, 0, 0]);
    assert_eq!(decode(&bytes, Limits::PLUGIN).unwrap().summary().clips, 6);
}

#[test]
fn preview_gltf_refusals_distinguish_damage_from_limits() {
    use loom_gltf::{Error, encoded_payload, robot};

    let plugin = Limits::PLUGIN.into();
    assert_eq!(encoded_payload(b"nope", plugin, None), Err(Error::NotGltf));
    let tight = Limits { joints: 4, ..Limits::PLUGIN };
    let mut glb = robot(true);
    assert!(matches!(encoded_payload(&glb, tight.into(), None), Err(Error::LimitExceeded(_))));
    glb[8] = glb[8].wrapping_add(1);
    assert!(matches!(encoded_payload(&glb, plugin, None), Err(Error::Malformed(_))));
    let excess = vec![0x20; Limits::UNTRUSTED.file_bytes + 1];
    assert!(matches!(encoded_payload(&excess, Limits::UNTRUSTED.into(), None), Err(Error::LimitExceeded(_))));
}
