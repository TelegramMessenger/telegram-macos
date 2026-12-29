use std::io::{self,BufRead};
use telegram_caption_offsets::{Item, offsets};
fn main() {
    for line in io::stdin().lock().lines() {
        let line=line.unwrap();
        let mut it=line.split_whitespace().map(|s|s.parse::<i64>().unwrap());
        let Some(length)=it.next() else {continue};
        let count=it.next().unwrap();
        let items=(0..count).map(|_|Item{start:it.next().unwrap(),end:it.next().unwrap(),emoji:it.next().unwrap()!=0}).collect::<Vec<_>>();
        let p=offsets(length,&items).unwrap();
        let text=p.iter().map(|x|format!("{},{},{},{}", x.start,x.end,u8::from(x.selected),u8::from(x.replacement))).collect::<Vec<_>>().join(";");
        println!("{text}");
    }
}
