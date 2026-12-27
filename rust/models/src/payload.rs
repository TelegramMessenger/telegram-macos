#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u32)]
pub enum Lighting {
    Blinn = 0,
    PhysicallyBased = 1,
    Lambert = 2,
    Phong = 3,
    Constant = 4,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Mesh {
    pub positions: Vec<f32>,
    pub normals: Vec<f32>,
    pub texcoords: Vec<f32>,
    pub indices: Vec<u32>,
    pub material: i32,
    pub joint_indices: Vec<u16>,
    pub joint_weights: Vec<f32>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Material {
    pub color: [f32; 4],
    pub metalness: f32,
    pub roughness: f32,
    pub texture: i32,
    pub lighting: Lighting,
    pub double_sided: bool,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Texture {
    pub width: usize,
    pub height: usize,
    pub pixels: Vec<u8>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Joint {
    pub name: String,
    pub parent: i32,
    pub translation: [f32; 3],
    pub rotation: [f32; 4],
    pub scale: [f32; 3],
    pub inverse_bind: [f32; 16],
}

#[derive(Clone, Debug, PartialEq)]
pub struct Track {
    pub joint: u32,
    pub times: Vec<f32>,
    pub translations: Vec<f32>,
    pub rotations: Vec<f32>,
    pub scales: Vec<f32>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Clip {
    pub name: String,
    pub duration: f32,
    pub tracks: Vec<Track>,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Payload {
    pub meshes: Vec<Mesh>,
    pub materials: Vec<Material>,
    pub textures: Vec<Texture>,
    pub skeleton: Option<Vec<Joint>>,
    pub animations: Vec<Clip>,
}
