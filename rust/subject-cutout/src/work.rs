use std::sync::{Mutex, OnceLock};
use std::thread::{Builder, available_parallelism, scope};

const MOST_THREADS: usize = 8;

pub fn each<Item: Send>(items: impl IntoIterator<Item = Item, IntoIter: Send>, work: impl Fn(Item) + Sync) {
    let items = items.into_iter();
    let wanted = items.size_hint().0.min(threads());
    if wanted <= 1 {
        items.for_each(work);
        return;
    }
    let items = Mutex::new(items);
    let next = || items.lock().ok().and_then(|mut items| items.next());
    let run = || {
        while let Some(item) = next() {
            work(item);
        }
    };
    scope(|scope| {
        let _ = (1..wanted).try_for_each(|_| Builder::new().spawn_scoped(scope, run).map(drop));
        run();
    });
}

pub fn threads() -> usize {
    static THREADS: OnceLock<usize> = OnceLock::new();
    *THREADS.get_or_init(|| available_parallelism().map_or(1, usize::from).min(MOST_THREADS))
}
