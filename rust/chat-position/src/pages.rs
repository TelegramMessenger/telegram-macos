use crate::decision::AdapterRequest;
use crate::events::PageDirection;
use crate::transaction::WindowEdges;
use crate::units::Px;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub(crate) struct PageRequests {
    pub(crate) older_requested: bool,
    pub(crate) newer_requested: bool,
}

impl PageRequests {
    #[inline]
    pub(crate) fn settle(&mut self, direction: PageDirection) {
        match direction {
            PageDirection::Older => self.older_requested = false,
            PageDirection::Newer => self.newer_requested = false,
        }
    }

    #[inline]
    pub(crate) fn evaluate(
        &mut self,
        above_viewport_px: Px,
        below_viewport_px: Px,
        ahead_px: Px,
        travel: i32,
        edges: WindowEdges,
        require_older: bool,
        require_newer: bool,
        requests: &mut Vec<AdapterRequest>,
    ) {
        if !edges.contains_oldest
            && !self.older_requested
            && ((travel <= 0 && above_viewport_px < ahead_px) || require_older)
        {
            self.older_requested = true;
            requests.push(AdapterRequest::LoadPage(PageDirection::Older));
        }
        if !edges.contains_newest
            && !self.newer_requested
            && ((travel >= 0 && below_viewport_px < ahead_px) || require_newer)
        {
            self.newer_requested = true;
            requests.push(AdapterRequest::LoadPage(PageDirection::Newer));
        }
    }
}
