//! The part of the public Dart C API (dart_api.h) used here.
use std::{
    collections::VecDeque,
    ffi::{CStr, c_char, c_void},
    ptr, slice,
};

pub type H = *mut c_void;

/// Declares functions of the VM, looked up in the running executable instead of
/// linked, because its file name and linking rules differ between systems.
macro_rules! api {
    ($($v:vis fn $name:ident($($a:ident: $t:ty),*) $(-> $r:ty)?;)*) => {
        #[allow(non_snake_case)]
        struct Api { $($name: unsafe extern "C" fn($($t),*) $(-> $r)?),* }
        impl Api {
            fn load() -> Self {
                unsafe { Self { $($name: std::mem::transmute::<*mut c_void, unsafe extern "C" fn($($t),*) $(-> $r)?>(
                    crate::host::api(CStr::from_bytes_with_nul_unchecked(concat!(stringify!($name), "\0").as_bytes()))
                )),* } }
            }
        }
        $(#[allow(non_snake_case)]
        #[inline]
        $v unsafe fn $name($($a: $t),*) $(-> $r)? {
            unsafe { ((*&raw const API).as_ref().unwrap_unchecked().$name)($($a),*) }
        })*
    };
}
static mut API: Option<Api> = None;
api! {
    pub fn Dart_Null() -> H;
    pub fn Dart_TypeVoid() -> H;
    pub fn Dart_IsNull(h: H) -> bool;
    fn Dart_IsError(h: H) -> bool;
    fn Dart_GetError(h: H) -> *const c_char;
    fn Dart_NewStringFromUTF8(s: *const u8, n: isize) -> H;
    fn Dart_StringToUTF8(s: H, out: *mut *mut u8, n: *mut isize) -> H;
    fn Dart_StringLength(s: H, n: *mut isize) -> H;
    fn Dart_StringToUTF16(s: H, out: *mut u16, n: *mut isize) -> H;
    pub fn Dart_NewDouble(v: f64) -> H;
    pub fn Dart_NewInteger(v: i64) -> H;
    pub fn Dart_NewBoolean(v: bool) -> H;
    fn Dart_IntegerToInt64(h: H, v: *mut i64) -> H;
    fn Dart_ListLength(h: H, n: *mut isize) -> H;
    fn Dart_ListGetAt(h: H, i: isize) -> H;
    fn Dart_ListSetAt(h: H, i: isize, v: H) -> H;
    fn Dart_NewList(n: isize) -> H;
    fn Dart_NewListOfTypeFilled(t: H, fill: H, n: isize) -> H;
    fn Dart_NewMap(kt: H, k: H, vt: H, v: H) -> H;
    fn Dart_TypeString() -> H;
    fn Dart_TypeObject() -> H;
    fn Dart_NewTypedData(kind: i32, n: isize) -> H;
    fn Dart_NewExternalTypedData(kind: i32, data: *mut c_void, n: isize) -> H;
    fn Dart_TypedDataAcquireData(h: H, k: *mut i32, d: *mut *mut c_void, n: *mut isize) -> H;
    fn Dart_TypedDataReleaseData(h: H) -> H;
    fn Dart_SetNativeInstanceField(h: H, i: i32, v: isize) -> H;
    fn Dart_GetNativeInstanceField(h: H, i: i32, v: *mut isize) -> H;
    fn Dart_LookupLibrary(url: H) -> H;
    fn Dart_LoadLibraryFromKernel(data: *const u8, n: isize) -> H;
    fn Dart_FinalizeLoading(complete_futures: bool) -> H;
    fn Dart_GetNonNullableType(lib: H, name: H, n: isize, args: *mut H) -> H;
    fn Dart_New(t: H, ctor: H, n: i32, args: *mut H) -> H;
    fn Dart_Invoke(target: H, name: H, n: i32, args: *mut H) -> H;
    fn Dart_InvokeClosure(f: H, n: i32, args: *mut H) -> H;
    pub fn Dart_IsClosure(h: H) -> bool;
    fn Dart_SetField(o: H, name: H, v: H) -> H;
    fn Dart_NewPersistentHandle(h: H) -> H;
    pub fn Dart_HandleFromPersistent(h: H) -> H;
    fn Dart_DeletePersistentHandle(h: H);
    fn Dart_PostInteger(port: i64, v: i64) -> bool;
    pub fn Dart_SetPerformanceMode(mode: i32) -> i32;
    fn Dart_SetFfiNativeResolver(lib: H, f: unsafe extern "C" fn(*const c_char, usize) -> *mut c_void) -> H;
}
/// Must run before anything else here: finds the VM and becomes dart:ui.
pub fn connect() {
    unsafe {
        API = Some(Api::load());
        check(Dart_SetFfiNativeResolver(ui(), crate::host::resolve));
    }
}

// Dart_TypedData_Type
pub const UINT8: i32 = 2;
pub const INT64: i32 = 8;
pub const FLOAT32: i32 = 10;
pub const FLOAT64: i32 = 11;

pub fn null() -> H {
    unsafe { Dart_Null() }
}
/// Stops on an embedding error. A silent one would look like a passing test.
pub fn check(h: H) -> H {
    unsafe {
        if Dart_IsError(h) {
            let s = CStr::from_ptr(Dart_GetError(h));
            eprintln!("FUSE_UI_ERROR {}", s.to_string_lossy());
            std::process::exit(75);
        }
    }
    h
}
pub fn str(s: &str) -> H {
    unsafe { Dart_NewStringFromUTF8(s.as_ptr(), s.len() as isize) }
}
pub fn string(h: H) -> String {
    let (mut p, mut n) = (ptr::null_mut(), 0);
    unsafe {
        check(Dart_StringToUTF8(h, &mut p, &mut n));
        String::from_utf8_lossy(slice::from_raw_parts(p, n as usize)).into_owned()
    }
}
/// `None` when the string is not well-formed UTF-16.
pub fn utf16(h: H) -> Option<String> {
    let mut n = 0;
    unsafe {
        check(Dart_StringLength(h, &mut n));
        let mut v = vec![0u16; n as usize];
        check(Dart_StringToUTF16(h, v.as_mut_ptr(), &mut n));
        String::from_utf16(&v).ok()
    }
}
pub fn int(h: H) -> i64 {
    let mut v = 0;
    unsafe { check(Dart_IntegerToInt64(h, &mut v)) };
    v
}
pub fn items(h: H) -> Vec<H> {
    unsafe {
        if Dart_IsNull(h) {
            return vec![];
        }
        let mut n = 0;
        check(Dart_ListLength(h, &mut n));
        (0..n).map(|i| check(Dart_ListGetAt(h, i))).collect()
    }
}
/// Copies typed data, reading it as `T` whatever its Dart element type is.
pub fn data<T: Copy>(h: H) -> Option<Vec<T>> {
    unsafe {
        if Dart_IsNull(h) {
            return None;
        }
        let (mut kind, mut p, mut n) = (0, ptr::null_mut(), 0);
        check(Dart_TypedDataAcquireData(h, &mut kind, &mut p, &mut n));
        let width = match kind {
            0..=3 => 1,
            4 | 5 => 2,
            6 | 7 | 10 => 4,
            8 | 9 | 11 => 8,
            _ => 16,
        };
        let count = n as usize * width / size_of::<T>();
        let mut v = Vec::<T>::with_capacity(count);
        ptr::copy_nonoverlapping(p.cast::<T>(), v.as_mut_ptr(), count);
        v.set_len(count);
        check(Dart_TypedDataReleaseData(h));
        Some(v)
    }
}
pub fn typed<T: Copy>(kind: i32, v: &[T]) -> H {
    unsafe {
        let h = check(Dart_NewTypedData(kind, v.len() as isize));
        fill(h, v);
        h
    }
}
/// Fills a typed list the caller allocated.
pub fn fill<T: Copy>(h: H, v: &[T]) {
    unsafe {
        let (mut k, mut p, mut n) = (0, ptr::null_mut(), 0);
        check(Dart_TypedDataAcquireData(h, &mut k, &mut p, &mut n));
        ptr::copy_nonoverlapping(v.as_ptr(), p.cast::<T>(), v.len().min(n as usize));
        check(Dart_TypedDataReleaseData(h));
    }
}
/// A Dart view over memory that must outlive the isolate.
pub fn shared_floats(v: &'static mut [f32]) -> H {
    unsafe { check(Dart_NewExternalTypedData(FLOAT32, v.as_mut_ptr().cast(), v.len() as isize)) }
}
pub fn strings(v: &[&str]) -> H {
    unsafe {
        let h = check(Dart_NewListOfTypeFilled(Dart_TypeString(), str(""), v.len() as isize));
        for (i, s) in v.iter().enumerate() {
            check(Dart_ListSetAt(h, i as isize, str(s)));
        }
        h
    }
}
pub fn list(v: &[H]) -> H {
    unsafe {
        let h = check(Dart_NewList(v.len() as isize));
        for (i, x) in v.iter().enumerate() {
            check(Dart_ListSetAt(h, i as isize, *x));
        }
        h
    }
}
pub fn map(entries: &[(&str, H)]) -> H {
    let keys: Vec<H> = entries.iter().map(|e| str(e.0)).collect();
    let values: Vec<H> = entries.iter().map(|e| e.1).collect();
    unsafe {
        check(Dart_NewMap(Dart_TypeString(), list(&keys), Dart_TypeObject(), list(&values)))
    }
}

pub fn call(f: H, args: &[H]) -> H {
    let mut args = args.to_vec();
    unsafe { Dart_InvokeClosure(f, args.len() as i32, args.as_mut_ptr()) }
}
/// Adds libraries to the running program and returns the value of `name` in the last one.
#[unsafe(export_name = "Fuse::Load")]
extern "C" fn load(path: H, name: H) -> H {
    let kernel = std::fs::read(string(path)).expect("kernel of the project").leak();
    unsafe {
        let library = check(Dart_LoadLibraryFromKernel(kernel.as_ptr(), kernel.len() as isize));
        check(Dart_FinalizeLoading(false));
        check(Dart_Invoke(library, name, 0, ptr::null_mut()))
    }
}
pub fn ui() -> H {
    unsafe { check(Dart_LookupLibrary(str("dart:ui"))) }
}
pub fn invoke(name: &str, args: &[H]) -> H {
    let mut args = args.to_vec();
    unsafe { check(Dart_Invoke(ui(), str(name), args.len() as i32, args.as_mut_ptr())) }
}
/// Like `invoke`, for a function that takes other arguments in some releases.
pub fn responds(name: &str, args: &[H]) -> bool {
    let mut args = args.to_vec();
    unsafe { !Dart_IsError(Dart_Invoke(ui(), str(name), args.len() as i32, args.as_mut_ptr())) }
}
/// Sets a field that some releases do not have.
pub fn has_field(o: H, name: &str, v: H) -> bool {
    unsafe { !Dart_IsError(Dart_SetField(o, str(name), v)) }
}
pub fn set_field(o: H, name: &str, v: H) {
    unsafe { check(Dart_SetField(o, str(name), v)) };
}

// Peers. A test process is short and single-purpose, so peers live until it
// exits; `dispose` frees the heavy content.
pub fn attach<T>(wrapper: H, peer: T) -> *mut T {
    let p = Box::into_raw(Box::new(peer));
    unsafe { check(Dart_SetNativeInstanceField(wrapper, 0, p as isize)) };
    p
}
pub fn peer<'a, T>(wrapper: H) -> Option<&'a mut T> {
    let mut v = 0;
    unsafe {
        if Dart_IsNull(wrapper) {
            return None;
        }
        check(Dart_GetNativeInstanceField(wrapper, 0, &mut v));
        (v as *mut T).as_mut()
    }
}
/// Creates a `dart:ui` native wrapper with its private constructor.
pub fn wrap<T>(class: &str, value: T) -> H {
    unsafe {
        let t = check(Dart_GetNonNullableType(ui(), str(class), 0, ptr::null_mut()));
        let h = check(Dart_New(t, str("_"), 0, ptr::null_mut()));
        attach(h, value);
        h
    }
}

pub fn persist(h: H) -> H {
    unsafe { check(Dart_NewPersistentHandle(h)) }
}
/// A Dart callback kept across event-loop turns.
pub struct Kept(H);
impl Kept {
    pub fn new(h: H) -> Self {
        Self(unsafe { check(Dart_NewPersistentHandle(h)) })
    }
    pub fn take(self) -> H {
        let h = unsafe { Dart_HandleFromPersistent(self.0) };
        unsafe { Dart_DeletePersistentHandle(self.0) };
        h
    }
    pub fn call(self, args: &[H]) -> H {
        call(self.take(), args)
    }
}

// Flutter completes async work in a later UI task. Doing it inside the native
// call would change what tests using fake time observe.
type Task = Box<dyn FnOnce() -> H>;
static mut PORT: i64 = 0;
static mut TASKS: VecDeque<Task> = VecDeque::new();

pub fn post(task: impl FnOnce() -> H + 'static) {
    unsafe {
        (*&raw mut TASKS).push_back(Box::new(task));
        if !Dart_PostInteger(PORT, 0) {
            eprintln!("FUSE_UI_ERROR task posted before Fuse::Init");
            std::process::exit(75);
        }
    }
}
pub fn set_port(port: i64) {
    unsafe { PORT = port }
}
#[unsafe(export_name = "Fuse::Run")]
extern "C" fn run() -> H {
    match unsafe { (*&raw mut TASKS).pop_front() } {
        Some(task) => task(),
        None => null(),
    }
}
