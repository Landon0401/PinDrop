extern crate idevice_ffi as _;
mod ffi_util;
mod pairing;
use std::ffi::{c_char, c_void};
#[no_mangle]
#[allow(clippy::too_many_arguments)]
pub unsafe extern "C" fn si_pairing_run_host(
    bind_addr: *const c_char,
    port: u16,
    name: *const c_char,
    model: *const c_char,
    out_path: *const c_char,
    host_alt_irk_hex: *const c_char,
    host_identifier: *const c_char,
    ready_cb: pairing::ReadyCb,
    pin_cb: pairing::PinCb,
    ctx: *mut c_void,
    cancel: *const pairing::PairCancel,
    out: *mut pairing::PairResult,
) -> i32 {
    pairing::run_host(
        bind_addr,
        port,
        name,
        model,
        out_path,
        host_alt_irk_hex,
        host_identifier,
        ready_cb,
        pin_cb,
        ctx,
        cancel,
        out,
    )
}

#[no_mangle]
pub unsafe extern "C" fn si_pairing_result_free(r: *mut pairing::PairResult) {
    pairing::result_free(r)
}

#[no_mangle]
pub extern "C" fn si_pairing_cancel_new() -> *mut pairing::PairCancel {
    Box::into_raw(Box::default())
}

#[no_mangle]
pub unsafe extern "C" fn si_pairing_cancel(cancel: *const pairing::PairCancel) {
    if let Some(cancel) = cancel.as_ref() {
        cancel.cancel();
    }
}

#[no_mangle]
pub unsafe extern "C" fn si_pairing_cancel_free(cancel: *mut pairing::PairCancel) {
    if !cancel.is_null() {
        drop(Box::from_raw(cancel));
    }
}
