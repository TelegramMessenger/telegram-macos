#![allow(dead_code)]

pub mod answers;
pub mod cases;
#[rustfmt::skip]
pub mod snippets;

pub fn grammars() -> Vec<u8> {
    let path = concat!(env!("CARGO_MANIFEST_DIR"), "/../../submodules/libprisma/libprisma/grammars.dat");
    std::fs::read(std::env::var("GRAMMARS").unwrap_or(path.to_owned())).unwrap()
}

pub fn in_parts(groups: &[cases::Group], work: impl Fn(&cases::Group) + Sync) {
    let parts = std::thread::available_parallelism().map_or(1, usize::from);
    std::thread::scope(|scope| {
        for part in 0..parts {
            let work = &work;
            scope.spawn(move || groups.iter().skip(part).step_by(parts).for_each(work));
        }
    });
}
