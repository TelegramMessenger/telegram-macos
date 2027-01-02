use crate::Estimator;

const PRIOR_WEIGHT: f64 = 4.0;
const PRIOR_HALF_LIFE: f64 = 300.0;
const IDLE_BEFORE_PRIOR: f64 = 60.0;

/// A kind of network, such as Wi-Fi. What was measured on one says nothing about another.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct NetworkClass(usize);

/// A load that takes its share of the network.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Load(pub u64);

#[derive(Clone, Debug, Default)]
struct Link {
    estimator: Option<Estimator>,
    sampled: Option<f64>,
    loads: Vec<(u64, f64)>,
    busy_since: Option<f64>,
    last_end: Option<f64>,
    latest_start: Option<f64>,
    latest_cancel: Option<f64>,
}

/// The speed of each kind of network, shared by every player, so that a second video starts from what the first one
/// measured.
///
/// Loads that run together are not charged the same seconds twice: each pays from the end of the one before it. The
/// time of a cancelled load goes to the loads still running, because their bytes moved during it too.
#[derive(Clone, Debug, Default)]
pub struct Store {
    links: Vec<(String, Link)>,
    next_load: u64,
}

impl Store {
    pub const fn new() -> Self {
        Self { links: Vec::new(), next_load: 0 }
    }

    pub fn class(&mut self, name: &str) -> NetworkClass {
        let place = self.links.iter().position(|(known, _)| known == name).unwrap_or_else(|| {
            self.links.push((name.to_owned(), Link::default()));
            self.links.len() - 1
        });
        NetworkClass(place)
    }

    pub fn name(&self, class: NetworkClass) -> &str {
        &self.links[class.0].0
    }

    fn link(&mut self, class: NetworkClass) -> &mut Link {
        &mut self.links[class.0].1
    }

    pub fn estimator(&self, class: NetworkClass) -> Option<&Estimator> {
        self.links[class.0].1.estimator.as_ref()
    }

    pub fn sample(&mut self, class: NetworkClass, duration_ms: f64, bytes: i64, default: f64, now: f64) -> Estimator {
        let link = self.link(class);
        let mut estimator = match (link.estimator, link.sampled.map(|sampled| now - sampled)) {
            (Some(estimator), Some(idle)) if idle >= IDLE_BEFORE_PRIOR => {
                estimator.aged(PRIOR_WEIGHT, 0.5_f64.powf(idle / PRIOR_HALF_LIFE))
            }
            (known, _) => known.unwrap_or_else(|| Estimator::new(default)),
        };
        estimator.sample(duration_ms, bytes);
        self.replace(class, estimator, now);
        estimator
    }

    pub fn replace(&mut self, class: NetworkClass, estimator: Estimator, now: f64) {
        let link = self.link(class);
        link.estimator = Some(estimator);
        link.sampled = Some(now);
    }

    /// What the other downloads of the account measured. It counts only until the first sample of this network.
    pub fn seed(&mut self, class: NetworkClass, bits_per_second: f64) {
        let link = self.link(class);
        if link.sampled.is_none() {
            link.estimator = Some(Estimator::new(bits_per_second));
        }
    }

    pub fn begin(&mut self, class: NetworkClass, now: f64) -> Load {
        let id = self.next_load;
        self.next_load += 1;
        let link = self.link(class);
        link.busy_since = Some(link.busy_since.map_or(now, |since| since.min(now)));
        link.latest_start = Some(link.latest_start.map_or(now, |start| start.max(now)));
        link.loads.push((id, now));
        Load(id)
    }

    /// The seconds of the network that the load pays for.
    pub fn end(&mut self, load: Load, now: f64) -> f64 {
        self.finish(load, now, false)
    }

    pub fn cancel(&mut self, load: Load, now: f64) {
        self.finish(load, now, true);
    }

    fn finish(&mut self, load: Load, now: f64, is_cancelled: bool) -> f64 {
        let place = |link: &Link| link.loads.iter().position(|&(id, _)| id == load.0);
        let found = self.links.iter_mut().find_map(|(_, link)| place(link).map(|place| (link, place)));
        let Some((link, place)) = found else {
            return 0.0;
        };
        link.loads.swap_remove(place);
        let busy_since = link.busy_since.unwrap_or(now);
        let charged = (now - busy_since.max(link.last_end.unwrap_or(busy_since))).max(0.0);
        if link.loads.is_empty() {
            (link.busy_since, link.last_end, link.latest_start, link.latest_cancel) = (None, None, None, None);
        } else if is_cancelled {
            link.latest_cancel = Some(link.latest_cancel.map_or(now, |cancel| cancel.max(now)));
        } else {
            let last_end = link.last_end.map_or(now, |end| end.max(now));
            link.last_end = Some(last_end);
            let next_start = link.loads.iter().map(|&(_, start)| start).fold(f64::INFINITY, f64::min);
            if link.latest_start.is_some_and(|start| start > last_end)
                && link.latest_cancel.is_none_or(|cancel| last_end >= cancel)
                && next_start > last_end
            {
                link.busy_since = Some(next_start);
            }
        }
        charged
    }
}
