pub trait Host: Sync {
    fn is_cancelled(&self) -> bool {
        false
    }

    fn decoded_jpeg(&self, picture: &[u8], width: usize, height: usize) -> Option<Vec<u8>>;

    fn inflated_start(&self, bytes: &[u8], limit: usize) -> Vec<u8>;

    fn inflated_zlib(&self, bytes: &[u8], size: usize) -> Option<Vec<u8>>;
}
