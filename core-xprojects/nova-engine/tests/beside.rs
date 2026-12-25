#![crate_type = "staticlib"]

use std::alloc::{GlobalAlloc, Layout, System};
use std::sync::atomic::{AtomicUsize, Ordering};

struct Counted;
static HELD: AtomicUsize = AtomicUsize::new(0);

unsafe impl GlobalAlloc for Counted {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        HELD.fetch_add(layout.size(), Ordering::Relaxed);
        unsafe { System.alloc(layout) }
    }

    unsafe fn dealloc(&self, pointer: *mut u8, layout: Layout) {
        HELD.fetch_sub(layout.size(), Ordering::Relaxed);
        unsafe { System.dealloc(pointer, layout) }
    }
}

#[global_allocator]
static ALLOCATOR: Counted = Counted;

#[unsafe(no_mangle)]
pub extern "C" fn beside_catches_its_panic() -> i32 {
    let before = HELD.load(Ordering::Relaxed);
    let block = std::hint::black_box(vec![0u8; 1000]);
    let counted = HELD.load(Ordering::Relaxed) - before;
    std::panic::set_hook(Box::new(|_| {}));
    let caught = std::panic::catch_unwind(|| if std::hint::black_box(true) { panic!("caught") });
    if caught.is_err() && counted == block.len() { 42 } else { 0 }
}
