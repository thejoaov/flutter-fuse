//! Two symbols the prebuilt Skia expects and Debian 11 (glibc 2.31, GCC 10) does
//! not have. Defined here, they serve only this library.

/// glibc 2.32. Zero means that there may be other threads, which is always safe.
#[unsafe(no_mangle)]
static __libc_single_threaded: u8 = 0;

/// `std::__throw_bad_array_new_length()` of GCC 11: a size that is out of range.
#[unsafe(no_mangle)]
extern "C" fn _ZSt28__throw_bad_array_new_lengthv() -> ! {
    std::process::abort()
}
