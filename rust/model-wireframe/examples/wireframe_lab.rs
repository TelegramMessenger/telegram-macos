#![forbid(unsafe_code)]

use std::fs::{self, File};
use std::hint::black_box;
use std::io::{self, BufRead, BufWriter, Write};
use std::num::NonZeroUsize;
use std::path::Path;
use std::time::Instant;
use telegram_model_wireframe::{Mesh, MeshInput, wireframe};

const MAX_CORPUS_BYTES: u64 = 256 * 1024 * 1024;
const MAX_CASES: usize = 32_768;
const MAX_MESHES: usize = 4096;

struct Case {
    half_width: f32,
    limit: NonZeroUsize,
    meshes: Vec<Mesh>,
}

struct Reader<'a>(&'a [u8]);

impl Reader<'_> {
    fn word(&mut self) -> io::Result<u32> {
        let [value] = self.words(1)? else {
            return Err(invalid());
        };
        Ok(u32::from_le_bytes(*value))
    }

    fn words(&mut self, count: usize) -> io::Result<&[[u8; 4]]> {
        let length = count.checked_mul(4).ok_or_else(invalid)?;
        let (value, rest) = self.0.split_at_checked(length).ok_or_else(invalid)?;
        self.0 = rest;
        Ok(value.as_chunks::<4>().0)
    }

    fn mesh(&mut self) -> io::Result<Mesh> {
        let material = i32::from_le_bytes(self.word()?.to_le_bytes());
        let positions = self.word()? as usize;
        let normals = self.word()? as usize;
        let texcoords = self.word()? as usize;
        let indices = self.word()? as usize;
        let floats = |words: &[[u8; 4]]| words.iter().copied().map(f32::from_le_bytes).collect();
        Ok(Mesh {
            material,
            positions: floats(self.words(positions)?),
            normals: floats(self.words(normals)?),
            texcoords: floats(self.words(texcoords)?),
            indices: self
                .words(indices)?
                .iter()
                .copied()
                .map(u32::from_le_bytes)
                .collect(),
        })
    }

    fn case(&mut self) -> io::Result<Case> {
        let half_width = f32::from_bits(self.word()?);
        let limit = NonZeroUsize::new(self.word()? as usize).ok_or_else(invalid)?;
        let count = self.word()? as usize;
        if count > MAX_MESHES {
            return Err(invalid());
        }
        let meshes = (0..count).map(|_| self.mesh()).collect::<io::Result<_>>()?;
        Ok(Case {
            half_width,
            limit,
            meshes,
        })
    }
}

fn invalid() -> io::Error {
    io::Error::new(io::ErrorKind::InvalidData, "invalid synthetic fixture")
}

fn read_cases(path: &Path) -> io::Result<Vec<Case>> {
    if fs::metadata(path)?.len() > MAX_CORPUS_BYTES {
        return Err(invalid());
    }
    let bytes = fs::read(path)?;
    let mut reader = Reader(&bytes);
    let count = reader.word()? as usize;
    if count > MAX_CASES {
        return Err(invalid());
    }
    let cases = (0..count)
        .map(|_| reader.case())
        .collect::<io::Result<_>>()?;
    if !reader.0.is_empty() {
        return Err(invalid());
    }
    Ok(cases)
}

fn word(output: &mut impl Write, value: u32) -> io::Result<()> {
    output.write_all(&value.to_le_bytes())
}

fn write_meshes(output: &mut impl Write, meshes: &[Mesh]) -> io::Result<()> {
    word(output, meshes.len() as u32)?;
    for mesh in meshes {
        word(output, u32::from_le_bytes(mesh.material.to_le_bytes()))?;
        word(output, mesh.positions.len() as u32)?;
        word(output, mesh.normals.len() as u32)?;
        word(output, mesh.texcoords.len() as u32)?;
        word(output, mesh.indices.len() as u32)?;
        for values in [&mesh.positions, &mesh.normals, &mesh.texcoords] {
            for value in values {
                word(output, value.to_bits())?;
            }
        }
        for index in &mesh.indices {
            word(output, *index)?;
        }
    }
    Ok(())
}

fn views(meshes: &[Mesh]) -> Vec<MeshInput<'_>> {
    meshes.iter().map(Mesh::as_input).collect()
}

fn geometry(case: &Case, borrowed: &[MeshInput<'_>], copies: bool) -> io::Result<Vec<Mesh>> {
    let generate = |input| {
        wireframe(input, case.half_width, case.limit)
            .map_err(|error| io::Error::other(format!("{error:?}")))
    };
    if copies {
        let input = black_box(case.meshes.clone());
        let result = generate(&views(&input))?;
        return Ok(black_box(result.clone()));
    }
    generate(borrowed)
}

fn compare(path: &Path, output: &Path, copies: bool) -> io::Result<()> {
    let cases = read_cases(path)?;
    let mut output = BufWriter::new(File::create(output)?);
    word(&mut output, cases.len() as u32)?;
    for case in &cases {
        write_meshes(&mut output, &geometry(case, &views(&case.meshes), copies)?)?;
    }
    output.flush()
}

fn command(input: &mut impl BufRead, expected: &str) -> io::Result<()> {
    let mut line = String::new();
    input.read_line(&mut line)?;
    if line.trim_end() == expected {
        Ok(())
    } else {
        Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "unexpected benchmark command",
        ))
    }
}

fn emit(line: &str) -> io::Result<()> {
    let mut stdout = io::stdout().lock();
    writeln!(stdout, "{line}")?;
    stdout.flush()
}

fn bench(path: &Path, mode: &str, phase: &str, batches: usize, repeats: usize) -> io::Result<()> {
    let mut input = io::stdin().lock();
    command(&mut input, "start")?;
    let cases = read_cases(path)?;
    let [case] = cases.as_slice() else {
        return Err(invalid());
    };
    let copies = match mode {
        "geometry" => false,
        "copies" => true,
        _ => return Err(invalid()),
    };
    let borrowed = views(&case.meshes);
    if phase == "timing" {
        for _ in 0..3 {
            black_box(geometry(case, &borrowed, copies)?);
        }
    }
    let input_faces = case
        .meshes
        .iter()
        .map(|mesh| mesh.indices.len() / 3)
        .sum::<usize>();
    emit(&format!("ready,{input_faces},{}", case.meshes.len()))?;
    command(&mut input, "go")?;
    if phase == "memory" {
        let result = geometry(case, &borrowed, copies)?;
        let output_faces = result
            .iter()
            .map(|mesh| mesh.indices.len() / 3)
            .sum::<usize>();
        emit(&format!("finished,{output_faces}"))?;
        command(&mut input, "results")?;
        black_box(&result);
        return Ok(());
    }
    if phase != "timing" {
        return Err(invalid());
    }
    let count = batches
        .checked_mul(repeats)
        .filter(|count| *count <= 10_000)
        .ok_or_else(invalid)?;
    let mut elapsed = Vec::with_capacity(count);
    let mut output_faces = 0;
    for _ in 0..count {
        let start = Instant::now();
        let result = black_box(geometry(case, &borrowed, copies)?);
        elapsed.push(start.elapsed().as_secs_f64() * 1000.0);
        output_faces = result
            .iter()
            .map(|mesh| mesh.indices.len() / 3)
            .sum::<usize>();
    }
    emit(&format!("finished,{output_faces}"))?;
    command(&mut input, "results")?;
    for time in elapsed {
        emit(&format!("elapsed,{time}"))?;
    }
    Ok(())
}

fn main() -> io::Result<()> {
    let args = std::env::args().collect::<Vec<_>>();
    match args.as_slice() {
        [_, mode, source, target] if mode == "compare" || mode == "compare-copies" => compare(
            Path::new(source),
            Path::new(target),
            mode == "compare-copies",
        ),
        [_, kind, source, mode, phase, batches, repeats] if kind == "bench" => bench(
            Path::new(source),
            mode,
            phase,
            batches.parse().map_err(|_| invalid())?,
            repeats.parse().map_err(|_| invalid())?,
        ),
        _ => Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "compare INPUT OUTPUT or bench INPUT MODE PHASE BATCHES REPEATS",
        )),
    }
}
