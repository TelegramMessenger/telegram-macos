use telegram_formula_raster as raster;
use std::io::{self,BufRead,Write};
use path_raster::Contours;
use raster::Mask;
fn main(){
 let stdin=io::stdin();let mut out=io::BufWriter::new(io::stdout().lock());
 for line in stdin.lock().lines(){
  let l=line.unwrap(); let mut it=l.split_whitespace();
  let mut v=||it.next().unwrap().parse::<i64>().unwrap();
  let (w,h)=(v() as usize,v() as usize);let color=[v(),v(),v(),v()].map(|x|(x as f64/255.0) as f32);
  let work=v() as usize;let mut geometry=Contours::new();
  for _ in 0..v(){let n=v();let p:Vec<_>=(0..n).map(|_|[v() as f64/8.0,v() as f64/8.0]).collect();geometry.push(p);}
  let mut owned=Vec::new();
  for _ in 0..v(){let (x,y,w,h,rgba)=(v(),v(),v() as usize,v() as usize,v()!=0);let b=(0..w*h*if rgba{4}else{1}).map(|_|v() as u8).collect::<Vec<_>>();owned.push((x,y,w,h,rgba,b));}
  let masks:Vec<_>=owned.iter().map(|(x,y,w,h,rgba,b)|Mask{x:*x,y:*y,width:*w,height:*h,rgba:*rgba,bytes:b}).collect();
  if let Some(result)=raster::raster(w,h,&geometry,&masks,color,work){
   let hex=b"0123456789abcdef";let mut line=Vec::with_capacity(result.len()*2+1);
   for b in result{line.push(hex[(b>>4)as usize]);line.push(hex[(b&15)as usize]);}
   line.push(b'\n');out.write_all(&line).unwrap();
  }else{writeln!(out,"none").unwrap()}
 }
}
