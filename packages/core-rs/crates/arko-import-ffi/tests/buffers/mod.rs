use arko_import::{arko_import_buf, arko_import_buf_free, arko_import_bytes};

pub fn bytes(data: &[u8]) -> arko_import_bytes {
    arko_import_bytes {
        ptr: data.as_ptr(),
        len: data.len(),
    }
}

pub fn take(mut buf: arko_import_buf) -> Vec<u8> {
    assert!(!buf.ptr.is_null() && buf.len > 0);
    let copy = unsafe { std::slice::from_raw_parts(buf.ptr, buf.len) }.to_vec();
    unsafe { arko_import_buf_free(&mut buf) };
    assert!(buf.ptr.is_null());
    assert_eq!(buf.len, 0);
    copy
}
