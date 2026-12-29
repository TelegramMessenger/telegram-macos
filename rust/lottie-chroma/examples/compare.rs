use telegram_lottie_chroma as chroma;
use std::io::{BufWriter, Write};
fn main(){
 let input=std::fs::read(std::env::args().nth(1).unwrap()).unwrap();
 let mut out=BufWriter::new(std::io::stdout().lock());
 for bits in input.chunks_exact(8) {
     let scale=f64::from_bits(u64::from_le_bytes(bits.try_into().unwrap()));
     out.write_all(&chroma::byte_table(scale)).unwrap();
     let wide=chroma::wide_table(scale);
     let data:Vec<u8>=wide.into_iter().flat_map(u16::to_le_bytes).collect();
     out.write_all(&data).unwrap();
 }
 out.flush().unwrap();
}
