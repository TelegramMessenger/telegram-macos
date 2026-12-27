use crate::{Point, Rect};

const SLACK: f64 = 2.0;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Source {
    MainWindow,
    OtherApp,
    Overlay,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Decision {
    Pass,
    Keep { redispatch: bool },
    DismissPopups,
    Close { swallow: bool },
}

#[derive(Clone, Copy, Debug)]
pub struct Click<'a> {
    pub source: Source,
    pub point: Point,
    pub panel: Option<Rect>,
    pub shields: &'a [Rect],
    pub popups: &'a [Rect],
    pub hits_panel: bool,
    pub opening: bool,
    pub modal: bool,
}

pub fn screen_point(quartz: Point, primary_height: f64) -> Point {
    Point::new(quartz.x, primary_height - quartz.y)
}

pub fn moved_location(stored: Point, screen: Point, frame: Rect) -> Option<Point> {
    let current = Point::new(screen.x - frame.x, screen.y - frame.y);
    ((current.x - stored.x).abs() > 1.0 || (current.y - stored.y).abs() > 1.0).then_some(current)
}

pub fn decide(click: &Click) -> Decision {
    let Some(panel) = click.panel else {
        return Decision::Pass;
    };
    let in_popup = click.popups.iter().any(|popup| popup.normalized().covers(click.point));
    let is_shielded = in_popup
        || std::iter::once(&panel)
            .chain(click.shields)
            .any(|rect| !rect.is_empty() && rect.inset(-SLACK).covers(click.point));
    let is_busy = click.opening || click.modal;
    match click.source {
        Source::Overlay if is_shielded || click.hits_panel || is_busy || !click.popups.is_empty() => Decision::Pass,
        Source::Overlay => Decision::Close { swallow: true },
        _ if is_shielded => Decision::Keep { redispatch: !in_popup },
        _ if is_busy => Decision::Pass,
        _ if !click.popups.is_empty() => Decision::DismissPopups,
        source => Decision::Close { swallow: source == Source::MainWindow },
    }
}
