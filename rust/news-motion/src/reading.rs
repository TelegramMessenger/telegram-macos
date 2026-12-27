use crate::larger;

const REACH: f64 = 0.25;
const DIRECTION_STEP: f64 = 2.0;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Step {
    Hold,
    Stop,
    Run,
    Place(f64),
}

#[derive(Clone, Copy)]
enum Course {
    Ease { from: f64, to: f64, start: f64, duration: f64 },
    Track(f64),
}

#[derive(Default)]
pub struct ReadingMotion {
    pub placed: Option<f64>,
    course: Option<Course>,
    stepped_at: f64,
    direction: f64,
    anchor: Option<f64>,
}

impl ReadingMotion {
    pub fn begin(&mut self, now: f64) {
        self.stepped_at = now;
    }

    pub fn stop(&mut self) {
        self.course = None;
    }

    pub fn is_moved(&self, offset: f64) -> bool {
        (offset - self.placed.unwrap_or(f64::MIN)).abs() > 1.0
    }

    pub fn move_to(&mut self, target: f64, offset: f64, height: f64, duration: f64, now: f64) -> Step {
        self.direction = 0.0;
        self.anchor = None;
        let distance = (target - offset).abs();
        if !(duration > 0.0 && distance > REACH) {
            self.stop();
            return Step::Place(target);
        }
        let from =
            if distance > height { if target > offset { target - height } else { target + height } } else { offset };
        self.placed = Some(offset);
        self.course = Some(Course::Ease { from, to: target, start: now, duration });
        Step::Run
    }

    pub fn track(&mut self, target: f64, offset: f64, height: f64, animated: bool, now: f64) -> Step {
        if let Some(anchor) = self.anchor {
            if (target - anchor).abs() >= DIRECTION_STEP {
                self.direction = if target > anchor { 1.0 } else { -1.0 };
                self.anchor = Some(target);
            }
        } else {
            self.anchor = Some(target);
        }
        if let Some(Course::Ease { to, start, duration, .. }) = &mut self.course
            && now < *start + *duration
        {
            *to = target;
            return Step::Hold;
        }
        let distance = (target - offset).abs();
        if distance <= REACH || distance.is_nan() {
            if matches!(self.course, Some(Course::Track(_))) {
                self.stop();
                return Step::Stop;
            }
            return Step::Hold;
        }
        if !(distance < height && animated) {
            self.stop();
            return Step::Place(target);
        }
        if self.course.is_none() {
            self.placed = Some(offset);
        }
        self.course = Some(Course::Track(target));
        Step::Run
    }

    pub fn kept(&self, offset: f64) -> f64 {
        offset - self.placed.unwrap_or(offset)
    }

    pub fn list_moved(&mut self, shift: f64, residual: f64, offset: f64) -> Option<f64> {
        if let Some(Course::Ease { from, to, .. }) = &mut self.course {
            *from += shift;
            *to += shift;
        }
        if residual.abs() > 0.5 {
            Some(offset + residual)
        } else {
            self.placed = Some(offset);
            None
        }
    }

    pub fn step(
        &mut self,
        time: f64,
        offset: f64,
        held: bool,
        attached: bool,
        follow: impl FnOnce() -> Option<f64>,
    ) -> (Option<f64>, bool) {
        let Some(course) = &mut self.course else { return (None, false) };
        let elapsed = larger(0.0, time - self.stepped_at).min(0.05);
        self.stepped_at = time;
        if held {
            return (None, true);
        }
        let shifted = self.placed.map_or(0.0, |placed| offset - placed);
        let (next, runs) = match course {
            Course::Ease { from, to, start, duration } => {
                if shifted.abs() > 0.5 {
                    *from += shifted;
                    *to += shifted;
                }
                let progress = larger(0.0, (time - *start) / *duration).min(1.0);
                let eased = progress * progress * (3.0 - 2.0 * progress);
                (*from + (*to - *from) * eased, progress < 1.0)
            }
            Course::Track(to) => {
                if !attached {
                    self.stop();
                    return (None, false);
                }
                if let Some(target) = follow() {
                    *to = target;
                } else if shifted.abs() > 0.5 {
                    *to += shifted;
                }
                let delta = *to - offset;
                let mut next =
                    if delta.abs() <= REACH { *to } else { offset + delta * (1.0 - (-elapsed / 0.07).exp()) };
                if self.direction != 0.0 && (next - offset) * self.direction < 0.0 && delta.abs() < DIRECTION_STEP * 2.0
                {
                    next = offset;
                }
                (next, next != *to && next != offset)
            }
        };
        if !runs {
            self.stop();
        }
        (Some(next), runs)
    }
}
