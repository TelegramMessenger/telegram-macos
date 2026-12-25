use qrcodegen::{QrCode, QrCodeEcc};

use crate::memory::{input, output};

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pc_qr_encode(text: *const u8, count: usize, out: *mut u8, capacity: usize) -> i32 {
    let bytes = unsafe { input(text, count) };
    let Ok(code) = QrCode::encode_binary(bytes, QrCodeEcc::Quartile) else { return 0 };
    let side = code.size();
    let cells = (side * side) as usize;
    if cells > capacity || out.is_null() {
        return 0;
    }
    let out = unsafe { output(out, cells) };
    for y in 0..side {
        for x in 0..side {
            out[(y * side + x) as usize] = code.get_module(x, y) as u8;
        }
    }
    side
}

#[cfg(test)]
mod tests {
    #[test]
    fn encodes_a_link() {
        let text = b"tg://login?token=AAAA";
        let mut cells = vec![2u8; 177 * 177];
        let side = unsafe { super::pc_qr_encode(text.as_ptr(), text.len(), cells.as_mut_ptr(), cells.len()) };
        assert_eq!(side, 29);
        assert_eq!(&cells[..8], &[1, 1, 1, 1, 1, 1, 1, 0]);
        assert_eq!(unsafe { super::pc_qr_encode(text.as_ptr(), text.len(), cells.as_mut_ptr(), 10) }, 0);
        assert_eq!(unsafe { super::pc_qr_encode(text.as_ptr(), text.len(), std::ptr::null_mut(), cells.len()) }, 0);
        assert!(unsafe { super::pc_qr_encode(std::ptr::null(), 0, cells.as_mut_ptr(), cells.len()) } > 0);
    }
}
