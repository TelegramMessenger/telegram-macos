#![allow(unsafe_code)]

use crate::stream::{Driver, Released, Woken, released};
use std::ffi::c_void;
use std::mem::ManuallyDrop;
use std::ptr::{null, null_mut};
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering::SeqCst};

const WAVE_MAPPER: u32 = u32::MAX;
const CALLBACK_EVENT: u32 = 0x50000;
const DONE: u32 = 1;
const IN_QUEUE: u32 = 0x10;
const INFINITE: u32 = u32::MAX;
const WAIT_TIMEOUT: u32 = 258;
const LOCAL_MACHINE: usize = 0x8000_0002_u32 as i32 as usize;
const NOTIFY_WOW64_64: u32 = 0x10 | 0x100;
const NAME_AND_VALUES: u32 = 1 | 4;
const INSTANCE_ID: u32 = 0x800 + 17;
const INSTANCE_ID_SIZE: u32 = 0x800 + 18;

#[repr(C, packed)]
struct Format {
    tag: u16,
    channels: u16,
    rate: u32,
    bytes_per_second: u32,
    align: u16,
    bits: u16,
    extra: u16,
}

#[repr(C)]
struct Header {
    data: *mut u8,
    length: u32,
    recorded: u32,
    user: usize,
    flags: u32,
    loops: u32,
    next: *mut c_void,
    reserved: usize,
}

#[repr(C)]
struct Caps {
    ids: [u16; 2],
    version: u32,
    name: [u16; 32],
    formats: u32,
    channels: [u16; 2],
    support: u32,
}

const HEADER: u32 = size_of::<Header>() as u32;
const _: () = assert!(size_of::<Format>() == 18 && size_of::<Caps>() == 84);

#[link(name = "winmm")]
unsafe extern "system" {
    fn waveOutOpen(out: *mut usize, device: u32, format: *const Format, event: usize, data: usize, flags: u32) -> u32;
    fn waveOutPrepareHeader(out: usize, header: *mut Header, size: u32) -> u32;
    fn waveOutWrite(out: usize, header: *mut Header, size: u32) -> u32;
    fn waveOutUnprepareHeader(out: usize, header: *mut Header, size: u32) -> u32;
    fn waveOutReset(out: usize) -> u32;
    fn waveOutClose(out: usize) -> u32;
    fn waveOutGetNumDevs() -> u32;
    fn waveOutGetDevCapsW(device: usize, caps: *mut Caps, size: u32) -> u32;
    fn waveOutMessage(out: usize, message: u32, first: usize, second: usize) -> u32;
}

#[link(name = "kernel32")]
unsafe extern "system" {
    fn CreateEventW(security: *const c_void, manual: i32, set: i32, name: *const u16) -> usize;
    fn SetEvent(event: usize) -> i32;
    fn ResetEvent(event: usize) -> i32;
    fn WaitForSingleObject(handle: usize, milliseconds: u32) -> u32;
    fn WaitForMultipleObjects(count: u32, handles: *const usize, all: i32, milliseconds: u32) -> u32;
    fn CloseHandle(handle: usize) -> i32;
}

#[link(name = "advapi32")]
unsafe extern "system" {
    fn RegOpenKeyExW(key: usize, name: *const u16, options: u32, access: u32, out: *mut usize) -> i32;
    fn RegNotifyChangeKeyValue(key: usize, subtree: i32, filter: u32, event: usize, later: i32) -> i32;
    fn RegCloseKey(key: usize) -> i32;
}

struct Event(usize);

impl Event {
    fn new(manual: bool) -> Option<Self> {
        let handle = unsafe { CreateEventW(null(), i32::from(manual), 0, null()) };
        (handle != 0).then(|| Self(handle))
    }

    fn set(&self) {
        unsafe { SetEvent(self.0) };
    }

    fn clear(&self) {
        unsafe { ResetEvent(self.0) };
    }

    fn first_of(&self, other: &Event, milliseconds: u32) -> u32 {
        let handles = [self.0, other.0];
        unsafe { WaitForMultipleObjects(2, handles.as_ptr(), 0, milliseconds) }
    }
}

impl Drop for Event {
    fn drop(&mut self) {
        unsafe { CloseHandle(self.0) };
    }
}

pub struct Block {
    header: *mut Header,
    data: ManuallyDrop<Vec<u8>>,
    is_released: bool,
}

unsafe impl Send for Block {}

impl Drop for Block {
    fn drop(&mut self) {
        if self.is_released {
            unsafe {
                drop(Box::from_raw(self.header));
                ManuallyDrop::drop(&mut self.data);
            }
        }
    }
}

pub struct Device {
    handle: AtomicUsize,
    done: ManuallyDrop<Event>,
    stop: ManuallyDrop<Event>,
}

impl Device {
    pub fn open(rate: u32, channels: u32) -> Option<Self> {
        let (done, stop) = (Event::new(false)?, Event::new(true)?);
        let align = u16::try_from(channels * 2).ok()?;
        let format = Format {
            tag: 1,
            channels: u16::try_from(channels).ok()?,
            rate,
            bytes_per_second: rate.checked_mul(u32::from(align))?,
            align,
            bits: 16,
            extra: 0,
        };
        let mut handle = 0;
        let status = unsafe { waveOutOpen(&mut handle, WAVE_MAPPER, &format, done.0, 0, CALLBACK_EVENT) };
        if status != 0 || handle == 0 {
            return None;
        }
        done.clear();
        Some(Self { handle: AtomicUsize::new(handle), done: ManuallyDrop::new(done), stop: ManuallyDrop::new(stop) })
    }

    fn flags(block: &Block) -> u32 {
        unsafe { std::ptr::read_volatile(&raw const (*block.header).flags) }
    }
}

impl Drop for Device {
    fn drop(&mut self) {
        if *self.handle.get_mut() == 0 {
            unsafe {
                ManuallyDrop::drop(&mut self.done);
                ManuallyDrop::drop(&mut self.stop);
            }
        }
    }
}

impl Driver for Device {
    type Block = Block;

    fn block(&self, bytes: usize) -> Option<Block> {
        let mut data = ManuallyDrop::new(vec![0; bytes]);
        let header = Box::into_raw(Box::new(Header {
            data: data.as_mut_ptr(),
            length: u32::try_from(bytes).ok()?,
            recorded: 0,
            user: 0,
            flags: 0,
            loops: 0,
            next: null_mut(),
            reserved: 0,
        }));
        let mut block = Block { header, data, is_released: false };
        block.is_released = unsafe { waveOutPrepareHeader(self.handle.load(SeqCst), header, HEADER) } != 0;
        (!block.is_released).then_some(block)
    }

    fn done(&self, block: &Block) -> bool {
        Self::flags(block) & DONE != 0
    }

    fn write(&self, block: &mut Block, pcm: &[u8]) -> bool {
        let (count, size) = (pcm.len().min(block.data.len()), block.data.len());
        let Ok(length) = u32::try_from(count) else {
            return false;
        };
        unsafe {
            let data = (*block.header).data;
            std::ptr::copy_nonoverlapping(pcm.as_ptr(), data, count);
            std::ptr::write_bytes(data.add(count), 0, size - count);
            (*block.header).length = length;
            waveOutWrite(self.handle.load(SeqCst), block.header, HEADER) == 0
        }
    }

    fn reset(&self) {
        let handle = self.handle.load(SeqCst);
        if handle != 0 {
            unsafe { waveOutReset(handle) };
        }
    }

    fn release(&self, block: &mut Block) -> Released {
        if Self::flags(block) & IN_QUEUE != 0 {
            return Released::Playing;
        }
        let outcome = released(unsafe { waveOutUnprepareHeader(self.handle.load(SeqCst), block.header, HEADER) });
        block.is_released = outcome == Released::Yes;
        outcome
    }

    fn close(&self) -> Released {
        let outcome = released(unsafe { waveOutClose(self.handle.load(SeqCst)) });
        if outcome == Released::Yes {
            self.handle.store(0, SeqCst);
        }
        outcome
    }

    fn set_stopped(&self, stopped: bool) {
        if stopped {
            self.stop.set();
        } else {
            self.stop.clear();
            self.done.clear();
        }
    }

    fn wait(&self, milliseconds: u32) -> Woken {
        match self.stop.first_of(&self.done, milliseconds) {
            0 => Woken::Stop,
            1 => Woken::Done,
            WAIT_TIMEOUT => Woken::Timeout,
            _ => Woken::Failed,
        }
    }

    fn nap(&self) {
        unsafe { WaitForSingleObject(self.done.0, 10) };
    }
}

pub struct Watch {
    key: usize,
    change: Event,
    stop: Event,
    is_cancelled: AtomicBool,
}

impl Watch {
    pub fn open() -> Option<Self> {
        let path: Vec<u16> =
            "SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\MMDevices\\Audio\\Render\0".encode_utf16().collect();
        let (change, stop) = (Event::new(false)?, Event::new(true)?);
        let mut key = 0;
        let status = unsafe { RegOpenKeyExW(LOCAL_MACHINE, path.as_ptr(), 0, NOTIFY_WOW64_64, &mut key) };
        (status == 0 && key != 0).then(|| Self { key, change, stop, is_cancelled: AtomicBool::new(false) })
    }

    pub fn changed(&self) -> bool {
        !self.is_cancelled.load(SeqCst)
            && unsafe { RegNotifyChangeKeyValue(self.key, 1, NAME_AND_VALUES, self.change.0, 1) } == 0
            && self.stop.first_of(&self.change, INFINITE) == 1
            && !self.is_cancelled.load(SeqCst)
    }

    pub fn cancel(&self) {
        self.is_cancelled.store(true, SeqCst);
        self.stop.set();
    }
}

impl Drop for Watch {
    fn drop(&mut self) {
        unsafe { RegCloseKey(self.key) };
    }
}

fn text(units: &[u16]) -> Option<Vec<u16>> {
    let count = units.iter().position(|&unit| unit == 0).unwrap_or(units.len());
    (count > 0).then(|| units[..count].to_vec())
}

pub fn default_id() -> Option<Vec<u16>> {
    if unsafe { waveOutGetNumDevs() } == 0 {
        return None;
    }
    let mut size = 0_u32;
    let asked = unsafe { waveOutMessage(0, INSTANCE_ID_SIZE, (&raw mut size).expose_provenance(), 0) };
    if asked == 0 && (2..=4096).contains(&size) {
        let mut units = [0_u16; 2049];
        let read = unsafe { waveOutMessage(0, INSTANCE_ID, units.as_mut_ptr().expose_provenance(), size as usize) };
        let found = text(&units[..size as usize / 2]).filter(|_| read == 0);
        if found.is_some() {
            return found;
        }
    }
    let mut caps = Caps { ids: [0; 2], version: 0, name: [0; 32], formats: 0, channels: [0; 2], support: 0 };
    let status = unsafe { waveOutGetDevCapsW(0, &mut caps, size_of::<Caps>() as u32) };
    text(&caps.name).filter(|_| status == 0)
}
