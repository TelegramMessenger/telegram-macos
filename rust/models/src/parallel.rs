pub fn parts(threads: usize, work: usize, per_part: usize) -> usize {
    match threads {
        0 if work / per_part < 2 => 1,
        0 => std::thread::available_parallelism().map_or(1, |count| count.get()).min(8).min(work / per_part),
        count => count.min(64),
    }
}
