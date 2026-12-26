use std::hint::black_box;

pub fn wipe<Value: Copy + Default>(values: &mut [Value]) {
    values.fill(Value::default());
    black_box(values);
}
