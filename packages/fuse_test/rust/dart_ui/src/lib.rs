//! The natives of dart:ui for an unmodified Dart VM, so that Flutter tests run
//! without flutter_tester. The test program opens this library and calls
//! `Fuse::Init`; see host.rs.
#![allow(clippy::missing_safety_doc, improper_ctypes_definitions, static_mut_refs, clippy::deref_addrof)]
mod dart;
mod host;
#[cfg(target_os = "linux")]
mod old_linux;
mod paint;
mod picture;
mod platform;
mod shader;
mod text;

// Skia calls it by symbol, which this links into the library.
#[cfg(target_os = "linux")]
extern crate freetype_sys as _;
