//! Asks the public command `flutter test` what this Flutter does for this project.
//!
//! It builds the test assets, then starts the compiler. `--frontend-server-starter-path`
//! puts capture.dart in place of the compiler, which records the exact options and
//! reports a failed compilation. No test is compiled or run, and nothing here knows
//! the version of Flutter.
use super::*;

pub struct Official {
    process: Child,
    log: PathBuf,
}

#[derive(Clone, PartialEq)]
pub struct Options {
    /// Compiler options, without those that name inputs and outputs.
    pub flags: Vec<String>,
    pub sdk_root: PathBuf,
    pub packages: PathBuf,
}
/// The last answer: the flags, and what Flutter read and wrote for it.
type Last = (Vec<String>, String, String);
fn last() -> Option<PathBuf> {
    env::var_os("FUSE_DILL_CACHE").map(|p| PathBuf::from(p).join("flutter.json"))
}
fn saved() -> Option<Last> {
    serde_json::from_slice(&fs::read(last()?).ok()?).ok()
}

/// Path, size and time of every file below a folder that this accepts.
fn listing(dir: &Path, wanted: &dyn Fn(&Path) -> bool, out: &mut Vec<String>) -> Result<()> {
    for item in fs::read_dir(dir).with_context(|| format!("list {}", dir.display()))? {
        let path = item?.path();
        if !wanted(&path) {
            continue;
        }
        // Follows links. One that leads nowhere has nothing to say.
        let Ok(data) = fs::metadata(&path) else {
            continue;
        };
        if data.is_dir() {
            listing(&path, wanted, out)?;
        } else {
            let time = data.modified()?.duration_since(std::time::UNIX_EPOCH)?;
            out.push(format!("{} {} {time:?}", path.display(), data.len()));
        }
    }
    Ok(())
}
fn digest(mut files: Vec<String>) -> String {
    files.sort();
    blake3::hash(files.join("\n").as_bytes()).to_string()
}
/// What shapes the assets, generated sources and native code of the tests: every file of
/// the packages that can change, except Dart code that only the compiler reads.
fn read(app: &Path, sdk: &Path, packages: &Path) -> Result<String> {
    let mut out = vec![app.display().to_string(), sdk.display().to_string()];
    for file in [
        packages,
        &sdk.join("bin/cache/flutter.version.json"),
        // `flutter pub get` writes the packages that `dart test` and plugins need here.
        &app.join(".flutter-plugins-dependencies"),
    ] {
        out.push(fs::read(file).map_or(String::new(), |b| blake3::hash(&b).to_string()));
    }
    let roots = Project::roots(packages)?;
    for root in &roots {
        let hooks = root.join("hook").is_dir();
        let mut code = vec![root.join("lib"), root.join("test")];
        code.extend(
            config::OWN
                .get()
                .into_iter()
                .flat_map(|own| own.paths.clone()),
        );
        listing(
            root,
            &|path| {
                let name = path.file_name().unwrap_or_default().to_string_lossy();
                let generated = name == "build" && path.with_file_name("pubspec.yaml").exists();
                // The root of a workspace holds its members.
                let other = roots.iter().any(|r| r == path);
                let source = !hooks
                    && name.ends_with(".dart")
                    && code.iter().any(|dir| path.starts_with(dir));
                !(name.starts_with('.') || generated || other || source)
            },
            &mut out,
        )?;
    }
    Ok(digest(out))
}
fn wrote(app: &Path) -> Result<String> {
    let mut out = vec![];
    listing(&app.join("build/unit_test_assets"), &|_| true, &mut out)?;
    Ok(digest(out))
}
/// Whether Flutter would only repeat its last answer, and leave the assets as they are.
pub fn unchanged(app: &Path, sdk: &Path, options: &Options) -> bool {
    let same = |(flags, old, assets): Last| -> Result<bool> {
        Ok(flags == options.flags
            && old == read(app, sdk, &options.packages)?
            && assets == wrote(app)?)
    };
    saved().is_some_and(|last| same(last).unwrap_or(false))
}

/// What the answer will probably be, so that compiling can start before it.
/// A wrong guess, for example on a new Flutter, only costs time.
pub fn guess(app: &Path, sdk: &Path) -> Result<Options> {
    let packages = packages(app)?;
    let flags = match saved() {
        Some((flags, ..)) => flags,
        None => first_guess(app, sdk)?,
    };
    Ok(Options {
        flags,
        sdk_root: sdk.join("bin/cache/artifacts/engine/common/flutter_patched_sdk"),
        packages,
    })
}
/// The Flutter that this package is resolved for. Resolves it first where
/// `flutter test` would.
pub fn resolved_sdk(app: &Path) -> Result<PathBuf> {
    let time = |path: &Path| path.metadata().and_then(|m| m.modified()).ok();
    let fresh = packages(app).is_ok_and(|config| time(&config) >= time(&app.join("pubspec.yaml")));
    if !fresh {
        let status = Command::new(PROGRAM)
            .args(["pub", "get"])
            .current_dir(app)
            .status()
            .context("flutter pub get")?;
        ensure!(status.success(), "flutter pub get: {status}");
    }
    let config: Value = serde_json::from_slice(&fs::read(packages(app)?)?)?;
    let entries = config["packages"].as_array().context("packages")?;
    let flutter = entries.iter().find(|e| e["name"] == "flutter");
    let root = flutter.and_then(|e| e["rootUri"].as_str());
    let root = system::path_of(root.context("this package does not use Flutter")?)?;
    // SDK/packages/flutter
    let sdk = root.ancestors().nth(2).context("Flutter SDK")?;
    Ok(sdk.to_owned())
}
const PROGRAM: &str = if cfg!(windows) {
    "flutter.bat"
} else {
    "flutter"
};
fn packages(app: &Path) -> Result<PathBuf> {
    app.ancestors()
        .map(|dir| dir.join(".dart_tool").join("package_config.json"))
        .find(|file| file.is_file())
        .context("no package configuration")
}
fn first_guess(app: &Path, sdk: &Path) -> Result<Vec<String>> {
    let sdk_info: Value =
        serde_json::from_slice(&fs::read(sdk.join("bin/cache/flutter.version.json"))?)?;
    let pubspec = fs::read_to_string(app.join("pubspec.yaml"))?;
    let version = pubspec.lines().find_map(|l| l.strip_prefix("version:"));
    let (name, number) = match version.map(|v| v.trim().split_once('+').unwrap_or((v.trim(), ""))) {
        Some((name, number)) => (name, number),
        None => ("", ""),
    };
    let info = |key: &str| sdk_info[key].as_str().unwrap_or_default();
    let short = |key: &str| info(key).get(..10).unwrap_or_default();
    let defines = [
        ("BUILD_NAME", name),
        ("BUILD_NUMBER", number),
        ("VERSION", info("frameworkVersion")),
        ("CHANNEL", info("channel")),
        ("GIT_URL", info("repositoryUrl")),
        ("FRAMEWORK_REVISION", short("frameworkRevision")),
        ("ENGINE_REVISION", short("engineRevision")),
        ("DART_VERSION", info("dartSdkVersion")),
    ];
    let tool = fs::read_to_string(sdk.join("packages/flutter_tools/lib/src/compile.dart"))?;
    let track = ["--track-creation-locations", "--track-widget-creation"]
        .into_iter()
        .find(|flag| tool.contains(flag));
    let mut flags = vec![
        "--target=flutter".to_owned(),
        "--experimental-emit-debug-metadata".into(),
    ];
    flags.extend(
        defines
            .iter()
            .filter(|(_, value)| !value.is_empty())
            .map(|(name, value)| format!("-DFLUTTER_{name}={value}")),
    );
    flags.extend(
        [
            "-Ddart.vm.profile=false",
            "-Ddart.vm.product=false",
            "--enable-asserts",
        ]
        .into_iter()
        .chain(track)
        .map(String::from),
    );
    Ok(flags)
}

/// Options of the incremental session of Flutter. This runner has its own.
const VALUES: &[&str] = &["--output-dill", "--initialize-from-dill"];
const SESSION: &[&str] = &[
    "--incremental",
    "--no-print-incremental-dependencies",
    "--enable-experiment=alternative-invalidation-strategy",
    "--verbosity=error",
];

fn split(args: Vec<String>) -> Result<Options> {
    let (mut flags, mut sdk_root, mut packages) = (vec![], None, None);
    let mut args = args.into_iter();
    while let Some(arg) = args.next() {
        let mut value = || args.next().with_context(|| format!("no value for {arg}"));
        if arg == "--sdk-root" {
            sdk_root = Some(value()?.into());
        } else if arg == "--packages" {
            packages = Some(value()?.into());
        } else if VALUES.contains(&arg.as_str()) {
            value()?;
        } else if !SESSION.contains(&arg.as_str()) {
            flags.push(arg);
        }
    }
    ensure!(
        flags.iter().any(|f| f == "--target=flutter"),
        "unknown compiler options: {flags:?}"
    );
    Ok(Options {
        flags,
        sdk_root: sdk_root.context("no --sdk-root")?,
        packages: packages.context("no --packages")?,
    })
}

/// `flutter test`, before its options.
pub fn command(app: &Path, sdk: &Path) -> Command {
    let mut command = Command::new(sdk.join("bin").join(PROGRAM));
    command
        .args(["--no-version-check", "test", "--no-pub"])
        .current_dir(app)
        .env("FLUTTER_ROOT", sdk)
        .stdin(Stdio::null());
    command
}

impl Official {
    pub fn ask(app: &Path, sdk: &Path, lab: &Path) -> Result<(Self, Options)> {
        let dir = lab.join("official");
        fs::create_dir(&dir)?;
        let (starter, probe) = (dir.join("capture.dart"), dir.join("fuse_test.dart"));
        fs::write(&starter, include_str!("capture.dart"))?;
        fs::write(&probe, "void main() {}\n")?;
        let (log, answer) = (dir.join("log"), dir.join("args.json"));
        // Before Flutter reads it, so that a later change always counts.
        let before = packages(app).and_then(|file| read(app, sdk, &file));
        let output = File::create(&log)?;
        let process = command(app, sdk)
            // The probe has no annotation, so only this could stop its compilation.
            .arg("--run-skipped")
            .arg(format!(
                "--frontend-server-starter-path={}",
                starter.display()
            ))
            .arg(&probe)
            .env("FUSE_CAPTURE", &answer)
            .stdout(output.try_clone()?)
            .stderr(output)
            .spawn()
            .context("flutter test")?;
        let mut official = Self { process, log };
        // The answer is renamed into place, so it is complete once it exists.
        let deadline = Instant::now() + Duration::from_secs(600);
        while !answer.exists() {
            let ended = official.process.try_wait()?.is_some() && !answer.exists();
            if ended || Instant::now() > deadline {
                let log = fs::read_to_string(&official.log).unwrap_or_default();
                bail!("flutter test did not start its compiler:\n{log}");
            }
            thread::sleep(Duration::from_millis(5));
        }
        let options = split(serde_json::from_slice(&fs::read(&answer)?)?)?;
        if let Some(path) = last() {
            let last: Last = (
                options.flags.clone(),
                before.unwrap_or_default(),
                wrote(app).unwrap_or_default(),
            );
            fs::write(path, serde_json::to_vec(&last)?)?;
        }
        Ok((official, options))
    }
}

/// Flutter has nothing left to do but report the failure. Do not leave it behind.
impl Drop for Official {
    fn drop(&mut self) {
        let deadline = Instant::now() + Duration::from_secs(5);
        while let Ok(None) = self.process.try_wait() {
            if Instant::now() > deadline {
                system::kill_tree(&mut self.process);
                break;
            }
            thread::sleep(Duration::from_millis(5));
        }
    }
}

/// What every process needs to know about the project under test.
pub struct Project {
    pub packages: PathBuf,
    pub name: String,
    /// The folder behind `package:NAME/`.
    pub lib: PathBuf,
    /// Packages of the SDK and of the Pub cache, the same for every checkout.
    pub fixed: std::collections::BTreeMap<String, String>,
}
pub static PROJECT: std::sync::OnceLock<Project> = std::sync::OnceLock::new();

impl Project {
    /// Workspaces keep a single package_config.json, which lists every member.
    pub fn read(app: &Path, packages: &Path) -> Result<Self> {
        let config: Value = serde_json::from_slice(&fs::read(packages)?)?;
        let base = packages.parent().context("package configuration")?;
        let entries = config["packages"].as_array().context("packages")?;
        let fixed = entries
            .iter()
            .filter(|e| Self::is_fixed(&config, e))
            .filter_map(|e| Some((e["name"].as_str()?.to_owned(), e.to_string())))
            .collect();
        for entry in entries {
            let root = entry["rootUri"].as_str().context("rootUri")?;
            let root = match root.strip_prefix("file:") {
                Some(_) => system::path_of(root)?,
                None if root.contains('%') => continue,
                None => source::resolve(base, root)?,
            };
            if root == app {
                let lib = entry["packageUri"].as_str().unwrap_or("lib/");
                return Ok(Self {
                    packages: packages.into(),
                    name: entry["name"].as_str().context("package name")?.into(),
                    lib: source::resolve(&root, lib)?,
                    fixed,
                });
            }
        }
        bail!("{} is not in {}", app.display(), packages.display())
    }
    /// Whether a package is part of Flutter or of the Pub cache. Nobody edits those.
    fn is_fixed(config: &Value, entry: &Value) -> bool {
        let root = entry["rootUri"].as_str().unwrap_or_default();
        ["flutterRoot", "pubCache"]
            .iter()
            .filter_map(|key| config[key].as_str())
            .any(|folder| Path::new(root).starts_with(folder))
    }
    /// The folders of the packages that belong to the checkout.
    fn roots(packages: &Path) -> Result<Vec<PathBuf>> {
        let config: Value = serde_json::from_slice(&fs::read(packages)?)?;
        let base = packages.parent().context("package configuration")?;
        let entries = config["packages"].as_array().context("packages")?;
        entries
            .iter()
            .filter(|e| !Self::is_fixed(&config, e))
            .map(|e| {
                let root = e["rootUri"].as_str().context("rootUri")?;
                match root.starts_with("file:") {
                    true => system::path_of(root),
                    false => source::resolve(base, root),
                }
            })
            .collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn only_what_flutter_reads_makes_it_run_again() -> Result<()> {
        let app = env::temp_dir().join(format!("fuse-read-{:032x}", rand::random::<u128>()));
        for dir in [".dart_tool", "lib/l10n", "build", "assets", "c/lib"] {
            fs::create_dir_all(app.join(dir))?;
        }
        let config = app.join(".dart_tool/package_config.json");
        fs::write(
            &config,
            r#"{"packages":[{"name":"a","rootUri":"../"},{"name":"c","rootUri":"../c"},{"name":"b","rootUri":"file:///pub/b"}],"pubCache":"file:///pub"}"#,
        )?;
        for pubspec in ["pubspec.yaml", "c/pubspec.yaml"] {
            fs::write(app.join(pubspec), "")?;
        }
        let now = || read(&app, Path::new("/sdk"), &config);
        let mut last = now()?;
        for (file, matters) in [
            ("lib/a.dart", false),
            ("build/x", false),
            (".git", false),
            ("c/build/x", false),
            ("c/lib/c.dart", false),
            ("c/x.png", true),
            ("lib/l10n/a.arb", true),
            ("assets/new.png", true),
            ("pubspec.yaml", true),
            ("hook/build.dart", true),
            // A build hook may read any source.
            ("lib/b.dart", true),
        ] {
            fs::create_dir_all(app.join(file).parent().unwrap())?;
            fs::write(app.join(file), "x")?;
            let new = now()?;
            assert_eq!(new != last, matters, "{file}");
            last = new;
        }
        Ok(fs::remove_dir_all(app)?)
    }
    #[test]
    fn only_paths_and_session_options_are_removed() {
        let args = [
            "--sdk-root",
            "/s/",
            "--incremental",
            "--target=flutter",
            "-DA=b c",
            "--output-dill",
            "/tmp/x",
            "--packages",
            "/p",
            "--new-option",
            "--initialize-from-dill",
            "/i",
        ];
        let split = |a: &[&str]| split(a.iter().map(|s| s.to_string()).collect());
        let found = split(&args).unwrap();
        assert_eq!(found.flags, ["--target=flutter", "-DA=b c", "--new-option"]);
        assert_eq!(found.sdk_root, Path::new("/s"));
        assert_eq!(found.packages, Path::new("/p"));
        assert!(split(&args[..3]).is_err() && split(&args[..args.len() - 1]).is_err());
    }
}
