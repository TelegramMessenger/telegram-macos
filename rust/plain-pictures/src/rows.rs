use crate::limits::is_valid_target;
use crate::{IsCancelled, Shrink};
use telegram_tiff_pictures::{Part, Plan, Size};

pub fn drawn<State>(
    [source, target]: [Size; 2],
    has_threads: bool,
    is_cancelled: IsCancelled,
    shrink: Shrink,
    start: impl Fn() -> State + Sync,
    draw: impl Fn(&mut State, &mut Part, usize) -> Option<()> + Sync,
) -> Option<Vec<u8>> {
    if !is_valid_target(source, target) {
        return None;
    }
    let mut plan = Plan::rows(source, source);
    if !has_threads {
        plan.threads = 1;
    }
    let pixels = plan.render(start, |state, part| {
        part.start_band(part.rows());
        for row in part.rows() {
            if is_cancelled() {
                return None;
            }
            draw(state, part, row)?;
        }
        part.finish_band();
        Some(())
    })?;
    if is_cancelled() {
        return None;
    }
    if source == target {
        return Some(pixels);
    }
    let mut output = vec![0; target.width * target.height * 4];
    shrink(&pixels, source, &mut output, target).then_some(output)
}
