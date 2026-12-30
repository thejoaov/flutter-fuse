//! Connects this library to the Dart VM that opened it. The same steps work on
//! Linux, macOS and Windows: the Dart executable exports its public C API, and
//! `Dart_SetFfiNativeResolver` is how Flutter's own engine supplies dart:ui.
use std::ffi::{CStr, c_char, c_void};

#[cfg(unix)]
mod os {
    use super::*;
    pub fn host(name: &CStr) -> *mut c_void {
        unsafe { libc::dlsym(libc::RTLD_DEFAULT, name.as_ptr()) }
    }
    /// A second handle to this library, which stays open until the process ends.
    pub fn own() -> *mut c_void {
        unsafe {
            let mut info: libc::Dl_info = std::mem::zeroed();
            assert!(libc::dladdr(own as *const c_void, &mut info) != 0);
            libc::dlopen(info.dli_fname, libc::RTLD_LAZY | libc::RTLD_NOLOAD)
        }
    }
    pub fn find(library: *mut c_void, name: *const c_char) -> *mut c_void {
        unsafe { libc::dlsym(library, name) }
    }
}
#[cfg(windows)]
mod os {
    use super::*;
    #[link(name = "kernel32")]
    unsafe extern "system" {
        fn GetModuleHandleExW(flags: u32, name: *const c_void, out: *mut *mut c_void) -> i32;
        fn GetProcAddress(module: *mut c_void, name: *const c_char) -> *mut c_void;
    }
    fn module(flags: u32, address: *const c_void) -> *mut c_void {
        let mut out = std::ptr::null_mut();
        assert!(unsafe { GetModuleHandleExW(flags, address, &mut out) } != 0);
        out
    }
    pub fn host(name: &CStr) -> *mut c_void {
        unsafe { GetProcAddress(module(0, std::ptr::null()), name.as_ptr()) }
    }
    pub fn own() -> *mut c_void {
        const FROM_ADDRESS: u32 = 4;
        module(FROM_ADDRESS, own as *const c_void)
    }
    pub fn find(library: *mut c_void, name: *const c_char) -> *mut c_void {
        unsafe { GetProcAddress(library, name) }
    }
}

/// A function of the VM. Without it nothing here can work.
pub fn api(name: &CStr) -> *mut c_void {
    let f = os::host(name);
    if f.is_null() {
        eprintln!("FUSE_UI_ERROR this Dart VM does not export {}", name.to_string_lossy());
        std::process::exit(75);
    }
    f
}

static mut OWN: *mut c_void = std::ptr::null_mut();
/// The VM asks once for each native of dart:ui. Null becomes a Dart error that
/// names the missing function.
pub unsafe extern "C" fn resolve(name: *const c_char, _args: usize) -> *mut c_void {
    unsafe {
        if OWN.is_null() {
            OWN = os::own();
        }
        os::find(OWN, name)
    }
}
