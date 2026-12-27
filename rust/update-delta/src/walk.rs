const LANES: usize = 16;
const ROW: usize = 256;
const PARTS: usize = 512;
const SHORTEST_PART: usize = 256;
const PART_ENDS: u32 = 1 << 31;

#[derive(Default)]
struct Part {
    start: usize,
    lane: usize,
    from: usize,
    to: usize,
    next: usize,
}

impl Part {
    fn new(start: usize) -> Self {
        Self {
            start,
            ..Self::default()
        }
    }
}

#[derive(Default)]
pub(crate) struct Walk {
    links: Vec<u32>,
    parts: Vec<Part>,
    lanes: [Vec<u8>; LANES],
}

fn next(link: u32) -> usize {
    ((link & !PART_ENDS) >> 8) as usize
}

impl Walk {
    pub(crate) fn restore(&mut self, block: &mut [u8], places: [usize; 256], origin: usize) {
        self.link(block, places, origin);
        self.walk(block.len());
        let mut filled = 0;
        let mut start = origin;
        while filled < block.len()
            && let Ok(index) = self.find(start)
        {
            let part = &self.parts[index];
            let bytes = &self.lanes[part.lane][part.from..part.to];
            block[filled..filled + bytes.len()].copy_from_slice(bytes);
            filled += bytes.len();
            start = part.next;
            if start == origin {
                break;
            }
        }
        while filled < block.len() {
            let count = filled.min(block.len() - filled);
            block.copy_within(..count, filled);
            filled += count;
        }
    }

    fn find(&self, start: usize) -> Result<usize, usize> {
        self.parts.binary_search_by_key(&start, |part| part.start)
    }

    fn link(&mut self, block: &[u8], mut places: [usize; 256], origin: usize) {
        let size = block.len();
        if self.links.len() <= size {
            self.links.resize(size + 1, 0);
        }
        self.links[size] = (size as u32) << 8;
        let step = size.div_ceil(PARTS).max(SHORTEST_PART);
        self.parts.clear();
        self.parts.extend((0..size).step_by(step).map(Part::new));
        if let Err(index) = self.find(origin) {
            self.parts.insert(index, Part::new(origin));
        }
        let ends = self.parts.iter().skip(1).map(|part| part.start);
        for (part, end) in self.parts.iter().zip(ends.chain([size])) {
            let mut flag = PART_ENDS;
            for (index, &byte) in (part.start..).zip(&block[part.start..end]) {
                let place = &mut places[usize::from(byte)];
                self.links[*place] = flag | ((index as u32) << 8) | u32::from(byte);
                *place += 1;
                flag = 0;
            }
        }
    }

    fn walk(&mut self, size: usize) {
        let mut places = [size; LANES];
        let mut current = [0; LANES];
        let mut waiting = 0;
        for (lane, part) in self.parts.iter_mut().take(LANES).enumerate() {
            part.lane = lane;
            places[lane] = part.start;
            current[lane] = lane;
            waiting += 1;
        }
        self.lanes.iter_mut().for_each(Vec::clear);
        let mut active = waiting;
        let mut rows = [[0; ROW]; LANES];
        while active > LANES / 2 {
            for column in 0..ROW {
                for (lane, (place, row)) in places.iter_mut().zip(&mut rows).enumerate() {
                    let link = self.links[*place];
                    row[column] = link as u8;
                    *place = next(link);
                    if link & PART_ENDS == 0 {
                        continue;
                    }
                    let end = self.lanes[lane].len() + column + 1;
                    let part = &mut self.parts[current[lane]];
                    part.to = end;
                    part.next = *place;
                    if let Some(part) = self.parts.get_mut(waiting) {
                        part.lane = lane;
                        part.from = end;
                        *place = part.start;
                        current[lane] = waiting;
                        waiting += 1;
                    } else {
                        *place = size;
                        active -= 1;
                    }
                }
            }
            for (lane, row) in self.lanes.iter_mut().zip(&rows) {
                lane.extend_from_slice(row);
            }
        }
        for (lane, mut place) in places.into_iter().enumerate() {
            let bytes = &mut self.lanes[lane];
            while place != size {
                let link = self.links[place];
                bytes.push(link as u8);
                place = next(link);
                if link & PART_ENDS != 0 {
                    let part = &mut self.parts[current[lane]];
                    part.to = bytes.len();
                    part.next = place;
                    break;
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn plain(block: &[u8], mut places: [usize; 256], origin: usize) -> Vec<u8> {
        let mut links = vec![(0, 0); block.len()];
        for (index, &byte) in block.iter().enumerate() {
            links[places[usize::from(byte)]] = (index, byte);
            places[usize::from(byte)] += 1;
        }
        let mut place = origin;
        let step = |_| {
            let (next, byte) = links[place];
            place = next;
            byte
        };
        (0..block.len()).map(step).collect()
    }

    #[test]
    fn many_parts_give_the_same_bytes_as_one() {
        let mut seed = 1u64;
        let mut below = |limit: usize| {
            seed ^= seed << 13;
            seed ^= seed >> 7;
            seed ^= seed << 17;
            (seed >> 11) as usize % limit
        };
        let mut walk = Walk::default();
        for round in 0..200 {
            let edges = [1, SHORTEST_PART, 9 * SHORTEST_PART, PARTS * SHORTEST_PART];
            let size = match round % 4 {
                0 => 1 + below(40),
                1 => edges[below(4)] + below(3),
                2 => 1 + below(20_000),
                _ => 1 + below(3 * PARTS * SHORTEST_PART / 2),
            };
            let kinds = [1, 2, 3, 256][below(4)];
            let mut block: Vec<u8> = (0..size).map(|_| below(kinds) as u8).collect();
            if round % 5 == 0 {
                block.sort_unstable();
                let turn = below(size);
                block.rotate_left(turn);
            }
            let mut places = [0; 256];
            for &byte in &block {
                places[usize::from(byte)] += 1;
            }
            let mut start = 0;
            for place in &mut places {
                start += std::mem::replace(place, start);
            }
            let origin = [0, size - 1, below(size), below(size) / 256 * 256][below(4)];
            let expected = plain(&block, places, origin);
            walk.restore(&mut block, places, origin);
            assert!(block == expected, "{round}");
        }
    }
}
