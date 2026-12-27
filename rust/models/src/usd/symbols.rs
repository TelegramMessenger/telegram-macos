use std::collections::HashMap;
use std::rc::Rc;

pub type Sym = u32;

pub struct Known {
    pub specifier: Sym,
    pub type_name: Sym,
    pub prim_children: Sym,
    pub active: Sym,
    pub references: Sym,
    pub payload: Sym,
    pub specializes: Sym,
    pub inherit_paths: Sym,
    pub inherits: Sym,
    pub variant_selection: Sym,
    pub variants: Sym,
    pub default: Sym,
    pub time_samples: Sym,
    pub interpolation: Sym,
    pub element_size: Sym,
    pub bind_material_as: Sym,
    pub connection_paths: Sym,
    pub target_paths: Sym,
    pub sub_layers: Sym,
    pub default_prim: Sym,
    pub time_codes_per_second: Sym,
    pub frames_per_second: Sym,
    pub material_binding: Sym,
    pub visibility: Sym,
    pub purpose: Sym,
    pub skel_skeleton: Sym,
    pub x_form_op_order: Sym,
    pub points: Sym,
    pub face_vertex_counts: Sym,
    pub face_vertex_indices: Sym,
    pub orientation: Sym,
    pub double_sided: Sym,
    pub axis: Sym,
    pub size: Sym,
    pub radius: Sym,
    pub height: Sym,
    pub indices: Sym,
    pub joints: Sym,
    pub bind_transforms: Sym,
    pub rest_transforms: Sym,
    pub translations: Sym,
    pub rotations: Sym,
    pub scales: Sym,
    pub info_id: Sym,
    pub outputs_surface: Sym,
    pub inputs_file: Sym,
    pub primvars_normals: Sym,
    pub normals: Sym,
    pub primvars_st: Sym,
    pub primvars_st0: Sym,
    pub primvars_uv_map: Sym,
    pub joint_indices: Sym,
    pub joint_weights: Sym,
    pub geom_bind_transform: Sym,
    pub skel_joints: Sym,
}

pub struct Symbols {
    list: Vec<Rc<str>>,
    index: HashMap<Rc<str>, Sym>,
    pub known: Known,
}

impl Symbols {
    pub fn new() -> Symbols {
        let mut symbols = Symbols { list: Vec::new(), index: HashMap::new(), known: Known::placeholder() };
        symbols.intern("");
        let known = Known {
            specifier: symbols.intern("specifier"),
            type_name: symbols.intern("typeName"),
            prim_children: symbols.intern("primChildren"),
            active: symbols.intern("active"),
            references: symbols.intern("references"),
            payload: symbols.intern("payload"),
            specializes: symbols.intern("specializes"),
            inherit_paths: symbols.intern("inheritPaths"),
            inherits: symbols.intern("inherits"),
            variant_selection: symbols.intern("variantSelection"),
            variants: symbols.intern("variants"),
            default: symbols.intern("default"),
            time_samples: symbols.intern("timeSamples"),
            interpolation: symbols.intern("interpolation"),
            element_size: symbols.intern("elementSize"),
            bind_material_as: symbols.intern("bindMaterialAs"),
            connection_paths: symbols.intern("connectionPaths"),
            target_paths: symbols.intern("targetPaths"),
            sub_layers: symbols.intern("subLayers"),
            default_prim: symbols.intern("defaultPrim"),
            time_codes_per_second: symbols.intern("timeCodesPerSecond"),
            frames_per_second: symbols.intern("framesPerSecond"),
            material_binding: symbols.intern("material:binding"),
            visibility: symbols.intern("visibility"),
            purpose: symbols.intern("purpose"),
            skel_skeleton: symbols.intern("skel:skeleton"),
            x_form_op_order: symbols.intern("xformOpOrder"),
            points: symbols.intern("points"),
            face_vertex_counts: symbols.intern("faceVertexCounts"),
            face_vertex_indices: symbols.intern("faceVertexIndices"),
            orientation: symbols.intern("orientation"),
            double_sided: symbols.intern("doubleSided"),
            axis: symbols.intern("axis"),
            size: symbols.intern("size"),
            radius: symbols.intern("radius"),
            height: symbols.intern("height"),
            indices: symbols.intern("indices"),
            joints: symbols.intern("joints"),
            bind_transforms: symbols.intern("bindTransforms"),
            rest_transforms: symbols.intern("restTransforms"),
            translations: symbols.intern("translations"),
            rotations: symbols.intern("rotations"),
            scales: symbols.intern("scales"),
            info_id: symbols.intern("info:id"),
            outputs_surface: symbols.intern("outputs:surface"),
            inputs_file: symbols.intern("inputs:file"),
            primvars_normals: symbols.intern("primvars:normals"),
            normals: symbols.intern("normals"),
            primvars_st: symbols.intern("primvars:st"),
            primvars_st0: symbols.intern("primvars:st0"),
            primvars_uv_map: symbols.intern("primvars:UVMap"),
            joint_indices: symbols.intern("primvars:skel:jointIndices"),
            joint_weights: symbols.intern("primvars:skel:jointWeights"),
            geom_bind_transform: symbols.intern("primvars:skel:geomBindTransform"),
            skel_joints: symbols.intern("skel:joints"),
        };
        symbols.known = known;
        symbols
    }

    pub fn intern(&mut self, text: &str) -> Sym {
        if let Some(&found) = self.index.get(text) {
            return found;
        }
        let shared: Rc<str> = Rc::from(text);
        let symbol = self.list.len() as Sym;
        self.list.push(shared.clone());
        self.index.insert(shared, symbol);
        symbol
    }

    pub fn shared(&self, symbol: Sym) -> Rc<str> {
        self.list[symbol as usize].clone()
    }

    #[cfg(test)]
    pub fn count(&self) -> usize {
        self.list.len()
    }

    pub fn find(&self, text: &str) -> Option<Sym> {
        self.index.get(text).copied()
    }

    pub fn text(&self, symbol: Sym) -> &str {
        &self.list[symbol as usize]
    }
}

pub const EMPTY: Sym = 0;

impl Known {
    fn placeholder() -> Known {
        Known {
            specifier: 0,
            type_name: 0,
            prim_children: 0,
            active: 0,
            references: 0,
            payload: 0,
            specializes: 0,
            inherit_paths: 0,
            inherits: 0,
            variant_selection: 0,
            variants: 0,
            default: 0,
            time_samples: 0,
            interpolation: 0,
            element_size: 0,
            bind_material_as: 0,
            connection_paths: 0,
            target_paths: 0,
            sub_layers: 0,
            default_prim: 0,
            time_codes_per_second: 0,
            frames_per_second: 0,
            material_binding: 0,
            visibility: 0,
            purpose: 0,
            skel_skeleton: 0,
            x_form_op_order: 0,
            points: 0,
            face_vertex_counts: 0,
            face_vertex_indices: 0,
            orientation: 0,
            double_sided: 0,
            axis: 0,
            size: 0,
            radius: 0,
            height: 0,
            indices: 0,
            joints: 0,
            bind_transforms: 0,
            rest_transforms: 0,
            translations: 0,
            rotations: 0,
            scales: 0,
            info_id: 0,
            outputs_surface: 0,
            inputs_file: 0,
            primvars_normals: 0,
            normals: 0,
            primvars_st: 0,
            primvars_st0: 0,
            primvars_uv_map: 0,
            joint_indices: 0,
            joint_weights: 0,
            geom_bind_transform: 0,
            skel_joints: 0,
        }
    }
}
