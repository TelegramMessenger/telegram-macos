use crate::payload::Texture;

pub const ABSENT: u32 = u32::MAX;

#[derive(Clone, Debug, Default, PartialEq)]
pub struct SkinWeights {
    pub indices: Vec<u16>,
    pub weights: Vec<f32>,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct MeshSource {
    pub positions: Vec<f32>,
    pub normals: Vec<f32>,
    pub texcoords: Vec<f32>,
    pub skin: Option<SkinWeights>,
    pub normals_unique: bool,
}

impl MeshSource {
    pub fn vertex_count(&self) -> usize {
        self.positions.len() / 3
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Corner {
    pub position: u32,
    pub normal: u32,
    pub texcoord: u32,
}

impl Corner {
    pub fn new(position: u32) -> Corner {
        Corner { position, normal: ABSENT, texcoord: ABSENT }
    }
}

pub trait Resources {
    fn file(&self, relative_path: &str, maximum_bytes: usize) -> Option<Vec<u8>>;
    fn texture(&self, data: &[u8], maximum_dimension: usize) -> Option<Texture>;
}

pub struct NoResources;

impl Resources for NoResources {
    fn file(&self, _: &str, _: usize) -> Option<Vec<u8>> {
        None
    }

    fn texture(&self, _: &[u8], _: usize) -> Option<Texture> {
        None
    }
}
