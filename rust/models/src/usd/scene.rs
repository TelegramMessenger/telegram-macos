use super::bytes::Bytes;
use super::files::{self, Files};
use super::gprim;
use super::material;
use super::mesh::{self, FloatArray, Interpolation, Primvar};
use super::skeleton::{self, Skeleton};
use super::skin;
use super::stage::{Binding, Stage, flag};
use super::symbols::{Sym, Symbols};
use super::transform;
use super::value::Value;
use crate::math::{self, IDENTITY, Mat4, Vec3};
use crate::payload::{Clip, Payload};
use crate::polygon;
use crate::source::{ABSENT, Corner, MeshSource, Resources};
use crate::{Assembly, Error, Limits};
use std::collections::{HashMap, HashSet};
use std::rc::Rc;

const MAX_CONVERTED: usize = 1 << 27;
const MAX_INSTANCED_NODES: usize = 1 << 14;
const MAX_INSTANCER_DEPTH: usize = 4;
const Z_UP_TO_Y_UP: Mat4 = [1.0, 0.0, 0.0, 0.0, 0.0, 0.0, -1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0];

struct Placement {
    node: u32,
    world: Mat4,
    material: Option<Binding>,
    skeleton: Option<Rc<str>>,
    instance: bool,
}

struct Scene<'a, 'r> {
    stage: Stage<'r>,
    has_render_purpose: bool,
    assembly: Assembly<'a>,
    placements: Vec<Placement>,
    skeletons: Vec<(u32, Mat4)>,
    animations: Vec<u32>,
    converted: usize,
    material_indices: HashMap<String, i32>,
    instancer_depth: usize,
    instanced_nodes: usize,
    repeated: HashSet<u32>,
}

pub fn payload<'a>(
    bytes: &'a [u8],
    limits: Limits,
    resources: &'a dyn Resources,
    threads: usize,
) -> Result<Payload, Error> {
    let mut files =
        Files::new(usize::try_from(limits.max_file_size).unwrap_or(usize::MAX), files::is_archive(bytes), resources);
    files.threads = threads;
    let mut symbols = Symbols::new();
    let (layer, name) = files.layer(Bytes::new(bytes), "", 0, &mut symbols)?;
    let stage = Stage::new(layer, name, symbols, files)?;
    let scene = Scene {
        stage,
        has_render_purpose: false,
        assembly: Assembly::new(limits, resources),
        placements: Vec::new(),
        skeletons: Vec::new(),
        animations: Vec::new(),
        converted: 0,
        material_indices: HashMap::new(),
        instancer_depth: 0,
        instanced_nodes: 0,
        repeated: HashSet::new(),
    };
    scene.payload()
}

impl Scene<'_, '_> {
    fn payload(mut self) -> Result<Payload, Error> {
        let z_up = self
            .stage
            .symbols
            .find("upAxis")
            .and_then(|key| self.stage.metadata(key))
            .and_then(|value| value.text())
            .is_some_and(|axis| self.stage.text(axis) == "Z");
        let root = z_up.then_some(Z_UP_TO_Y_UP);
        self.has_render_purpose = (1..self.stage.nodes.len()).any(|node| self.purpose(node as u32) == Some("render"));
        self.visit(0, root.unwrap_or(IDENTITY), root.as_ref(), None, None)?;
        let limits = *self.assembly.limits();
        let mut skeleton: Option<Skeleton> = None;
        let mut world = IDENTITY;
        let bound: HashSet<Rc<str>> =
            self.placements.iter().filter_map(|placement| placement.skeleton.clone()).collect();
        for index in 0..self.skeletons.len() {
            let (node, candidate_world) = self.skeletons[index];
            if !bound.is_empty() && !bound.contains(self.stage.node_path(node).as_str()) {
                continue;
            }
            if let Some(found) = skeleton::read(&self.stage, node, &candidate_world, &limits)? {
                skeleton = Some(found);
                world = candidate_world;
                break;
            }
        }
        let mut placements = std::mem::take(&mut self.placements);
        placements.sort_by_key(|placement| placement.instance);
        for placement in placements {
            match self.add(&placement, skeleton.as_ref(), &world) {
                Err(Error::TooComplex) if placement.instance => break,
                added => added?,
            }
        }
        let mut clips: Vec<Clip> = Vec::new();
        if let Some(skeleton) = &skeleton {
            let mut keyframes = 0usize;
            let mut names: HashSet<String> = HashSet::new();
            let animations = std::mem::take(&mut self.animations);
            for node in animations {
                self.convert(node)?;
                if let Some(clip) = skeleton.clip(&self.stage, node, &world, &limits, &mut keyframes, &mut names)? {
                    if clips.len() >= limits.max_animation_clips {
                        return Err(Error::TooComplex);
                    }
                    clips.push(clip);
                }
            }
        }
        self.assembly.finish(skeleton.map(|skeleton| skeleton.joints), clips)
    }

    fn purpose(&self, node: u32) -> Option<&str> {
        let value = self.stage.value(node, self.stage.symbols.known.purpose)?;
        value.text().map(|text| self.stage.text(text))
    }

    fn visit(
        &mut self,
        node: u32,
        parent: Mat4,
        root: Option<&Mat4>,
        material: Option<Binding>,
        skeleton: Option<Rc<str>>,
    ) -> Result<(), Error> {
        let mut world = parent;
        let mut material = material;
        let mut skeleton = skeleton;
        if node != 0 {
            let entry = &self.stage.nodes[node as usize];
            if !entry.active || entry.specifier != super::layer::Specifier::Define {
                return Ok(());
            }
            let known = &self.stage.symbols.known;
            let invisible = self
                .stage
                .value(node, known.visibility)
                .and_then(Value::text)
                .is_some_and(|text| self.stage.text(text) == "invisible");
            let hidden = match self.purpose(node) {
                Some("guide") => true,
                Some("proxy") => self.has_render_purpose,
                _ => false,
            };
            if invisible || hidden {
                return Ok(());
            }
            let (local, resets) = transform::local(&self.stage, node)?;
            world = if resets {
                root.map_or(local, |root| math::mul_mat4(root, &local))
            } else {
                math::mul_mat4(&parent, &local)
            };
            material = self.stage.material_binding(node, material);
            let key = self.stage.symbols.known.skel_skeleton;
            skeleton = self.stage.target(node, key).or(skeleton);
        }
        if self.instancer_depth > 0 {
            self.instanced_nodes += 1;
            self.repeated.insert(node);
        }
        let kind = match self.stage.text(self.stage.nodes[node as usize].type_name) {
            "Mesh" => 0,
            "Cube" | "Sphere" | "Cylinder" | "Cone" | "Capsule" if self.instancer_depth > 0 => 0,
            "Skeleton" => 1,
            "SkelAnimation" => 2,
            "Material" | "Shader" | "GeomSubset" => 3,
            "PointInstancer" => 4,
            _ => 5,
        };
        match kind {
            0 => self.placements.push(Placement {
                node,
                world,
                material: clone_binding(&material),
                skeleton: skeleton.clone(),
                instance: self.instancer_depth > 0,
            }),
            1 => self.skeletons.push((node, world)),
            2 => self.animations.push(node),
            3 => return Ok(()),
            4 if self.instance(node, &world, root, material.as_ref(), skeleton.as_ref())? => return Ok(()),
            _ => {
                if let Some(shape) = gprim::shape(&self.stage, node) {
                    self.add_shape(&shape, node, &world, material.as_ref())?;
                }
            }
        }
        let children = self.stage.nodes[node as usize].children.clone();
        for child in children {
            self.visit(child, world, root, clone_binding(&material), skeleton.clone())?;
        }
        Ok(())
    }

    fn material_index(&mut self, node: u32, binding: Option<&Binding>, double_sided: bool) -> Result<i32, Error> {
        let color = material::display_color(&self.stage, node);
        let Some(binding) = binding else { return material::unbound(color, double_sided, &mut self.assembly) };
        let path = binding.path.clone();
        let key = format!("{}{:?}{path}", if double_sided { "2" } else { "1" }, color.map(f32::to_bits));
        if let Some(&index) = self.material_indices.get(&key) {
            return Ok(index);
        }
        let index = material::material(&mut self.stage, &path, color, double_sided, &mut self.assembly)?;
        self.material_indices.insert(key, index);
        Ok(index)
    }

    fn instance(
        &mut self,
        node: u32,
        world: &Mat4,
        root: Option<&Mat4>,
        material: Option<&Binding>,
        skeleton: Option<&Rc<str>>,
    ) -> Result<bool, Error> {
        let Some(key) = self.stage.symbols.find("prototypes") else { return Ok(false) };
        let paths = self.stage.targets(node, key);
        let prototypes: Vec<Option<u32>> = paths.iter().map(|path| self.stage.node_at(path)).collect();
        let indices = self.stage.symbols.find("protoIndices").and_then(|key| mesh::integers(&self.stage, node, key));
        let floats = |name: &str| -> Vec<f32> {
            let values = self.stage.value_named(node, name).and_then(Value::number_values);
            values.map_or_else(Vec::new, |values| (0..values.len()).map(|index| values.get_f32(index)).collect())
        };
        let (positions, scales) = (floats("positions"), floats("scales"));
        let mut orientations = floats("orientationsf");
        if orientations.is_empty() {
            orientations = floats("orientations");
        }
        let Some(indices) = indices else { return Ok(false) };
        if prototypes.is_empty() || positions.is_empty() {
            return Ok(false);
        }
        if self.instancer_depth >= MAX_INSTANCER_DEPTH {
            return Ok(true);
        }
        self.instancer_depth += 1;
        for (at, &position) in positions.as_chunks::<3>().0.iter().enumerate().take(indices.len()) {
            if self.instanced_nodes >= MAX_INSTANCED_NODES {
                break;
            }
            let index = usize::try_from(indices.get(at)).ok();
            let Some(&Some(prototype)) = index.and_then(|index| prototypes.get(index)) else { continue };
            let mut placed = math::mul_mat4(world, &transform::translation(position));
            if let Some(&[w, x, y, z]) = orientations.as_chunks::<4>().0.get(at) {
                let turn = math::matrix4_from_quaternion(math::real_first_quaternion(w, x, y, z));
                placed = math::mul_mat4(&placed, &turn);
            }
            if let Some(&size) = scales.as_chunks::<3>().0.get(at) {
                placed = math::mul_mat4(&placed, &transform::scale(size));
            }
            self.visit(prototype, placed, root, material.map(clone), skeleton.cloned())?;
        }
        self.instancer_depth -= 1;
        Ok(true)
    }

    fn owned(&mut self, node: u32, name: Sym, array: FloatArray) -> Vec<f32> {
        if !self.repeated.contains(&node) {
            self.stage.release_value(node, name);
        }
        array.into_vec()
    }

    fn owned_primvar(&mut self, node: u32, primvar: &mut Primvar) -> Vec<f32> {
        match primvar.values.take() {
            Some(array) => self.owned(node, primvar.name, array),
            None => Vec::new(),
        }
    }

    fn convert(&mut self, node: u32) -> Result<(), Error> {
        self.converted += self.stage.size(node);
        if self.converted > MAX_CONVERTED {
            return Err(Error::TooComplex);
        }
        Ok(())
    }

    fn add(&mut self, placement: &Placement, skeleton: Option<&Skeleton>, skeleton_world: &Mat4) -> Result<(), Error> {
        if let Some(shape) = gprim::shape(&self.stage, placement.node) {
            return self.add_shape(&shape, placement.node, &placement.world, placement.material.as_ref());
        }
        let node = placement.node;
        let limits = *self.assembly.limits();
        self.convert(node)?;
        let known = &self.stage.symbols.known;
        let points_key = known.points;
        let Some(points) = mesh::floats(&self.stage, node, points_key, 3) else { return Ok(()) };
        if points.len() == 0 {
            return Ok(());
        }
        if points.len() / 3 > limits.max_vertices {
            return Err(Error::TooComplex);
        }
        let Some(faces) = mesh::faces(&self.stage, node, limits.max_triangles)? else { return Ok(()) };
        let mut source = MeshSource { positions: self.owned(node, points_key, points), ..MeshSource::default() };
        let mut normals = mesh::primvar(&self.stage, node, "primvars:normals", 3, Interpolation::Constant)
            .or_else(|| mesh::primvar(&self.stage, node, "normals", 3, Interpolation::Vertex))
            .unwrap_or_else(Primvar::none);
        let mut texcoords = mesh::texture_coordinates(&self.stage, node).unwrap_or_else(Primvar::none);
        source.normals = self.owned_primvar(node, &mut normals);
        source.texcoords = self.owned_primvar(node, &mut texcoords);
        for index in (1..source.texcoords.len()).step_by(2) {
            source.texcoords[index] = 1.0 - source.texcoords[index];
        }
        let mut transform = placement.world;
        if let Some(skeleton) = skeleton
            && let Some(weights) = self.skin_weights(node, skeleton, source.vertex_count())
        {
            source.skin = Some(weights);
            let bind_key = self.stage.symbols.known.geom_bind_transform;
            let bind = self
                .stage
                .value(node, bind_key)
                .and_then(Value::number_values)
                .and_then(|values| transform::matrix(&values))
                .unwrap_or(IDENTITY);
            transform = math::mul_mat4(skeleton_world, &bind);
        }
        let known = &self.stage.symbols.known;
        let left_handed = self
            .stage
            .value(node, known.orientation)
            .and_then(Value::text)
            .is_some_and(|text| self.stage.text(text) == "leftHanded");
        let double_sided = self
            .stage
            .value(node, known.double_sided)
            .and_then(|value| flag(value, &self.stage.symbols))
            .unwrap_or(false);
        let face_count = faces.counts.len();
        let mut taken = vec![false; face_count];
        let mut has_holes = false;
        if let Some(holes) =
            self.stage.symbols.find("holeIndices").and_then(|key| mesh::integers(&self.stage, node, key))
        {
            for at in 0..holes.len() {
                if let Ok(face) = usize::try_from(holes.get(at))
                    && let Some(hidden) = taken.get_mut(face)
                {
                    *hidden = true;
                    has_holes = true;
                }
            }
        }
        let mut groups: Vec<(Option<Binding>, Option<Vec<usize>>)> = Vec::new();
        let children = self.stage.nodes[node as usize].children.clone();
        let subset_name = "GeomSubset";
        for subset in children {
            let entry = &self.stage.nodes[subset as usize];
            if self.stage.text(entry.type_name) != subset_name || !entry.active {
                continue;
            }
            let is_other = |name: &str, expected: &str| {
                let text = self.stage.value_named(subset, name).and_then(Value::text);
                text.is_some_and(|text| self.stage.text(text) != expected)
            };
            if is_other("elementType", "face") || is_other("familyName", "materialBind") {
                continue;
            }
            self.convert(subset)?;
            let mut members = Vec::new();
            let indices_key = self.stage.symbols.known.indices;
            if let Some(indices) = mesh::integers(&self.stage, subset, indices_key) {
                for at in 0..indices.len() {
                    let face = indices.get(at);
                    if face >= 0 && (face as usize) < taken.len() && !taken[face as usize] {
                        taken[face as usize] = true;
                        members.push(face as usize);
                    }
                }
            }
            if groups.len() >= limits.max_meshes {
                return Err(Error::TooComplex);
            }
            let binding = self.stage.material_binding(subset, clone_binding(&placement.material));
            groups.push((binding, Some(members)));
        }
        groups.push((clone_binding(&placement.material), None));
        let mut tints = Vec::new();
        if groups.len() == 1
            && placement.material.is_none()
            && let Some(found) = material::face_colors(&self.stage, node, &taken)
        {
            groups.clear();
            for (color, members) in found {
                groups.push((None, Some(members)));
                tints.push(color);
            }
        }
        let plain = |primvar: &Primvar| {
            primvar.indices.is_none() && matches!(primvar.interpolation, Interpolation::Vertex | Interpolation::Absent)
        };
        let direct = match faces.indices.as_i32() {
            Some(indices)
                if groups.len() == 1
                    && faces.triangles_only
                    && !has_holes
                    && !left_handed
                    && plain(&normals)
                    && plain(&texcoords) =>
            {
                Some(indices)
            }
            _ => None,
        };
        let mut points: Vec<Vec3> = Vec::new();
        for (at, (binding, members)) in groups.into_iter().enumerate() {
            let mut corners: Vec<Corner> = Vec::new();
            if let Some(indices) = direct {
                let normal_present = normals.interpolation == Interpolation::Vertex;
                let texcoord_present = texcoords.interpolation == Interpolation::Vertex;
                corners.extend(indices.iter().take(face_count * 3).map(|&index| {
                    let position = u32::try_from(index).unwrap_or(ABSENT);
                    Corner {
                        position,
                        normal: if normal_present { position } else { ABSENT },
                        texcoord: if texcoord_present { position } else { ABSENT },
                    }
                }));
            } else {
                let mut emit = |face: usize| {
                    let count = faces.counts.get(face);
                    let start = faces.start(face);
                    if count < 3 {
                        return;
                    }
                    let count = count as usize;
                    let corner = |offset: usize| start + if left_handed { count - 1 - offset } else { offset };
                    let mut triangle = |a: usize, b: usize, c: usize| {
                        for corner in [a, b, c].map(corner) {
                            let position = faces.indices.get(corner);
                            corners.push(Corner {
                                position: u32::try_from(position).unwrap_or(ABSENT),
                                normal: normals.index(position, face, corner),
                                texcoord: texcoords.index(position, face, corner),
                            });
                        }
                    };
                    points.clear();
                    if count > 3 {
                        points.extend((0..count).map_while(|offset| {
                            let index = usize::try_from(faces.indices.get(corner(offset))).ok()?;
                            source.positions.as_chunks::<3>().0.get(index).copied()
                        }));
                    }
                    if points.len() == count && polygon::is_flat_with_a_notch(&points) {
                        polygon::triangles(&points, triangle);
                    } else {
                        (1..count - 1).for_each(|step| triangle(0, step, step + 1));
                    }
                };
                match &members {
                    Some(list) => list.iter().for_each(|&face| emit(face)),
                    None => (0..face_count).filter(|&face| !taken[face]).for_each(&mut emit),
                }
            }
            if corners.is_empty() {
                continue;
            }
            let material = match tints.get(at) {
                Some(&color) => material::unbound(color, double_sided, &mut self.assembly)?,
                None => self.material_index(node, binding.as_ref(), double_sided)?,
            };
            self.assembly.add(&source, &corners, &transform, material)?;
        }
        Ok(())
    }

    fn add_shape(
        &mut self,
        shape: &gprim::Gprim,
        node: u32,
        world: &Mat4,
        material: Option<&Binding>,
    ) -> Result<(), Error> {
        let source = MeshSource {
            positions: shape.points.iter().flatten().copied().collect(),
            normals: shape.normals.iter().flatten().copied().collect(),
            ..MeshSource::default()
        };
        let corners: Vec<Corner> = shape
            .triangles
            .iter()
            .map(|&index| Corner {
                position: index as u32,
                normal: if shape.normals.is_empty() { ABSENT } else { index as u32 },
                texcoord: ABSENT,
            })
            .collect();
        let double_sided = self
            .stage
            .value(node, self.stage.symbols.known.double_sided)
            .and_then(|value| flag(value, &self.stage.symbols))
            .unwrap_or(shape.double_sided);
        let index = self.material_index(node, material, double_sided)?;
        self.assembly.add(&source, &corners, world, index)
    }

    fn skin_weights(&self, node: u32, skeleton: &Skeleton, vertex_count: usize) -> Option<crate::source::SkinWeights> {
        let known = &self.stage.symbols.known;
        let joints = self.stage.attribute(node, known.joint_indices)?;
        let indices = mesh::integers(&self.stage, node, known.joint_indices)?;
        let weights = mesh::integers(&self.stage, node, known.joint_weights)?;
        let width = joints.element_size.unwrap_or(1);
        let rigid = joints.interpolation.is_some_and(|text| self.stage.text(text) == "constant");
        let rows = if rigid { 1 } else { vertex_count };
        if !(1..=64).contains(&width) || indices.len() != rows * width || weights.len() != indices.len() {
            return None;
        }
        let order = self.stage.value(node, known.skel_joints).map(Value::names).unwrap_or(&skeleton.joint_paths);
        let map: Vec<usize> = order.iter().map(|&path| skeleton.joint(path).unwrap_or(0)).collect();
        Some(skin::packed(vertex_count, width, |vertex, component| {
            let at = (if rigid { 0 } else { vertex * width }) + component;
            let index = indices.get(at);
            let weight = weights.get_f32(at);
            if index < 0 || index as usize >= map.len() || !weight.is_finite() || weight <= 0.0 {
                return None;
            }
            Some((map[index as usize] as u16, weight))
        }))
    }
}

fn clone_binding(binding: &Option<Binding>) -> Option<Binding> {
    binding.as_ref().map(clone)
}

fn clone(binding: &Binding) -> Binding {
    Binding { path: binding.path.clone(), overrides_descendants: binding.overrides_descendants }
}
