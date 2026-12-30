//! Everything that differs between Linux, macOS and Windows.
use anyhow::{Context, Result, bail};
use std::{
    env,
    path::{Path, PathBuf},
    process::ExitStatus,
};

/// The name package:test gives this system.
pub const NAME: &str = if cfg!(windows) {
    "windows"
} else if cfg!(target_os = "macos") {
    "mac-os"
} else {
    "linux"
};

/// Our dart:ui, next to this program.
pub const LIBRARY: &str = if cfg!(windows) {
    "fuse_ui.dll"
} else if cfg!(target_os = "macos") {
    "libfuse_ui.dylib"
} else {
    "libfuse_ui.so"
};

pub fn sdk() -> Result<PathBuf> {
    Ok(PathBuf::from(env::var("SDK")?))
}
/// A program of the Dart SDK that Flutter ships.
pub fn dart(sdk: &Path, name: &str) -> PathBuf {
    sdk.join("bin/cache/dart-sdk/bin")
        .join(format!("{name}{}", env::consts::EXE_SUFFIX))
}
/// Where Flutter keeps the host engine. Macs have one folder for both CPUs.
pub fn engine(sdk: &Path) -> Result<PathBuf> {
    let names: &[&str] = match (env::consts::OS, env::consts::ARCH) {
        ("macos", _) => &["darwin-x64"],
        ("windows", "aarch64") => &["windows-arm64", "windows-x64"],
        ("windows", _) => &["windows-x64"],
        (_, "aarch64") => &["linux-arm64"],
        _ => &["linux-x64"],
    };
    names
        .iter()
        .map(|n| sdk.join("bin/cache/artifacts/engine").join(n))
        .find(|p| p.is_dir())
        .with_context(|| format!("no host engine in {}: run flutter precache", sdk.display()))
}
pub fn tester(sdk: &Path) -> Result<PathBuf> {
    Ok(engine(sdk)?.join(format!("flutter_tester{}", env::consts::EXE_SUFFIX)))
}

/// Windows without Visual C++ lacks msvcp140.dll and vcruntime140*.dll, which Skia
/// needs. They are shipped in the folder of the library, and found through PATH.
pub fn beside(cmd: &mut std::process::Command, library: &Path) -> Result<()> {
    if cfg!(windows) {
        let folder = library.parent().context("library folder")?.to_owned();
        let path = env::var_os("PATH").unwrap_or_default();
        cmd.env(
            "PATH",
            env::join_paths([folder].into_iter().chain(env::split_paths(&path)))?,
        );
    }
    Ok(())
}

/// Like `canonicalize`, but without the `\\?\` prefix that Dart does not accept.
pub fn canonical(path: &Path) -> Result<PathBuf> {
    let path = path.canonicalize()?;
    let text = path.to_str().context("path is not UTF-8")?;
    Ok(match text.strip_prefix(r"\\?\") {
        Some(rest) if !rest.starts_with("UNC") => rest.into(),
        _ => path,
    })
}
/// `/a/b` and `C:\a\b` as file URIs, with the escapes that Dart uses.
pub fn uri(path: &str) -> Result<String> {
    // They would end a string or a line of a generated program.
    if path.contains(['\'', '\n', '\r']) {
        bail!("unsupported path {path}");
    }
    let path = if cfg!(windows) {
        path.replace('\\', "/")
    } else {
        path.into()
    };
    let mut out = String::from(if path.starts_with('/') {
        "file://"
    } else {
        "file:///"
    });
    for byte in path.bytes() {
        match byte {
            b'a'..=b'z' | b'A'..=b'Z' | b'0'..=b'9' => out.push(byte as char),
            _ if b"/:-._~!&()*+,;=@".contains(&byte) => out.push(byte as char),
            b'$' => out += "%24", // Dart leaves it alone, but not in a string.
            _ => out += &format!("%{byte:02X}"),
        }
    }
    Ok(out)
}
pub fn path_of(uri: &str) -> Result<PathBuf> {
    let path = uri.strip_prefix("file://").context("not a file URI")?;
    if !path.starts_with('/') {
        bail!("unsupported file URI {uri}");
    }
    let mut out = vec![];
    let mut rest = path.trim_end_matches('/').as_bytes();
    while let [byte, tail @ ..] = rest {
        rest = tail;
        if *byte != b'%' {
            out.push(*byte);
            continue;
        }
        let code = tail.get(..2).and_then(|c| std::str::from_utf8(c).ok());
        let code = code.and_then(|c| u8::from_str_radix(c, 16).ok());
        out.push(code.with_context(|| format!("unsupported file URI {uri}"))?);
        rest = &tail[2..];
    }
    let path = String::from_utf8(out)?;
    Ok(if cfg!(windows) { &path[1..] } else { &path }.into())
}

/// Optimized code may use every instruction this CPU offers.
pub fn cpu_features() -> String {
    #[allow(unused_mut)]
    let mut out = env::consts::ARCH.to_owned();
    #[cfg(target_arch = "x86_64")]
    macro_rules! detect {
        ($($f:tt)*) => { $(if std::is_x86_feature_detected!($f) { out += concat!(" ", $f); })* };
    }
    #[cfg(target_arch = "x86_64")]
    detect!("sse4.1" "sse4.2" "popcnt" "lzcnt" "bmi1" "bmi2" "avx" "avx2" "fma" "avx512f");
    out
}

/// Whether a process ended well, or only because `Child::kill` stopped it.
pub fn stopped(status: ExitStatus) -> bool {
    #[cfg(unix)]
    {
        use std::os::unix::process::ExitStatusExt;
        status.success() || status.signal() == Some(9)
    }
    // TerminateProcess is called with 1. A crash has a code above 0xC0000000.
    #[cfg(not(unix))]
    {
        matches!(status.code(), Some(0 | 1))
    }
}

/// On Windows `flutter` is a batch file, and Dart is a child of it.
pub fn kill_tree(process: &mut std::process::Child) {
    if cfg!(windows) {
        let _ = std::process::Command::new("taskkill")
            .args(["/T", "/F", "/PID", &process.id().to_string()])
            .output();
    }
    let _ = process.kill();
    let _ = process.wait();
}

/// For a process that outlives this one: Ctrl-C does not reach it, and it holds nothing
/// that whoever reads our output waits for.
pub fn detach(cmd: &mut std::process::Command) {
    #[cfg(unix)]
    std::os::unix::process::CommandExt::process_group(cmd, 0);
    #[cfg(windows)]
    {
        use std::{ffi::c_void, io, os::windows::io::AsRawHandle};
        #[link(name = "kernel32")]
        unsafe extern "system" {
            fn SetHandleInformation(handle: *mut c_void, mask: u32, flags: u32) -> i32;
        }
        const INHERIT: u32 = 1;
        for handle in [io::stdout().as_raw_handle(), io::stderr().as_raw_handle()] {
            unsafe { SetHandleInformation(handle, INHERIT, 0) };
        }
        const NO_WINDOW: u32 = 0x0800_0000;
        const NEW_GROUP: u32 = 0x0200;
        std::os::windows::process::CommandExt::creation_flags(cmd, NO_WINDOW | NEW_GROUP);
    }
}
/// An empty file that other users of this machine cannot read.
pub fn private(path: &Path) -> std::io::Result<std::fs::File> {
    let mut options = std::fs::File::options();
    options.write(true).create(true).truncate(true);
    #[cfg(unix)]
    std::os::unix::fs::OpenOptionsExt::mode(&mut options, 0o600);
    options.open(path)
}

/// CPU time a process has used, in milliseconds. `None` after it ended.
#[cfg(target_os = "linux")]
pub fn cpu(pid: u32) -> Option<u64> {
    let stat = std::fs::read_to_string(format!("/proc/{pid}/stat")).ok()?;
    let fields: Vec<_> = stat.rsplit_once(')')?.1.split_whitespace().collect();
    // Linux reports ticks of 10 ms to every program.
    Some(10 * (fields.get(11)?.parse::<u64>().ok()? + fields.get(12)?.parse::<u64>().ok()?))
}
#[cfg(target_os = "macos")]
pub fn cpu(pid: u32) -> Option<u64> {
    #[repr(C)]
    struct Timebase(u32, u32);
    unsafe extern "C" {
        fn mach_timebase_info(info: *mut Timebase) -> i32;
    }
    unsafe {
        let mut info: libc::rusage_info_v0 = std::mem::zeroed();
        let out = (&raw mut info).cast();
        if libc::proc_pid_rusage(pid as i32, libc::RUSAGE_INFO_V0, out) != 0 {
            return None;
        }
        let mut base = Timebase(1, 1);
        mach_timebase_info(&mut base);
        let ticks = info.ri_user_time + info.ri_system_time;
        Some(ticks * base.0 as u64 / base.1 as u64 / 1_000_000)
    }
}
#[cfg(windows)]
pub fn cpu(pid: u32) -> Option<u64> {
    use std::ffi::c_void;
    #[link(name = "kernel32")]
    unsafe extern "system" {
        fn OpenProcess(access: u32, inherit: i32, pid: u32) -> *mut c_void;
        fn GetProcessTimes(
            process: *mut c_void,
            created: *mut u64,
            ended: *mut u64,
            kernel: *mut u64,
            user: *mut u64,
        ) -> i32;
        fn CloseHandle(handle: *mut c_void) -> i32;
    }
    const QUERY_LIMITED: u32 = 0x1000;
    let mut t = [0u64; 4]; // FILETIME: units of 100 ns
    unsafe {
        let process = OpenProcess(QUERY_LIMITED, 0, pid);
        if process.is_null() {
            return None;
        }
        let [created, ended, kernel, user] = &mut t;
        let ok = GetProcessTimes(process, created, ended, kernel, user);
        CloseHandle(process);
        (ok != 0 && *ended == 0).then_some((*kernel + *user) / 10_000)
    }
}

#[cfg(all(test, unix))]
pub type Pipe = std::os::unix::net::UnixStream;
#[cfg(all(test, not(unix)))]
pub type Pipe = std::net::TcpStream;
pub fn link(from: &Path, to: &Path) -> Result<()> {
    #[cfg(unix)]
    std::os::unix::fs::symlink(from, to)?;
    #[cfg(not(unix))]
    std::fs::hard_link(from, to)?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn uris_round_trip() {
        let path = if cfg!(windows) {
            r"C:\a\b_test.dart"
        } else {
            "/a/b_test.dart"
        };
        let text = uri(path).unwrap();
        assert!(text.starts_with("file:///"));
        assert_eq!(path_of(&text).unwrap(), PathBuf::from(path));
        assert_eq!(uri("/João S/$a").unwrap(), "file:///Jo%C3%A3o%20S/%24a");
        assert!(
            path_of("file:///Jo%C3%A3o%20S/a/")
                .unwrap()
                .ends_with("João S/a")
        );
        assert!(uri("/it's").is_err() && path_of("file:///a%2").is_err());
        assert!(path_of("package:a/b.dart").is_err());
    }
    #[test]
    fn cpu_time_grows_only_with_work_and_ends_with_the_process() {
        let me = std::process::id();
        let before = cpu(me).unwrap();
        let start = std::time::Instant::now();
        let mut x = 0u64;
        while start.elapsed().as_millis() < 300 {
            x = std::hint::black_box(x.wrapping_mul(31) + 1);
        }
        let used = cpu(me).unwrap() - before;
        // Other tests of this process may add to it; a wrong unit would not fit.
        assert!((100..20_000).contains(&used), "{used} ms");
        let program = env::current_exe().unwrap();
        let mut child = std::process::Command::new(program)
            .arg("--list")
            .stdout(std::process::Stdio::null())
            .spawn()
            .unwrap();
        child.wait().unwrap();
        let pid = child.id();
        drop(child);
        assert_eq!(cpu(pid), None);
    }
}
