use std::time::Instant;
use telegram_models::{Limits, NoResources};

fn memory(key: &str) -> u64 {
    std::fs::read_to_string("/proc/self/status")
        .ok()
        .and_then(|status| {
            status
                .lines()
                .find(|line| line.starts_with(key))
                .and_then(|line| line.split_whitespace().nth(1).and_then(|value| value.parse().ok()))
        })
        .unwrap_or(0)
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let arguments: Vec<String> = std::env::args().collect();
    let data = std::fs::read(&arguments[3])?;
    let limits = Limits {
        max_file_size: 4 << 30,
        max_vertices: 12_000_000,
        max_triangles: 4_000_000,
        max_payload_bytes: 2 << 30,
        ..Limits::STANDARD
    };
    let before = memory("VmRSS:");
    let start = Instant::now();
    let payload = telegram_models::read(&data, &arguments[2], limits, &NoResources)?;
    let elapsed = start.elapsed().as_secs_f64() * 1000.0;
    let vertices: usize = payload.meshes.iter().map(|mesh| mesh.positions.len() / 3).sum();
    let triangles: usize = payload.meshes.iter().map(|mesh| mesh.indices.len() / 3).sum();
    println!(
        "ms {elapsed} rss_before_kb {before} peak_kb {} vertices {vertices} triangles {triangles}",
        memory("VmHWM:")
    );
    Ok(())
}
