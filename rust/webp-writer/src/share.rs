use std::sync::{Mutex, MutexGuard, PoisonError};
use std::thread::{Builder, scope};

pub fn lock<T>(value: &Mutex<T>) -> MutexGuard<'_, T> {
    value.lock().unwrap_or_else(PoisonError::into_inner)
}

pub fn each<T: Send>(workers: usize, items: impl Iterator<Item = T> + Send, work: impl Fn(T) + Sync) {
    let items = Mutex::new(items);
    let run = || {
        while let Some(item) = next(&items) {
            work(item)
        }
    };
    scope(|scope| {
        let _ = (1..workers).try_for_each(|_| Builder::new().spawn_scoped(scope, run).map(drop));
        run()
    })
}

fn next<T>(items: &Mutex<impl Iterator<Item = T>>) -> Option<T> {
    lock(items).next()
}

pub fn both<A: Send, B>(first: impl FnOnce() -> A + Send, second: impl FnOnce() -> B, workers: usize) -> (A, B) {
    if workers < 2 {
        return (first(), second());
    }
    let (sender, receiver) = std::sync::mpsc::sync_channel(1);
    let first = Mutex::new(Some(first));
    let run = move || {
        let work = lock(&first).take();
        work.is_some_and(|work| sender.send(work()).is_ok())
    };
    let second = scope(|scope| {
        let _ = Builder::new().spawn_scoped(scope, &run);
        let result = second();
        run();
        result
    });
    (receiver.recv().expect("the work ran once"), second)
}
