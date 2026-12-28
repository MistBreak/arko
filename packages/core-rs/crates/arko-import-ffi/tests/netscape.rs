mod buffers;
#[path = "../../arko-import-core/tests/support/mod.rs"]
mod support;

use std::mem::MaybeUninit;
use std::ptr;

use arko_import::{
    arko_import_buf, arko_import_bytes, arko_import_netscape_bookmarks, arko_import_status,
    ARKO_IMPORT_MAX_INPUT_BYTES,
};
use arko_import_core::{netscape_bookmarks, ProfileFile};
use buffers::{bytes, take};
use serde_json::{json, Value};

const SIMPLE: &[u8] = b"<DL><p><DT><A HREF=\"javascript:void(0)\" ADD_DATE=\"1700000000\">A</A></DL><p>";

fn call(html: *const arko_import_bytes) -> (arko_import_status, arko_import_buf) {
    let mut out = MaybeUninit::<arko_import_buf>::uninit();
    let status = unsafe { arko_import_netscape_bookmarks(html, out.as_mut_ptr()) };
    (status, unsafe { out.assume_init() })
}

fn answer(status: arko_import_status, buf: arko_import_buf) -> (arko_import_status, Value) {
    (status, support::unbounded(&take(buf)))
}

#[test]
fn a_bookmarks_file_parses_through_the_c_abi() {
    let (status, buf) = call(&bytes(SIMPLE));
    let (status, value) = answer(status, buf);
    assert_eq!(status, arko_import_status::Ok);
    assert_eq!(
        value,
        json!({"type":"folder","title":"Bookmarks","children":[
            {"type":"url","title":"A","url":"javascript:void(0)","dateAdded":1_700_000_000_000.0}]})
    );
}

#[test]
fn the_output_slot_is_written_without_being_read() {
    let mut out = MaybeUninit::<arko_import_buf>::uninit();
    unsafe {
        out.as_mut_ptr()
            .cast::<u8>()
            .write_bytes(0xA5, size_of::<arko_import_buf>())
    };
    let status = unsafe { arko_import_netscape_bookmarks(&bytes(SIMPLE), out.as_mut_ptr()) };
    assert_eq!(status, arko_import_status::Ok);
    take(unsafe { out.assume_init() });
}

#[test]
fn a_null_output_slot_is_refused() {
    let status = unsafe { arko_import_netscape_bookmarks(&bytes(SIMPLE), ptr::null_mut()) };
    assert_eq!(status, arko_import_status::InvalidArgument);
}

#[test]
fn a_missing_empty_or_bogus_file_answers_with_a_code() {
    let (status, buf) = call(ptr::null());
    assert_eq!(
        answer(status, buf),
        (arko_import_status::NotFound, json!({"code": "notFound"}))
    );
    let empty = arko_import_bytes {
        ptr: ptr::null(),
        len: 0,
    };
    let (status, buf) = call(&empty);
    assert_eq!(
        answer(status, buf),
        (arko_import_status::Unreadable, json!({"code": "unreadable"}))
    );
    let bogus = arko_import_bytes {
        ptr: ptr::null(),
        len: 3,
    };
    let (status, buf) = call(&bogus);
    assert_eq!(
        answer(status, buf),
        (arko_import_status::InvalidArgument, json!({"code": "argument"}))
    );
    let huge = arko_import_bytes {
        ptr: ptr::dangling(),
        len: usize::MAX,
    };
    let (status, buf) = call(&huge);
    assert_eq!(
        answer(status, buf),
        (arko_import_status::TooLarge, json!({"code": "tooLarge"}))
    );
}

#[test]
fn the_pointer_field_is_not_read_for_empty_or_oversized_lengths() {
    for (len, want) in [
        (0, arko_import_status::Unreadable),
        (ARKO_IMPORT_MAX_INPUT_BYTES + 1, arko_import_status::TooLarge),
        (usize::MAX, arko_import_status::TooLarge),
    ] {
        let mut file = MaybeUninit::<arko_import_bytes>::uninit();
        unsafe { ptr::addr_of_mut!((*file.as_mut_ptr()).len).write(len) };
        let (status, buf) = call(file.as_ptr());
        assert_eq!(status, want, "len {len}");
        take(buf);
    }
}

#[test]
fn every_shared_vector_reads_the_same_through_the_c_abi() {
    for case in support::netscape_cases() {
        let data = support::netscape_file(&case["file"]);
        let (status, buf) = call(&bytes(&data));
        let output = take(buf);
        match netscape_bookmarks(ProfileFile::Bytes(&data)) {
            Ok(tree) => {
                assert_eq!(status, arko_import_status::Ok, "{}", case["name"]);
                assert_eq!(output, tree.to_json(), "{}", case["name"]);
            }
            Err(failure) => {
                assert_eq!(status, failure.into(), "{}", case["name"]);
                assert_eq!(
                    support::unbounded(&output),
                    json!({"code": failure.code()}),
                    "{}",
                    case["name"]
                );
            }
        }
        let expected = &case["expect"];
        let value = support::unbounded(&output);
        let result = match status {
            arko_import_status::Ok => Ok(value.clone()),
            _ => Err(value["code"].as_str().unwrap()),
        };
        let got = support::outcome(result, expected);
        assert!(support::same(&got, expected), "{}: got {got}", case["name"]);
    }
}
