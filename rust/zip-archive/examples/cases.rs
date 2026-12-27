#[path = "../tests/common/mod.rs"]
mod common;

fn main() -> std::io::Result<()> {
    let folder = std::env::args().nth(1).expect("cases <folder>");
    std::fs::create_dir_all(format!("{folder}/files"))?;
    for (index, (name, bytes)) in common::files().iter().enumerate() {
        std::fs::write(format!("{folder}/files/{index:02}-{name}"), bytes)?;
    }
    let mut cases = Vec::new();
    for (name, archives) in common::archives() {
        for (index, archive) in archives.iter().enumerate() {
            let title = format!("{name} {index}");
            cases.extend_from_slice(&(title.len() as u32).to_le_bytes());
            cases.extend_from_slice(title.as_bytes());
            cases.extend_from_slice(&(archive.len() as u32).to_le_bytes());
            cases.extend_from_slice(archive);
        }
    }
    std::fs::write(format!("{folder}/archives"), cases)
}
