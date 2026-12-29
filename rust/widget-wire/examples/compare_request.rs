use std::{fs,io::{Write,BufWriter},convert::TryInto};
use telegram_widget_wire::request::Request;
fn main() {
    let args: Vec<_> = std::env::args().collect();
    let input=fs::read(&args[1]).unwrap();
    let mut output=BufWriter::new(fs::File::create(&args[2]).unwrap());
    let mut p=0; let mut accepted=0; let mut rejected=0;
    while p<input.len() {
        let max=i64::from_be_bytes(input[p+1..p+9].try_into().unwrap());
        let n=u32::from_be_bytes(input[p+9..p+13].try_into().unwrap()) as usize;
        p+=13;
        if let Some(request)=usize::try_from(max).ok().and_then(|max| Request::decode(&input[p..p+n],max)) {
            let b=request.encode().unwrap();
            output.write_all(&[1,u8::from(request.call.needs_answer())]).unwrap();
            output.write_all(&(b.len() as u32).to_be_bytes()).unwrap();
            output.write_all(&b).unwrap();
            accepted+=1;
        }else {output.write_all(&[0]).unwrap();rejected+=1;}
        p+=n;
    }
    output.flush().unwrap();
    println!("accepted {accepted} rejected {rejected}");
}
