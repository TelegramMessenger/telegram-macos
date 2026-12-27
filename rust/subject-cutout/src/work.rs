use std::sync::Mutex;
use std::thread::{Builder, available_parallelism, scope};

const MOST_THREADS: usize = 8;

pub fn each<Item: Send>(items: impl IntoIterator<Item = Item, IntoIter: Send>, work: impl Fn(Item) + Sync) {
    let items = Mutex::new(items.into_iter());
    let next = || items.lock().ok().and_then(|mut items| items.next());
    let run = || {
        while let Some(item) = next() {
            work(item);
        }
    };
    scope(|scope| {
        let _ = (1..threads()).try_for_each(|_| Builder::new().spawn_scoped(scope, run).map(drop));
        run();
    });
}

pub fn threads() -> usize {
    available_parallelism().map_or(1, usize::from).min(MOST_THREADS)
}
