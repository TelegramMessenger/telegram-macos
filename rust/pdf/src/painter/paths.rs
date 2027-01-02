use super::{Clip, ColorSpace, Contour, Contours, Dict, Matrix, Painter, Point, mem, paint::transferred};
use crate::{
    budget::Budget,
    canvas::{self, TOLERANCE},
};
use path_raster::{Line, Lines, Stroke};

impl<'a> Painter<'_, 'a> {
    pub(super) fn reopen(&mut self) {
        if let Some(last) = self.path.last()
            && last.closed
        {
            self.path.push(Contour::new(last.points[0]));
        }
    }
    pub(super) fn curve(&mut self, first: Point, second: Point, end: Point) {
        if self.path.is_empty() {
            self.path.push(Contour::new(first));
        }
        self.reopen();
        if let Some(last) = self.path.last_mut() {
            last.points.extend([first, second, end]);
        }
        self.place = end;
    }
    pub(super) fn finish(&mut self, fills: bool, strokes: bool, even: bool, resources: &Dict<'a>) {
        let mut path = mem::take(&mut self.path);
        let clip = self.waiting_clip.take();
        if self.text_only {
            return;
        }
        let polygons = if path.is_empty() || !fills && clip.is_none() {
            Contours::new()
        } else {
            canvas::lines(path.iter().map(Contour::parts), self.state.matrix, TOLERANCE, &mut self.file.budget)
                .into_contours()
        };
        if self.hidden == 0 {
            if fills {
                let visible = visible(&polygons);
                self.fill(visible.as_ref().unwrap_or(&polygons), even, resources);
            }
            if strokes {
                self.stroke(&path, self.state.matrix, resources);
            }
        }
        if let Some(rule) = clip {
            self.state.clip = if path.is_empty() {
                Clip::default()
            } else {
                self.canvas.clip(&polygons, rule, &self.state.clip, &mut self.file.budget)
            };
        }
        path.clear();
        self.path = path;
    }

    pub(super) fn fill(&mut self, polygons: &Contours, even: bool, resources: &Dict<'a>) {
        if polygons.is_empty() {
            return;
        }
        let state = &self.state;
        if !matches!(state.fill.space.as_ref(), ColorSpace::Pattern(_)) {
            self.canvas.fill(
                polygons,
                even,
                &transferred(&state.transfer, state.fill.color),
                state.fill_alpha,
                state.blend,
                &state.clip,
                state.mask.as_ref(),
                &mut self.file.budget,
            );
        } else if let Some(paint) = self.paint(&state.fill.clone(), resources) {
            let state = &self.state;
            self.canvas.fill(
                polygons,
                even,
                &paint,
                state.fill_alpha,
                state.blend,
                &state.clip,
                state.mask.as_ref(),
                &mut self.file.budget,
            );
        }
    }

    pub(super) fn stroke(&mut self, path: &[Contour], matrix: Matrix, resources: &Dict<'a>) {
        let scale = matrix.scale();
        if path.is_empty() || scale <= 1e-9 || scale.is_nan() {
            return;
        }
        let Some(paint) = self.paint(&self.state.stroke.clone(), resources) else { return };
        let state = &self.state;
        let tolerance = TOLERANCE / scale;
        let width =
            if state.width * scale < 0.3 { 1. / scale * if state.width == 0. { 1. } else { 0.5 } } else { state.width };
        let pen = Stroke::new(width, state.miter, state.cap.into(), state.join.into(), tolerance);
        let budget = &mut self.file.budget;
        let painted = |contour: &&Contour| {
            state.cap == 1 && (contour.closed || contour.points.len() > 1)
                || contour.points.iter().any(|&point| point != contour.points[0])
        };
        let path = path.iter().filter(painted).map(Contour::parts);
        let lines = canvas::lines(path, Matrix::default(), tolerance, budget);
        let dashed = if state.dash.is_empty() {
            Vec::new()
        } else {
            lines.iter().map(|line| dash(line, &state.dash, state.phase, budget)).collect()
        };
        let mut pieces = Contours::new();
        let mut left: usize = 1 << 20;
        for (i, line) in lines.iter().enumerate() {
            let mut draw = |part: Line<'_>| {
                if left == 0 {
                    return true;
                }
                let used = pen.outline(part, left, &mut pieces);
                left = left.saturating_sub(used);
                budget.charge(used + part.points.len(), 32)
            };
            if let Some(Some(parts)) = dashed.get(i) {
                if !parts.iter().all(draw) {
                    return;
                }
            } else if !draw(line) {
                return;
            }
        }
        for point in pieces.points_mut() {
            *point = matrix.apply(*point);
        }
        self.canvas.fill(
            &pieces,
            false,
            &paint,
            state.stroke_alpha,
            state.blend,
            &state.clip,
            state.mask.as_ref(),
            budget,
        );
    }
}

fn thin(points: &[Point]) -> Option<[Point; 4]> {
    let &[mut left, mut top] = points.first()?;
    let (mut right, mut bottom) = (left, top);
    for &[x, y] in &points[1..] {
        if x < left {
            left = x;
        }
        if x > right {
            right = x;
        }
        if y < top {
            top = y;
        }
        if y > bottom {
            bottom = y;
        }
    }
    let (w, h) = (right - left, bottom - top);
    if (w < 0.02 || h < 0.02) && w.max(h) > 0.02 {
        if h < 0.02 {
            top = top.floor();
            bottom = top + 1.;
        } else {
            left = left.floor();
            right = left + 1.;
        }
        return Some([[left, top], [right, top], [right, bottom], [left, bottom]]);
    }
    None
}

fn visible(polygons: &Contours) -> Option<Contours> {
    let mut result = None;
    for (i, points) in polygons.iter().enumerate() {
        if let Some(rect) = thin(points) {
            let out = result.get_or_insert_with(|| {
                let mut out = Contours::new();
                for p in polygons.iter().take(i) {
                    out.push(p.iter().copied());
                }
                out
            });
            out.push(rect);
        } else if let Some(out) = &mut result {
            out.push(points.iter().copied());
        }
    }
    result
}

fn dash(path: Line<'_>, dash: &[f64], phase: f64, budget: &mut Budget<'_>) -> Option<Lines> {
    let first = *path.points.first()?;
    let total = dash.iter().sum::<f64>() * if dash.len() % 2 == 1 { 2. } else { 1. };
    let mut left = phase % total;
    let segments = || {
        path.points.iter().copied().zip(path.points.iter().copied().skip(1).chain(path.is_closed.then_some(first))).map(
            |(p, q)| {
                let (x, y) = (q[0] - p[0], q[1] - p[1]);
                (p, q, x, y, (x * x + y * y).sqrt())
            },
        )
    };
    let length = segments().map(|s| s.4).sum::<f64>();
    let marks = length / total * dash.len() as f64;
    if !marks.is_finite() || marks >= 16384. || !left.is_finite() || !budget.charge(marks as usize, 1 << 10) {
        return None;
    }
    if left < 0. {
        left += total;
    }
    let mut index = 0;
    while left > 0. && index < dash.len() * 2 && left >= dash[index % dash.len()] {
        left -= dash[index % dash.len()];
        index += 1;
    }
    let mut rest = dash[index % dash.len()] - left;
    let mut parts = Lines::new();
    if index % 2 == 0 {
        parts.start(first);
    }
    for (from, to, x, y, size) in segments() {
        if size <= 0. || !size.is_finite() {
            continue;
        }
        let mut at = 0.;
        while size - at > rest {
            at += rest;
            let t = at / size;
            let p = [from[0] + x * t, from[1] + y * t];
            if index % 2 == 0 {
                parts.line(p, false);
            } else {
                parts.start(p);
            }
            index += 1;
            rest = dash[index % dash.len()];
            if index > 1 << 17 {
                return None;
            }
        }
        rest -= size - at;
        if index % 2 == 0 {
            parts.line(to, false);
        }
    }
    Some(parts)
}
