use std::sync::{Arc, Mutex, PoisonError};
use std::thread::{Builder, Scope};

pub fn parts(threads: usize, work: usize, per_part: usize) -> usize {
    match threads {
        0 if work / per_part < 2 => 1,
        0 => std::thread::available_parallelism().map_or(1, |count| count.get()).min(8).min(work / per_part),
        count => count.min(64),
    }
}

pub fn share<'scope, F: FnOnce() + Send + 'scope>(scope: &'scope Scope<'scope, '_>, work: F) {
    let held = Arc::new(Mutex::new(Some(work)));
    let theirs = Arc::clone(&held);
    if builder().spawn_scoped(scope, move || run(&theirs)).is_err() {
        run(&held);
    }
}

fn run<F: FnOnce()>(held: &Mutex<Option<F>>) {
    let work = held.lock().unwrap_or_else(PoisonError::into_inner).take();
    if let Some(work) = work {
        work();
    }
}

#[cfg(not(test))]
fn builder() -> Builder {
    Builder::new()
}

#[cfg(test)]
fn builder() -> Builder {
    if tests::REFUSED.get() { Builder::new().stack_size(1 << 60) } else { Builder::new() }
}

#[cfg(test)]
mod tests {
    use crate::{Limits, NoResources, read_with_threads};
    use std::cell::Cell;
    use std::fmt::Write;

    thread_local! {
        pub static REFUSED: Cell<bool> = const { Cell::new(false) };
    }

    fn models() -> [(&'static str, Vec<u8>); 4] {
        const SIDE: usize = 30;
        let height = |at: usize| (at * 7919 % 101) as f32 / 40.0;
        let place = |at: usize| [(at % SIDE) as f32, (at / SIDE) as f32, height(at)];
        let faces: Vec<[usize; 3]> = (0..SIDE * (SIDE - 1))
            .filter(|at| at % SIDE + 1 < SIDE)
            .flat_map(|at| [[at, at + 1, at + SIDE], [at + 1, at + SIDE + 1, at + SIDE]])
            .collect();
        let mut ply = format!(
            "ply\nformat binary_little_endian 1.0\nelement vertex {}\nproperty float x\nproperty float y\nproperty float z\nelement face {}\nproperty list uchar int vertex_indices\nend_header\n",
            SIDE * SIDE,
            faces.len()
        )
        .into_bytes();
        let (mut obj, mut stl) = (String::new(), String::from("solid s\n"));
        for at in 0..SIDE * SIDE {
            let [x, y, z] = place(at);
            place(at).iter().for_each(|value| ply.extend_from_slice(&value.to_le_bytes()));
            writeln!(obj, "v {x} {y} {z}").unwrap();
        }
        let mut binary = vec![0; 80];
        binary.extend_from_slice(&(faces.len() as u32).to_le_bytes());
        for face in &faces {
            binary.extend_from_slice(&[0; 12]);
            ply.push(3);
            face.iter().for_each(|at| ply.extend_from_slice(&(*at as i32).to_le_bytes()));
            writeln!(obj, "f {} {} {}", face[0] + 1, face[1] + 1, face[2] + 1).unwrap();
            stl.push_str("facet normal 0 0 1\nouter loop\n");
            for at in face {
                let [x, y, z] = place(*at);
                for value in [x, y, z] {
                    binary.extend_from_slice(&value.to_le_bytes());
                }
                writeln!(stl, "vertex {x} {y} {z}").unwrap();
            }
            binary.extend_from_slice(&[0; 2]);
            stl.push_str("endloop\nendfacet\n");
        }
        stl.push_str("endsolid s\n");
        [("ply", ply), ("obj", obj.into_bytes()), ("stl", stl.into_bytes()), ("stl", binary)]
    }

    #[test]
    fn refused_threads_leave_their_part_to_the_caller() {
        let refused =
            std::thread::scope(|scope| super::Builder::new().stack_size(1 << 60).spawn_scoped(scope, || ()).is_err());
        assert!(refused);
        for (format, data) in models() {
            let read = |threads| read_with_threads(&data, format, Limits::STANDARD, &NoResources, threads);
            let expected = read(1);
            assert!(expected.is_ok(), "{format}");
            for threads in [2, 8] {
                assert!(read(threads) == expected, "{format} with {threads} threads");
                REFUSED.set(true);
                let alone = read(threads);
                REFUSED.set(false);
                assert!(alone == expected, "{format} with {threads} refused threads");
            }
        }
    }
}
