use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::sync::{
    Arc, Mutex,
    atomic::{AtomicBool, Ordering},
    mpsc,
};
use std::time::Duration;
use telegram_tiff_pictures::{Host, PhotoshopPicture, Size, TiffPicture, WindowsBitmap};

const FILE_LIMIT: usize = 64 * 1024 * 1024;
const PHOTOSHOP: u64 = 4096;
const BITMAP: u64 = 4097;

fn info(key: u64, input: &[u8], output: &mut [u8]) -> bool {
    if input.len() > FILE_LIMIT || output.len() != 65 {
        return false;
    }
    output[64] = 0;
    let fields = match key {
        0..4096 => TiffPicture::new(input, key as usize).map(|p| {
            output[64] = u8::from(p.needs_decoder());
            let (x, y) = p.corrected_size().unwrap_or_default();
            [
                p.width as u64,
                p.height as u64,
                p.orientation as u64,
                p.page_count as u64,
                u64::from(p.has_alpha),
                p.reserved_bytes() as u64,
                x.to_bits(),
                y.to_bits(),
            ]
        }),
        PHOTOSHOP => PhotoshopPicture::new(input).map(|p| {
            output[64] = u8::from(p.needs_decoder());
            [
                p.width as u64,
                p.height as u64,
                p.orientation as u64,
                1,
                u64::from(p.has_alpha),
                p.buffer_bytes() as u64,
                0,
                0,
            ]
        }),
        BITMAP => WindowsBitmap::new(input).map(|p| {
            [
                p.width as u64,
                p.height as u64,
                1,
                1,
                u64::from(p.has_alpha),
                p.buffer_bytes() as u64,
                0,
                0,
            ]
        }),
        _ => None,
    };
    let Some(fields) = fields else { return false };
    for (word, field) in output.as_chunks_mut::<8>().0.iter_mut().zip(fields) {
        word.copy_from_slice(&field.to_le_bytes());
    }
    true
}

struct Render {
    key: u64,
    size: Size,
    turned: bool,
}

impl Render {
    fn new(options: u64) -> Option<Self> {
        let key = options >> 33;
        let turned = options & (1 << 32) != 0;
        let width = (options & 0xffff) as usize + 1;
        let height = ((options >> 16) & 0xffff) as usize + 1;
        if key > BITMAP || (key == BITMAP && turned) || width > FILE_LIMIT / 4 / height {
            return None;
        }
        Some(Self {
            key,
            size: Size { width, height },
            turned,
        })
    }
}

struct Request {
    data: Vec<u8>,
    limit: usize,
    reply: mpsc::Sender<Vec<u8>>,
}

struct Worker {
    render: Render,
    jpeg_limit: usize,
    requests: Option<mpsc::Sender<Request>>,
    cancelled: Arc<AtomicBool>,
}

struct Job {
    worker: Mutex<Option<Worker>>,
    requests: Mutex<mpsc::Receiver<Request>>,
    pending: Mutex<Option<(usize, mpsc::Sender<Vec<u8>>)>>,
    cancelled: Arc<AtomicBool>,
    result: Mutex<Option<(Vec<u8>, bool)>>,
}

impl Drop for Job {
    fn drop(&mut self) {
        self.cancelled.store(true, Ordering::Relaxed);
    }
}

impl Worker {
    fn draw(&mut self, input: &[u8]) -> Option<(Vec<u8>, bool)> {
        if input.len() > FILE_LIMIT {
            return None;
        }
        let Render { key, size, turned } = self.render;
        let pixels = match key {
            BITMAP => return WindowsBitmap::new(input)?.premultiplied_bgra(size, self),
            PHOTOSHOP => PhotoshopPicture::new(input)?.premultiplied_bgra(size, turned, self)?,
            page => {
                let picture = TiffPicture::new(input, page as usize)?;
                let cell = picture.cell_size();
                self.jpeg_limit = cell.width.checked_mul(cell.height)?.checked_mul(4)?;
                picture.premultiplied_bgra(size, turned, self)?
            }
        };
        Some((pixels, false))
    }

    fn request(&self, kind: u8, input: &[u8], first: usize, second: usize, limit: usize) -> Option<Vec<u8>> {
        if self.is_cancelled() || input.len() > FILE_LIMIT + 65536 || limit > 512 * 1024 * 1024 {
            return None;
        }
        let (reply, response) = mpsc::channel();
        let mut data = Vec::with_capacity(input.len() + 13);
        data.push(kind);
        data.extend_from_slice(&u32::try_from(first).ok()?.to_le_bytes());
        data.extend_from_slice(&u32::try_from(second).ok()?.to_le_bytes());
        data.extend_from_slice(&u32::try_from(limit).ok()?.to_le_bytes());
        data.extend_from_slice(input);
        let Some(requests) = &self.requests else {
            self.cancelled.store(true, Ordering::Relaxed);
            return None;
        };
        requests.send(Request { data, limit, reply }).ok()?;
        let result = response.recv_timeout(Duration::from_secs(30)).ok();
        if result.is_none() {
            self.cancelled.store(true, Ordering::Relaxed);
        }
        result
    }
}

impl Host for Worker {
    fn is_cancelled(&self) -> bool {
        self.cancelled.load(Ordering::Relaxed)
    }

    fn decoded_jpeg(&self, picture: &[u8], width: usize, height: usize) -> Option<Vec<u8>> {
        self.request(1, picture, width, height, self.jpeg_limit)
    }

    fn inflated_start(&self, bytes: &[u8], limit: usize) -> Vec<u8> {
        self.request(2, bytes, limit, 0, limit).unwrap_or_default()
    }

    fn inflated_zlib(&self, bytes: &[u8], size: usize) -> Option<Vec<u8>> {
        self.request(3, bytes, size, 0, size)
    }
}

fn open(options: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            let &[background @ 0..=1] = input else { return None };
            let render = Render::new(options)?;
            let (tx, rx) = mpsc::channel();
            let cancelled = Arc::new(AtomicBool::new(false));
            let worker = Worker {
                render,
                jpeg_limit: 0,
                requests: (background == 1).then_some(tx),
                cancelled: cancelled.clone(),
            };
            Some(Job {
                worker: Mutex::new(Some(worker)),
                requests: Mutex::new(rx),
                pending: Mutex::new(None),
                cancelled,
                result: Mutex::new(None),
            })
        },
    )
}

fn draw(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if !output.is_empty() {
        return false;
    }
    let Some(mut worker) = find::<Job>(id).and_then(|job| job.worker.lock().ok()?.take()) else {
        return false;
    };
    let Some(result) = worker.draw(input) else {
        return false;
    };
    if worker.is_cancelled() {
        return false;
    }
    let Some(job) = find::<Job>(id) else { return false };
    let Ok(mut slot) = job.result.lock() else { return false };
    *slot = Some(result);
    true
}

fn next(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let job = find::<Job>(id)?;
        let mut pending = job.pending.lock().ok()?;
        if !input.is_empty() || pending.is_some() {
            return None;
        }
        match job.requests.lock().ok()?.recv_timeout(Duration::from_millis(5)) {
            Ok(Request { data, limit, reply }) => {
                *pending = Some((limit, reply));
                Some(data)
            }
            Err(mpsc::RecvTimeoutError::Timeout) => Some(Vec::new()),
            Err(mpsc::RecvTimeoutError::Disconnected) => {
                let result = job.result.lock().ok()?;
                Some(vec![u8::from(result.as_ref()?.1)])
            }
        }
    })
}

fn reply(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some((limit, tx)) = find::<Job>(id).and_then(|job| job.pending.lock().ok()?.take()) else {
        return false;
    };
    output.is_empty() && input.len() <= limit && tx.send(input.to_vec()).is_ok()
}

fn pixels(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if !input.is_empty() {
            return None;
        }
        Some(find::<Job>(id)?.result.lock().ok()?.take()?.0)
    })
}

loom_bridge::border! {
    fill telegram_tiff_info = info;
    fill telegram_tiff_draw = draw;
    fill telegram_tiff_reply = reply;
}
loom_bridge::border! {
    answer telegram_tiff_open = open;
    answer telegram_tiff_next = next;
    answer telegram_tiff_pixels = pixels;
}
