use crate::grid::Grid;
use crate::picture::Picture;

const ROUNDS: usize = 8;
const COMPACTNESS: f32 = 12.0;

pub struct Patches {
    pub grid: Grid,
    pub labels: Vec<u32>,
    pub colors: Vec<[f32; 3]>,
    pub centers: Vec<[f32; 2]>,
    pub sizes: Vec<u32>,
    pub neighbors: Vec<Vec<u32>>,
    pub is_edge: Vec<bool>,
}

#[derive(Clone, Copy)]
struct Seed {
    color: [f32; 3],
    x: f32,
    y: f32,
}

#[derive(Clone, Copy, Default)]
struct Sum {
    color: [f32; 3],
    x: u64,
    y: u64,
    count: u32,
}

impl Sum {
    fn add_run(&mut self, colors: &[[f32; 3]], x: usize, y: usize) {
        let mut color = self.color;
        for own in colors {
            color.iter_mut().zip(own).for_each(|(sum, value)| *sum += value);
        }
        self.color = color;
        let count = colors.len();
        self.x += (count * (2 * x + count - 1) / 2) as u64;
        self.y += (count * y) as u64;
        self.count += count as u32;
    }
}

fn summed_into(picture: &Picture, labels: &[u32], sums: &mut [Sum]) {
    sums.fill(Sum::default());
    let width = picture.grid.width;
    for (y, (row, colors)) in labels.chunks_exact(width).zip(picture.labs.chunks_exact(width)).enumerate() {
        let mut x = 0;
        for run in row.chunk_by(|first, second| first == second) {
            sums[run[0] as usize].add_run(&colors[x..x + run.len()], x, y);
            x += run.len();
        }
    }
}

impl Patches {
    pub fn new(picture: &Picture, planes: &[Vec<f32>; 3], wanted: usize) -> Self {
        let grid = picture.grid;
        let labels = merged(picture, &clustered(picture, planes, wanted), (grid.count() / wanted / 4).max(2));
        let count = labels.iter().max().map_or(0, |&last| last as usize + 1);
        let side = grid.width.max(grid.height) as f32;
        let mut sums = vec![Sum::default(); count];
        summed_into(picture, &labels, &mut sums);
        let mut is_edge = vec![false; count];
        let mut links = vec![false; count * count];
        let offsets = grid.offsets();
        let [o0, o1, o2, o3] = [offsets[0], offsets[1], offsets[2], offsets[3]];
        for (index, (&label, &directions)) in labels.iter().zip(&picture.open).enumerate() {
            let label = label as usize;
            if directions == u8::MAX {
                for offset in [o0, o1, o2, o3] {
                    let other = labels[index.wrapping_add_signed(offset)] as usize;
                    if other != label {
                        links[label * count + other] = true;
                        links[other * count + label] = true;
                    }
                }
            } else {
                is_edge[label] = true;
                for (direction, offset) in [o0, o1, o2, o3].into_iter().enumerate() {
                    if directions >> direction & 1 == 0 {
                        continue;
                    }
                    let other = labels[index.wrapping_add_signed(offset)] as usize;
                    if other != label {
                        links[label * count + other] = true;
                        links[other * count + label] = true;
                    }
                }
            }
        }
        Self {
            grid,
            colors: sums.iter().map(|sum| sum.color.map(|value| value / sum.count as f32)).collect(),
            centers: (sums.iter())
                .map(|sum| [sum.x, sum.y].map(|value| value as f32 / (sum.count as f32 * side)))
                .collect(),
            sizes: sums.iter().map(|sum| sum.count).collect(),
            neighbors: (links.chunks_exact(count.max(1)))
                .map(|links| (0..count as u32).filter(|&other| links[other as usize]).collect())
                .collect(),
            is_edge,
            labels,
        }
    }

    pub fn count(&self) -> usize {
        self.sizes.len()
    }
}

fn clustered(picture: &Picture, planes: &[Vec<f32>; 3], wanted: usize) -> Vec<u32> {
    let Grid { width, height } = picture.grid;
    let step = ((picture.grid.count() as f64 / wanted as f64).sqrt() as usize).max(2);
    let weight = COMPACTNESS / step as f32;
    let mut seeds = Vec::new();
    for y in (step / 2..height.max(step / 2 + 1)).step_by(step) {
        for x in (step / 2..width.max(step / 2 + 1)).step_by(step) {
            let (x, y) = (x.min(width - 1), y.min(height - 1));
            seeds.push(Seed { color: picture.labs[y * width + x], x: x as f32, y: y as f32 });
        }
    }
    let mut labels = vec![0; picture.grid.count()];
    let mut nearest = vec![0.0; labels.len()];
    let mut across = vec![0.0; width];
    let mut sums = vec![Sum::default(); seeds.len()];
    for _ in 0..ROUNDS {
        nearest.fill(f32::INFINITY);
        for (label, seed) in seeds.iter().enumerate() {
            let id = label as u32;
            let [sc0, sc1, sc2] = seed.color;
            let columns = (seed.x as usize).saturating_sub(step)..(seed.x as usize + step).min(width - 1) + 1;
            let across_slice = &mut across[..columns.len()];
            for (x, across) in columns.clone().zip(across_slice.iter_mut()) {
                let step = (x as i32 as f32 - seed.x) * weight;
                *across = step * step;
            }
            for y in (seed.y as usize).saturating_sub(step)..(seed.y as usize + step).min(height - 1) + 1 {
                let down = (y as i32 as f32 - seed.y) * weight;
                let down_sq = down * down;
                let row = y * width + columns.start..y * width + columns.end;
                let [light, green, blue] = [&planes[0][row.clone()], &planes[1][row.clone()], &planes[2][row.clone()]];
                let own = nearest[row.clone()].iter_mut().zip(&mut labels[row]);
                let colors = light.iter().zip(green).zip(blue);
                for (((nearest, owner), ((&light, &green), &blue)), &across) in own.zip(colors).zip(across_slice.iter())
                {
                    let (x, y, z) = (light - sc0, green - sc1, blue - sc2);
                    let distance = x * x + y * y + z * z + across + down_sq;
                    let old_near = *nearest;
                    let mask = 0_u32.wrapping_sub(u32::from(distance < old_near));
                    *nearest = f32::from_bits((distance.to_bits() & mask) | (old_near.to_bits() & !mask));
                    *owner = (id & mask) | (*owner & !mask);
                }
            }
        }
        summed_into(picture, &labels, &mut sums);
        for (seed, sum) in seeds.iter_mut().zip(&sums) {
            if sum.count > 0 {
                let count = sum.count as f32;
                *seed = Seed {
                    color: sum.color.map(|value| value / count),
                    x: sum.x as f32 / count,
                    y: sum.y as f32 / count,
                };
            }
        }
    }
    labels
}

fn merged(picture: &Picture, clusters: &[u32], smallest: usize) -> Vec<u32> {
    let grid = picture.grid;
    let regions = grid.regions(&picture.open, clusters);
    let offsets = grid.offsets();
    let mut owners: Vec<u32> = (0..regions.count() as u32).collect();
    let owner = |owners: &[u32], mut region: u32| {
        while owners[region as usize] != region {
            region = owners[region as usize];
        }
        region
    };
    for (region, places) in regions.iter().enumerate().filter(|(_, places)| places.len() < smallest) {
        let other = places.iter().find_map(|&place| {
            let directions = picture.open[place as usize];
            (0..offsets.len())
                .filter(|direction| directions >> direction & 1 == 1)
                .map(|direction| regions.labels[(place as usize).wrapping_add_signed(offsets[direction])])
                .map(|label| owner(&owners, label))
                .find(|&other| other as usize != region)
        });
        if let Some(other) = other {
            owners[region] = other;
        }
    }
    let last: Vec<u32> = (0..owners.len() as u32).map(|region| owner(&owners, region)).collect();
    let mut names = vec![u32::MAX; owners.len()];
    let mut count = 0;
    let mut labels = regions.labels;
    for label in &mut labels {
        let name = &mut names[last[*label as usize] as usize];
        if *name == u32::MAX {
            *name = count;
            count += 1;
        }
        *label = *name;
    }
    labels
}
