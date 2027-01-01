//! A few threads that own what can't move between threads. A thing is made on one of them, lives
//! there until it is dropped, and every job for it is sent to that thread.

use std::collections::HashMap;
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::mpsc::{Sender, channel};

pub(crate) const MOST_WORKERS: usize = 8;

type Job<T> = Box<dyn FnOnce(&mut HashMap<u64, T>) + Send>;

struct Worker<T> {
    jobs: Sender<Job<T>>,
    held: AtomicUsize,
}

pub(crate) struct Pool<T> {
    workers: Vec<Worker<T>>,
}

/// The place of one thing on its worker. Dropping it drops the thing.
pub(crate) struct Place<T: 'static> {
    pool: Arc<Pool<T>>,
    worker: usize,
    key: u64,
}

impl<T: 'static> Pool<T> {
    pub fn new(size: usize) -> Option<Arc<Self>> {
        let mut workers = Vec::new();
        for _ in 0..size.clamp(1, MOST_WORKERS) {
            let (jobs, work) = channel::<Job<T>>();
            let thread = std::thread::Builder::new().name("sticker".into());
            thread
                .spawn(move || {
                    let mut held = HashMap::new();
                    for job in work {
                        if let Err(payload) = catch_unwind(AssertUnwindSafe(|| job(&mut held))) {
                            std::mem::forget(payload);
                        }
                    }
                })
                .ok()?;
            workers.push(Worker { jobs, held: AtomicUsize::new(0) });
        }
        Some(Arc::new(Self { workers }))
    }

    /// A place on the worker that holds the fewest. `key` is never used twice.
    pub fn place(self: &Arc<Self>, key: u64) -> Option<Place<T>> {
        let workers = self.workers.iter().enumerate();
        let (worker, least) = workers.min_by_key(|(_, worker)| worker.held.load(Ordering::Relaxed))?;
        least.held.fetch_add(1, Ordering::Relaxed);
        Some(Place { pool: self.clone(), worker, key })
    }
}

impl<T: 'static> Place<T> {
    /// Runs `work` on the thing's thread and waits for it. The thing is there if an earlier job
    /// left it, and stays if this one leaves it. `None` if the job failed or panicked.
    pub fn run<R: Send + 'static>(&self, work: impl FnOnce(&mut Option<T>) -> Option<R> + Send + 'static) -> Option<R> {
        let (answer, answered) = channel();
        let key = self.key;
        let job: Job<T> = Box::new(move |held| {
            let mut thing = held.remove(&key);
            let done = work(&mut thing);
            if let Some(thing) = thing {
                held.insert(key, thing);
            }
            let _ = answer.send(done);
        });
        self.pool.workers.get(self.worker)?.jobs.send(job).ok()?;
        answered.recv().ok()?
    }
}

impl<T: 'static> Drop for Place<T> {
    fn drop(&mut self) {
        let Some(worker) = self.pool.workers.get(self.worker) else { return };
        let key = self.key;
        let _ = worker.jobs.send(Box::new(move |held| drop(held.remove(&key))));
        worker.held.fetch_sub(1, Ordering::Relaxed);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Barrier;

    fn put(place: &Place<u32>, value: u32) {
        place.run(move |thing| Some(*thing = Some(value))).unwrap();
    }

    fn get(place: &Place<u32>) -> Option<u32> {
        place.run(|thing| *thing)
    }

    #[test]
    fn a_job_that_panics_fails_and_takes_only_its_own_thing() {
        let pool = Pool::new(1).unwrap();
        let (first, second) = (pool.place(1).unwrap(), pool.place(2).unwrap());
        put(&first, 10);
        put(&second, 20);
        let failed = first.run(|thing| -> Option<()> {
            let _taken = thing.take();
            panic!("a fault while drawing")
        });
        assert_eq!(failed, None);
        assert_eq!(get(&first), None);
        assert_eq!(get(&second), Some(20));
        put(&first, 11);
        assert_eq!(get(&first), Some(11));
    }

    #[test]
    fn things_go_where_there_are_fewest_and_dropping_a_place_drops_the_thing() {
        let pool = Pool::new(2).unwrap();
        let places: Vec<_> = (1..=4).map(|key| pool.place(key).unwrap()).collect();
        assert_eq!(places.iter().map(|place| place.worker).collect::<Vec<_>>(), [0, 1, 0, 1]);
        let alive = Arc::new(());
        let kept = Pool::new(1).unwrap();
        let place = kept.place(1).unwrap();
        let value = alive.clone();
        place.run(move |thing| Some(*thing = Some(value))).unwrap();
        assert_eq!(Arc::strong_count(&alive), 2);
        drop(place);
        kept.place(2).unwrap().run(|_| Some(())).unwrap();
        assert_eq!(Arc::strong_count(&alive), 1);
        drop(places);
        assert_eq!(pool.place(9).unwrap().worker, 0);
        assert!(pool.workers.iter().all(|worker| worker.held.load(Ordering::Relaxed) == 0));
    }

    #[test]
    fn two_things_on_different_workers_work_at_the_same_time() {
        let pool: Arc<Pool<u32>> = Pool::new(2).unwrap();
        let meeting = Arc::new(Barrier::new(2));
        let (done, finished) = channel();
        for key in [1, 2] {
            let (place, meeting, done) = (pool.place(key).unwrap(), meeting.clone(), done.clone());
            std::thread::spawn(move || {
                place.run(move |_| Some(meeting.wait().is_leader()));
                done.send(()).unwrap();
            });
        }
        for _ in 0..2 {
            finished.recv_timeout(std::time::Duration::from_secs(10)).expect("one job waits for the other");
        }
    }

    #[test]
    fn no_more_than_eight_workers() {
        assert_eq!(Pool::<u32>::new(100).unwrap().workers.len(), 8);
        assert_eq!(Pool::<u32>::new(0).unwrap().workers.len(), 1);
    }
}
