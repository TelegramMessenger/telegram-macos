use loom_gltf::{Options, encoded_payload};
use loom_model_payload::{Limits, decode};

use crate::payload::Texture;

const TRIANGLE: [f32; 9] = [0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 0.0];

pub fn picture(image: &[u8], limits: Limits) -> Option<Texture> {
    let size = image.len();
    let mut json = format!(
        r#"{{"asset":{{"version":"2.0"}},"scenes":[{{"nodes":[0]}}],"nodes":[{{"mesh":0}}],"meshes":[{{"primitives":[{{"attributes":{{"POSITION":0}}}}]}}],
"materials":[{{"alphaMode":"BLEND","pbrMetallicRoughness":{{"baseColorTexture":{{"index":0}}}}}}],"textures":[{{"source":0}}],"images":[{{"bufferView":1}}],
"accessors":[{{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3","min":[0,0,0],"max":[1,1,0]}}],
"bufferViews":[{{"buffer":0,"byteLength":36}},{{"buffer":0,"byteOffset":36,"byteLength":{size}}}],"buffers":[{{"byteLength":{}}}]}}"#,
        size + 36
    )
    .into_bytes();
    json.resize(json.len().next_multiple_of(4), b' ');
    let mut binary: Vec<u8> = TRIANGLE.into_iter().flat_map(f32::to_le_bytes).collect();
    binary.extend_from_slice(image);
    binary.resize(binary.len().next_multiple_of(4), 0);

    let mut file = b"glTF\x02\0\0\0".to_vec();
    let total = u32::try_from(28 + json.len() + binary.len()).ok()?;
    file.extend(total.to_le_bytes());
    for (kind, chunk) in [(b"JSON", &json), (b"BIN\0", &binary)] {
        file.extend((chunk.len() as u32).to_le_bytes());
        file.extend(kind);
        file.extend(chunk);
    }
    let payload = encoded_payload(&file, Options::from(limits), None).ok()?;
    let model = decode(&payload, limits).ok()?;
    let texture = model.textures().first()?;
    Some(Texture { width: texture.width, height: texture.height, pixels: texture.rgba.to_vec() })
}
