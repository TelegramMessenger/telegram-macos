#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Limits {
    pub max_file_size: u64,
    pub max_meshes: usize,
    pub max_materials: usize,
    pub max_textures: usize,
    pub max_vertices: usize,
    pub max_triangles: usize,
    pub max_texture_dimension: usize,
    pub max_texture_bytes: usize,
    pub max_payload_bytes: usize,
    pub max_joints: usize,
    pub max_animation_clips: usize,
    pub max_keyframes_per_track: usize,
    pub max_total_keyframes: usize,
    pub max_name_bytes: usize,
    pub max_animation_duration: f32,
}

impl Limits {
    pub const STANDARD: Limits = Limits {
        max_file_size: 64 * 1024 * 1024,
        max_meshes: 4096,
        max_materials: 1024,
        max_textures: 32,
        max_vertices: 1_500_000,
        max_triangles: 2_000_000,
        max_texture_dimension: 1024,
        max_texture_bytes: 48 * 1024 * 1024,
        max_payload_bytes: 128 * 1024 * 1024,
        max_joints: 256,
        max_animation_clips: 64,
        max_keyframes_per_track: 16_384,
        max_total_keyframes: 500_000,
        max_name_bytes: 256,
        max_animation_duration: 3600.0,
    };

    pub const PLUGIN: Limits = Limits {
        max_file_size: 4 * 1024 * 1024,
        max_meshes: 256,
        max_materials: 128,
        max_textures: 8,
        max_vertices: 100_000,
        max_triangles: 150_000,
        max_texture_dimension: 512,
        max_texture_bytes: 8 * 1024 * 1024,
        max_payload_bytes: 16 * 1024 * 1024,
        max_joints: 128,
        max_animation_clips: 64,
        max_keyframes_per_track: 4096,
        max_total_keyframes: 65_536,
        max_name_bytes: 128,
        max_animation_duration: 600.0,
    };

    pub const UNTRUSTED: Limits = Limits {
        max_file_size: 2 * 1024 * 1024,
        max_meshes: 64,
        max_materials: 32,
        max_textures: 4,
        max_vertices: 25_000,
        max_triangles: 35_000,
        max_texture_dimension: 256,
        max_texture_bytes: 4 * 1024 * 1024,
        max_payload_bytes: 8 * 1024 * 1024,
        max_joints: 64,
        max_animation_clips: 16,
        max_keyframes_per_track: 2048,
        max_total_keyframes: 16_384,
        max_name_bytes: 128,
        max_animation_duration: 300.0,
    };
}
