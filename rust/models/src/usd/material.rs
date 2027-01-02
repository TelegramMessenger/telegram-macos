use super::files::resolve;
use super::mesh::{self, Interpolation};
use super::stage::Stage;
use super::symbols::Sym;
use super::value::Value;
use crate::payload::{Lighting, Material};
use crate::{Assembly, Error};

const MAX_CONNECTIONS: usize = 8;
const MAX_FACE_COLORS: usize = 16;

enum Input {
    Missing,
    Value(Value),
    Texture(u32, Sym),
}

pub fn display_color(stage: &Stage, node: u32) -> [f32; 4] {
    let single = |name: &str, width: usize| {
        let key = stage.symbols.find(name)?;
        let mut at = node;
        while stage.value(at, key).is_none() && at != 0 {
            at = stage.nodes[at as usize].parent;
        }
        let interpolation = stage.attribute(at, key)?.interpolation;
        if at != node && interpolation.is_some_and(|text| stage.text(text) != "constant") {
            return None;
        }
        let values = stage.value(at, key)?.number_values()?;
        let repeats = values.len() >= width
            && values.len().is_multiple_of(width)
            && (width..values.len()).all(|at| values.get_f32(at) == values.get_f32(at - width));
        repeats.then(|| std::array::from_fn::<f32, 3, _>(|at| clamped(values.get_f32(at % width), 1.0)))
    };
    let [red, green, blue] = single("primvars:displayColor", 3).unwrap_or([1.0; 3]);
    let [opacity, ..] = single("primvars:displayOpacity", 1).unwrap_or([1.0; 3]);
    [red, green, blue, opacity]
}

pub fn face_colors(stage: &Stage, node: u32, taken: &[bool]) -> Option<Vec<([f32; 4], Vec<usize>)>> {
    let primvar = mesh::primvar(stage, node, "primvars:displayColor", 3, Interpolation::Constant)?;
    if !matches!(primvar.interpolation, Interpolation::Uniform) {
        return None;
    }
    let values = primvar.values.as_ref()?;
    let opacity = display_color(stage, node)[3];
    let mut groups: Vec<([f32; 4], Vec<usize>)> = Vec::new();
    for face in (0..taken.len()).filter(|&face| !taken[face]) {
        let at = (primvar.index(0, face, 0) as usize).checked_mul(3)?;
        if at >= values.len() / 3 * 3 {
            return None;
        }
        let [red, green, blue] = std::array::from_fn(|axis| clamped(values.get(at + axis), 1.0));
        let color = [red, green, blue, opacity];
        match groups.iter().position(|group| group.0 == color) {
            Some(found) => groups[found].1.push(face),
            None if groups.len() < MAX_FACE_COLORS => groups.push((color, vec![face])),
            None => return None,
        }
    }
    (!groups.is_empty()).then_some(groups)
}

pub fn unbound(color: [f32; 4], double_sided: bool, assembly: &mut Assembly) -> Result<i32, Error> {
    let tinted = color != [1.0; 4] && assembly.material_count() < assembly.limits().max_materials / 2;
    let color = if tinted { color } else { [1.0; 4] };
    let mut key = String::from(if double_sided { "\0\0" } else { "\0" });
    if tinted {
        key.extend(color.map(|value| format!(" {}", value.to_bits())));
    }
    assembly.material(&key, |_| {
        Ok(Material {
            color,
            metalness: 0.0,
            roughness: 0.484_529_2,
            texture: -1,
            lighting: Lighting::Blinn,
            double_sided,
        })
    })
}

pub fn material(
    stage: &mut Stage,
    path: &str,
    color: [f32; 4],
    double_sided: bool,
    assembly: &mut Assembly,
) -> Result<i32, Error> {
    let Some(node) = stage.node_at(path) else { return unbound(color, double_sided, assembly) };
    if stage.text(stage.nodes[node as usize].type_name) != "Material" {
        return unbound(color, double_sided, assembly);
    }
    let Some(surface) = surface(stage, node) else { return unbound(color, double_sided, assembly) };
    let key = if double_sided { format!("{path}\0") } else { path.to_string() };
    assembly.material(&key, |assembly| {
        let mut result = Material {
            color: [1.0; 4],
            metalness: 0.0,
            roughness: 0.5,
            texture: -1,
            lighting: Lighting::PhysicallyBased,
            double_sided,
        };
        let mut diffuse = [0.18f32; 3];
        match input(stage, surface, "diffuseColor") {
            Input::Value(value) => {
                if let Some(color) = value.number_values()
                    && color.len() == 3
                {
                    diffuse = [
                        clamped(color.get_f32(0), 1.0),
                        clamped(color.get_f32(1), 1.0),
                        clamped(color.get_f32(2), 1.0),
                    ];
                }
            }
            Input::Texture(texture, file) => result.texture = image(stage, file, texture, assembly),
            Input::Missing => {}
        }
        if result.texture < 0 {
            let color = crate::color::from_linear_display_p3(diffuse);
            result.color = [color[0], color[1], color[2], 1.0];
        }
        let cutoff = match input(stage, surface, "opacityThreshold") {
            Input::Value(value) => value.double().unwrap_or(0.0),
            _ => 0.0,
        };
        if cutoff <= 0.0
            && let Input::Value(value) = input(stage, surface, "opacity")
            && let Some(number) = value.double()
        {
            result.color[3] = clamped(number as f32, 1.0);
        }
        if let Input::Value(value) = input(stage, surface, "metallic")
            && let Some(number) = value.double()
        {
            result.metalness = clamped(number as f32, 0.0);
        }
        if let Input::Value(value) = input(stage, surface, "roughness")
            && let Some(number) = value.double()
        {
            result.roughness = clamped(number as f32, 0.5);
        }
        Ok(result)
    })
}

fn image(stage: &Stage, file: Sym, texture: u32, assembly: &mut Assembly) -> i32 {
    let file = stage.text(file);
    for opinion in stage.opinions(texture) {
        let Some(layer) = stage.layer_name(opinion.layer) else { continue };
        let Some(path) = resolve(file, layer) else { continue };
        let index = assembly.texture(&path, || stage.files.file(&path));
        if index >= 0 {
            return index;
        }
    }
    -1
}

fn split(stage: &mut Stage, text: &str) -> Option<(u32, String)> {
    let dot = text.rfind('.')?;
    let node = stage.node_at(&text[..dot])?;
    Some((node, text[dot + 1..].to_string()))
}

fn info_is(stage: &Stage, node: u32, expected: &str) -> bool {
    stage
        .value(node, stage.symbols.known.info_id)
        .and_then(Value::text)
        .is_some_and(|text| stage.text(text) == expected)
}

fn surface(stage: &mut Stage, material: u32) -> Option<u32> {
    if let Some(output) = stage.symbols.find("outputs:surface")
        && let Some(target) = stage.target(material, output)
        && let Some((found, _)) = split(stage, &target)
        && info_is(stage, found, "UsdPreviewSurface")
    {
        return Some(found);
    }
    stage.nodes[material as usize].children.iter().copied().find(|&child| info_is(stage, child, "UsdPreviewSurface"))
}

fn input(stage: &mut Stage, shader: u32, name: &str) -> Input {
    let mut node = shader;
    let mut property = format!("inputs:{name}");
    for _ in 0..MAX_CONNECTIONS {
        let Some(symbol) = stage.symbols.find(&property) else { break };
        let Some(target) = stage.target(node, symbol) else { break };
        let Some((found, found_property)) = split(stage, &target) else { break };
        if info_is(stage, found, "UsdUVTexture") {
            if let Some(file) = stage.value(found, stage.symbols.known.inputs_file).and_then(Value::text) {
                return Input::Texture(found, file);
            }
            return Input::Missing;
        }
        node = found;
        property = found_property;
    }
    match stage.symbols.find(&property).and_then(|symbol| stage.value(node, symbol)) {
        Some(value) => Input::Value(value.clone()),
        None => Input::Missing,
    }
}

fn clamped(value: f32, fallback: f32) -> f32 {
    if !value.is_finite() {
        return fallback;
    }
    let low = if 0.0 >= value { 0.0 } else { value };
    if 1.0 < low { 1.0 } else { low }
}
