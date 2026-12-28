use std::{
    sync::{Mutex, OnceLock},
    thread::{Builder, available_parallelism, scope},
};

const MOST_THREADS: usize = 8;

pub fn most_threads() -> usize {
    static THREADS: OnceLock<usize> = OnceLock::new();
    *THREADS.get_or_init(|| available_parallelism().map_or(1, usize::from).min(MOST_THREADS))
}

pub fn each<Item: Send>(
    items: impl ExactSizeIterator<Item = Item> + Send,
    threads: usize,
    beside: impl FnOnce(),
    work: impl Fn(Item) + Sync,
) {
    let helpers = items.len().min(threads.saturating_sub(1));
    let items = Mutex::new(items);
    let next = || items.lock().ok().and_then(|mut items| items.next());
    let run = || {
        while let Some(item) = next() {
            work(item);
        }
    };
    scope(|scope| {
        let _ = (0..helpers).try_for_each(|_| Builder::new().spawn_scoped(scope, run).map(drop));
        beside();
        run();
    });
}
