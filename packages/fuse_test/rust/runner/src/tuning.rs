//! Options that only make the Dart VM faster. Which ones exist, and with which
//! values, changes between releases: `--marker_tasks=0` aborts before Dart 3.14.
//! Try them on a small program instead of assuming a version.
use super::*;
use std::{collections::HashMap, sync::OnceLock};

static ACCEPTED: OnceLock<HashMap<&str, String>> = OnceLock::new();
const NAMES: [&str; 2] = ["FUSE_DART_FLAGS", "FUSE_TRAIN_FLAGS"];

/// The options in this environment variable that this VM accepts.
pub fn flags(name: &str) -> Option<String> {
    let known = ACCEPTED.get().and_then(|all| all.get(name));
    known.cloned().or_else(|| env::var(name).ok())
}

/// Writing an image collects the whole heap, and starting from it reads the options again.
fn works(vm: &Path, flags: &[String], dir: &Path) -> bool {
    let (program, image) = (dir.join("probe.dart"), dir.join("image"));
    let _ = fs::remove_file(&image);
    let run = |extra: &[String], what: &Path| {
        let out = Command::new(vm).args(flags).args(extra).arg(what).output();
        out.is_ok_and(|o| o.status.success() && o.stdout.starts_with(b"400000"))
    };
    let save = [
        "--snapshot-kind=app-jit".into(),
        format!("--snapshot={}", image.display()),
    ];
    run(&save, &program) && run(&[], &image)
}

fn choose(wanted: &str, mut works: impl FnMut(&[String]) -> bool) -> String {
    let all: Vec<String> = wanted.split_whitespace().map(String::from).collect();
    if works(&all) {
        return all.join(" ");
    }
    // Where zero helpers are not allowed, one is the closest. Try that first alone.
    for (i, flag) in all.iter().enumerate() {
        if let Some(name) = flag.strip_suffix("=0") {
            let mut changed = all.clone();
            changed[i] = format!("{name}=1");
            if works(&changed) {
                return changed.join(" ");
            }
        }
    }
    let mut kept = vec![];
    for flag in all {
        let one = flag.strip_suffix("=0").map(|f| format!("{f}=1"));
        for candidate in [Some(flag), one].into_iter().flatten() {
            kept.push(candidate);
            if works(&kept) {
                break;
            }
            kept.pop();
        }
    }
    kept.join(" ")
}

/// Asks once for each VM and set of options, and remembers the answer.
pub fn check(sdk: &Path, lab: &Path) -> Result<()> {
    if env::var_os("FUSE_UI_LIB").is_none() {
        return Ok(());
    }
    let vm = system::dart(sdk, "dartvm");
    let identity = blake3::hash(&fs::read(&vm)?);
    let cache = env::var_os("FUSE_DILL_CACHE").map(|p| PathBuf::from(p).join("vm-flags"));
    let one = |name| -> Result<(&str, String)> {
        let wanted = env::var(name).unwrap_or_default();
        let key =
            blake3::hash(format!("{identity}{wanted}{}", include_str!("tuning.rs")).as_bytes());
        let saved = cache.as_ref().map(|dir| dir.join(key.to_string()));
        if let Some(text) = saved.as_ref().and_then(|p| fs::read_to_string(p).ok()) {
            return Ok((name, text));
        }
        let dir = lab.join(name);
        fs::create_dir(&dir)?;
        fs::write(
            dir.join("probe.dart"),
            "void main() {\n  final keep = [for (var i = 0; i < 400000; i++) List.filled(10, i)];\n  print(keep.length);\n}\n",
        )?;
        let accepted = choose(&wanted, |flags| works(&vm, flags, &dir));
        if accepted != wanted {
            note!("VMFLAGS {name}: this Dart VM accepts only {accepted}");
        }
        if let (Some(path), Some(parent)) = (saved, &cache) {
            fs::create_dir_all(parent)?;
            // Renamed into place: another run may read it at any moment.
            let part = dir.join("accepted");
            fs::write(&part, &accepted)?;
            if fs::rename(&part, &path).is_err() {
                fs::copy(&part, &path)?;
            }
        }
        Ok((name, accepted))
    };
    let all = thread::scope(|scope| {
        let one = &one;
        let tasks = NAMES.map(|name| scope.spawn(move || one(name)));
        tasks
            .into_iter()
            .map(|t| t.join().unwrap())
            .collect::<Result<HashMap<_, _>>>()
    })?;
    ensure!(ACCEPTED.set(all).is_ok(), "one VM per process");
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn keeps_what_works_together() {
        let bad = |refused: &'static [&str]| {
            move |flags: &[String]| !flags.iter().any(|f| refused.contains(&f.as_str()))
        };
        assert_eq!(choose("--a=0  --b", bad(&[])), "--a=0 --b");
        assert_eq!(
            choose("--a=0 --b --c=0", bad(&["--a=0"])),
            "--a=1 --b --c=0"
        );
        assert_eq!(
            choose("--a=0 --b --c=0", bad(&["--a=0", "--c=0"])),
            "--a=1 --b --c=1"
        );
        assert_eq!(choose("--a=0 --b", bad(&["--a=0", "--a=1", "--b"])), "");
    }
}
