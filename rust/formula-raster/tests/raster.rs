use path_raster::Contours;
use telegram_formula_raster::{Mask,raster,raster_into};

#[test]
fn coverage_and_fractional_color() {
    let mut c=Contours::new();
    c.push([[0.0,0.0],[1.5,0.0],[1.5,1.0],[0.0,1.0]]);
    let output=raster(2,1,&c,&[],[1.0,0.0,0.0,0.5],1<<23).unwrap();
    assert_eq!(output,[128,0,0,128,64,0,0,64]);
}
#[test]
fn text_masks_are_clipped_and_ordered() {
    let c=Contours::new();
    let masks=[Mask{x:-1,y:0,width:2,height:1,rgba:false,bytes:&[1,255]},
               Mask{x:0,y:0,width:1,height:1,rgba:true,bytes:&[0,64,0,128]}];
    assert_eq!(raster(2,1,&c,&masks,[1.0,0.0,0.0,1.0],1<<23).unwrap(),[127,64,0,255,0,0,0,0]);
}
#[test]
fn input_and_allocation_limits() {
    let c=Contours::new();
    assert!(raster(0,1,&c,&[],[1.0;4],1<<23).is_none());
    assert!(raster(16384,16384,&c,&[],[1.0;4],1<<23).is_none());
    assert!(raster(1,1,&c,&[],[f32::NAN;4],1<<23).is_none());
    assert!(raster(1,1,&c,&[Mask{x:0,y:0,width:2,height:2,rgba:true,bytes:&[0;15]}],[1.0;4],1<<23).is_none());
    assert!(raster(1,1,&c,&[Mask{x:i64::MAX,y:0,width:1,height:1,rgba:false,bytes:&[1]}],[1.0;4],1<<23).is_none());
    assert!(raster_into(1,1,&c,&[],[1.0;4],1<<23,&mut [0;3]).is_none());
}
