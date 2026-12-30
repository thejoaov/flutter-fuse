//! Linux spike. Compile one worker or three dependency tiers. Only compiled
//! artifacts are cached. Every command still schedules every VM suite.
use super::*;
use std::{
    collections::{BTreeSet, HashSet},
    time::SystemTime,
};

fn tier(file: &str, graph: &Value) -> Result<&'static str> {
    let seen = source::reach(graph, file, "imports")?;
    Ok(match seen.len() {
        0..=60 => "small",
        61..=199 => "medium",
        _ => "large",
    })
}

/// Survives the run, unless nobody asked for that.
fn cache(lab: &Path) -> PathBuf {
    env::var_os("FUSE_DILL_CACHE").map_or(lab.join("cache"), PathBuf::from)
}

fn folder_of(name: &str, lab: &Path) -> Result<PathBuf> {
    let dir = cache(lab).join(name);
    fs::create_dir_all(&dir)?;
    Ok(dir)
}

/// Test files and the flutter_test_config.dart that runs them, if any.
type Wrappers = std::collections::BTreeMap<String, String>;

fn program(
    paths: &[String],
    wrappers: &Wrappers,
    layout: &[&str],
    name: &str,
    framework: &Path,
) -> Result<String> {
    let mut imports = String::new();
    let mut targets = String::new();
    let configs: Vec<_> = wrappers
        .values()
        .collect::<BTreeSet<_>>()
        .into_iter()
        .collect();
    for (i, file) in configs.iter().enumerate() {
        imports.push_str(&format!("import '{}' as c{i};\n", system::uri(file)?));
    }
    for (i, path) in paths.iter().enumerate() {
        let uri = system::uri(path)?;
        if layout[i] == name {
            imports.push_str(&format!("import '{uri}' as t{i};\n"));
            let main = match wrappers.get(path) {
                None => format!("t{i}.main"),
                Some(file) => {
                    let c = configs.binary_search(&file).unwrap();
                    format!(
                        "() => c{c}.testExecutable(() async {{ await (t{i}.main as Function)(); }})"
                    )
                }
            };
            targets.push_str(&format!("  (r'{path}', {main}),\n"));
        } else {
            // Retain global suite IDs. A wrong routing decision must fail.
            targets.push_str("  ('', () => throw StateError('wrong kernel')),\n");
        }
    }
    let framework = system::uri(framework.to_str().context("path")?)?;
    Ok(include_str!("../../dart_ui/worker.dart.in")
        .replace("FRAMEWORK", &framework)
        .replace("// IMPORTS", &imports)
        .replace("// TARGETS", &targets))
}

/// One line per file, with its path and 64 hexadecimal digits.
fn hashes(paths: &[PathBuf]) -> Result<Vec<u8>> {
    let next = AtomicUsize::new(0);
    let one = |path: &PathBuf| -> Result<String> {
        let bytes = fs::read(path).with_context(|| format!("hash input {}", path.display()))?;
        Ok(format!("{}  {}\n", blake3::hash(&bytes), path.display()))
    };
    let threads = thread::available_parallelism().map_or(1, |n| n.get());
    let mut lines = thread::scope(|scope| -> Result<Vec<(usize, String)>> {
        let tasks: Vec<_> = (0..threads.min(paths.len()))
            .map(|_| {
                scope.spawn(|| {
                    let mut out = vec![];
                    while let i = next.fetch_add(1, Relaxed)
                        && let Some(path) = paths.get(i)
                    {
                        out.push((i, one(path)?));
                    }
                    Ok::<_, anyhow::Error>(out)
                })
            })
            .collect();
        let mut all = vec![];
        for task in tasks {
            all.extend(task.join().unwrap()?);
        }
        Ok(all)
    })?;
    lines.sort();
    Ok(lines
        .into_iter()
        .flat_map(|(_, line)| line.into_bytes())
        .collect())
}

/// The same from size and time, for files that only tools write.
fn stamps(paths: &[PathBuf]) -> Result<Vec<u8>> {
    let mut out = vec![];
    for path in paths {
        let data = fs::metadata(path).with_context(|| format!("input {}", path.display()))?;
        let time = data.modified()?.duration_since(SystemTime::UNIX_EPOCH)?;
        writeln!(out, "{} {time:?} {}", data.len(), path.display())?;
    }
    Ok(out)
}

fn collect(root: &Path, inputs: &mut BTreeSet<PathBuf>) -> Result<()> {
    for entry in fs::read_dir(root)? {
        let item = entry?;
        if item.file_type()?.is_dir() {
            collect(&item.path(), inputs)?;
        } else {
            inputs.insert(item.path());
        }
    }
    Ok(())
}

/// A new inode, because the source may be replaced while the other is in use.
fn share(from: &Path, to: &Path) -> Result<()> {
    if fs::hard_link(from, to).is_err() {
        fs::copy(from, to)?; // Another file system.
    }
    Ok(())
}

/// A compiled part, kept with everything that shaped it.
struct Entry {
    dir: PathBuf,
    program: PathBuf,
    /// Files other than the sources that the compiler reports.
    files: Vec<PathBuf>,
    settings: Vec<u8>,
    /// Whether people edit the sources. Those of the SDK and the Pub cache only change
    /// with their size or time, and there are thousands.
    edited: bool,
}
impl Entry {
    fn inputs(&self, sources: &[String]) -> Result<Vec<u8>> {
        let mut files = sources
            .iter()
            .map(|uri| system::path_of(uri))
            .collect::<Result<BTreeSet<_>>>()?;
        ensure!(files.contains(&self.program), "missing sources");
        files.extend(self.files.iter().cloned());
        let files: Vec<_> = files.into_iter().collect();
        let mut out = self.settings.clone();
        out.extend(if self.edited {
            hashes(&files)?
        } else {
            stamps(&files)?
        });
        Ok(out)
    }
    fn kernel(&self) -> PathBuf {
        self.dir.join("part.dill")
    }
    fn usable(&self) -> bool {
        (|| -> Result<bool> {
            let sources: Vec<String> =
                serde_json::from_slice(&fs::read(self.dir.join("sources"))?)?;
            Ok(fs::read(self.dir.join("inputs"))? == self.inputs(&sources)?
                && fs::read(self.dir.join("kernel"))? == stamps(&[self.kernel()])?)
        })()
        .unwrap_or(false)
    }
    /// The input stamp goes last, so an interrupted update is a miss.
    fn keep(&self, answer: &Path, sources: &[String], since: SystemTime) -> Result<()> {
        for old in ["inputs", "part.dill"] {
            if self.dir.join(old).exists() {
                fs::remove_file(self.dir.join(old))?;
            }
        }
        // Moved, because the compiler writes its next answer to the same place.
        fs::rename(answer, self.kernel())?;
        fs::write(self.dir.join("kernel"), stamps(&[self.kernel()])?)?;
        fs::write(self.dir.join("sources"), json!(sources).to_string())?;
        let inputs = self.inputs(sources)?;
        for uri in sources {
            // One saved meanwhile may be newer than what the compiler read.
            if system::path_of(uri)?.metadata()?.modified()? > since {
                return Ok(());
            }
        }
        Ok(fs::write(self.dir.join("inputs"), inputs)?)
    }
    /// Identifies the content, for the images made from it.
    fn identity(dir: &Path) -> Result<String> {
        Ok(fs::read_to_string(dir.join("kernel"))? + &fs::read_to_string(dir.join("inputs"))?)
    }
}

/// One program of the parts in the lab, written when something first needs it.
/// The VM starts the first `main` it finds, so the framework goes last.
pub(super) fn joined(lab: &Path, name: &str) -> Result<PathBuf> {
    static ONE: Mutex<()> = Mutex::new(());
    let _one = ONE.lock().unwrap();
    let target = lab.join(format!("{name}.dill"));
    if !target.exists() {
        let partial = lab.join("joining");
        let mut out = File::create(&partial)?;
        for part in ["platform", name, "framework"]
            .iter()
            .take(if name == "framework" { 2 } else { 3 })
        {
            let part = lab.join(format!("{part}.part"));
            std::io::copy(&mut File::open(part)?, &mut out)?;
        }
        fs::rename(partial, &target)?;
    }
    Ok(target)
}

struct Compiler<'a> {
    app: &'a Path,
    lab: &'a Path,
    sdk: &'a Path,
    options: &'a official::Options,
}

impl Compiler<'_> {
    fn command(&self, framework: &Entry, ready: bool) -> Result<Command> {
        let mut cmd = Command::new(system::dart(self.sdk, "dartaotruntime"));
        cmd.args([
            // Collecting old objects costs more than it frees while it loads Flutter.
            "--old_gen_growth_rate=1000",
            "--old_gen_growth_space_ratio=60",
        ])
        .arg(self.sdk.join(FRONTEND))
        .arg("--sdk-root")
        .arg(self.options.sdk_root.join("")) // Ends in a separator.
        .args(&self.options.flags)
        .arg("--packages")
        .arg(packages(self.app))
        .arg("--incremental")
        .arg("--output-dill")
        .arg(folder_of("compiler", self.lab)?.join("answer.dill"));
        if ready {
            cmd.arg("--initialize-from-dill").arg(framework.kernel());
        }
        Ok(cmd)
    }

    /// Flutter and the fixed packages, which other checkouts and every edit share.
    /// Also whether its kernel is ready.
    fn framework(&self, imports: &BTreeSet<&str>) -> Result<(Entry, bool)> {
        let fixed = &official::PROJECT.get().context("project")?.fixed;
        let fixed: Vec<_> = fixed.values().map(String::as_str).collect();
        let dir = folder_of("framework", self.lab)?;
        let mut files = BTreeSet::from([
            self.sdk.join("bin/cache/flutter.version.json"),
            self.sdk.join(FRONTEND),
        ]);
        collect(&self.options.sdk_root, &mut files)?;
        let entry = Entry {
            program: dir.join("fuse.dart"),
            dir,
            files: files.into_iter().collect(),
            settings: serde_json::to_vec(&(
                &self.options.flags,
                fixed,
                include_str!("kernels.rs"),
                TEMPLATE,
            ))?,
            edited: false,
        };
        // One that imports more than this does as well, so removing an import costs nothing.
        let old = fs::read_to_string(&entry.program).unwrap_or_default();
        if imports
            .iter()
            .all(|u| old.contains(&format!("import '{u}' as ")))
            && entry.usable()
        {
            return Ok((entry, true));
        }
        let text: String = imports
            .iter()
            .enumerate()
            .map(|(i, u)| format!("import '{u}' as p{i};\n"))
            .collect();
        let code = TEMPLATE.replace("// IMPORTS", &text);
        fs::write(&entry.program, code)?;
        Ok((entry, false))
    }

    fn compile(&self, name: &str, code: &str, framework: &Entry, ready: bool) -> Result<()> {
        let program = self.lab.join(format!("{name}.dart"));
        fs::write(&program, code)?;
        note!("FRAMEWORK {}", if ready { "hit" } else { "miss" });
        let entry = Entry {
            dir: folder_of(name, self.lab)?,
            program,
            files: vec![
                self.app.join("pubspec.yaml"),
                packages(self.app),
                framework.dir.join("inputs"),
            ],
            settings: vec![],
            edited: true,
        };
        let hit = ready && entry.usable();
        if !hit {
            // The first answer holds the framework, and the second only what it lacks.
            let command = self.command(framework, true)?;
            let key = || -> Result<String> {
                let mut key = fs::read(framework.dir.join("inputs"))?;
                key.extend(fs::read(packages(self.app))?);
                key.extend(format!("{:?} {command:?}", self.app).bytes());
                Ok(blake3::hash(&key).to_string())
            };
            let old = match ready {
                true => compiler::Client::again(&key()?),
                false => None,
            };
            let kept = old.is_some();
            let mut compiler = match old {
                Some(compiler) => compiler,
                None => {
                    let start = self.command(framework, ready)?;
                    let mut new = compiler::Client::start(&start)?;
                    let since = SystemTime::now();
                    let (answer, sources) = new.compile(&framework.program)?;
                    if !ready {
                        framework.keep(&answer, &sources, since)?;
                    }
                    new.keep(&key()?)?;
                    new
                }
            };
            let since = SystemTime::now();
            let (answer, sources) = compiler.compile(&entry.program)?;
            entry.keep(&answer, &sources, since)?;
            let how = match (ready, kept) {
                (false, _) => "full",
                (_, false) => "incremental",
                (_, true) => "resident",
            };
            note!("FRONTEND {how}");
        }
        for (from, to) in [
            (
                self.options.sdk_root.join("platform_strong.dill"),
                "platform",
            ),
            (framework.kernel(), "framework"),
            (entry.kernel(), name),
        ] {
            let to = self.lab.join(format!("{to}.part"));
            if !to.exists() {
                share(&from, &to)?;
            }
        }
        note!(
            "KERNEL {name} {} {}",
            if hit { "hit" } else { "miss" },
            entry.kernel().metadata()?.len()
        );
        Ok(())
    }
}

/// The suites that need a file with an error, as for the official command.
fn affected(errors: &str, app: &Path, paths: &[String], graph: &Value) -> Result<Vec<usize>> {
    let mut files = HashSet::new();
    for line in errors.lines() {
        // PATH:LINE:COLUMN: Error: ...
        if let Some((place, _)) = line.split_once(": Error: ")
            && let Some(file) = place.rsplitn(3, ':').nth(2)
        {
            let file = match file.starts_with("file:") {
                true => system::path_of(file)?,
                false => source::resolve(app, &file.replace('\\', "/"))?,
            };
            files.insert(file.to_str().context("path")?.to_owned());
        }
    }
    let mut found = vec![];
    for (i, path) in paths.iter().enumerate() {
        let seen = source::reach(graph, path, "imports")?;
        if files.iter().any(|f| seen.contains(&**f)) {
            found.push(i);
        }
    }
    Ok(found)
}

/// What the suites import from fixed packages, whatever the platform.
fn fixed_imports<'a>(
    roots: impl Iterator<Item = &'a String>,
    graph: &'a Value,
) -> Result<BTreeSet<&'a str>> {
    let fixed = &official::PROJECT.get().context("project")?.fixed;
    let mut uris = BTreeSet::new();
    let mut files = HashSet::new();
    for root in roots {
        files.extend(source::reach(graph, root, "certain")?);
    }
    for file in files {
        for uri in graph[file]["packages"].as_array().context("packages")? {
            let uri = uri.as_str().context("URI")?;
            let name = uri["package:".len()..].split('/').next();
            if name.is_some_and(|n| fixed.contains_key(n)) {
                uris.insert(uri);
            }
        }
    }
    ensure!(
        !uris.iter().any(|u| u.contains(['\'', '\\', '$', '\n'])),
        "unsupported URI"
    );
    Ok(uris)
}

const TEMPLATE: &str = include_str!("../../dart_ui/framework.dart.in");
const FRONTEND: &str = "bin/cache/dart-sdk/bin/snapshots/frontend_server_aot.dart.snapshot";

include!("image.rs.in");

/// The kernel of each suite, and the errors of those that do not compile.
pub(super) type Built = (Vec<&'static str>, std::collections::BTreeMap<usize, String>);
#[allow(clippy::too_many_arguments)]
pub(super) fn build(
    paths: &[String],
    wrappers: &Wrappers,
    graph: &Value,
    options: &official::Options,
    app: &Path,
    lab: &Path,
    sdk: &Path,
    strict: bool,
) -> Result<Built> {
    let mut layout = match env::var("FUSE_LAYOUT").as_deref() {
        Ok("split") if strict => paths
            .iter()
            .map(|p| tier(p, graph))
            .collect::<Result<Vec<_>>>()?,
        Err(env::VarError::NotPresent) | Ok("mono") => vec!["worker"; paths.len()],
        _ => bail!("split requires strict isolation; expected mono or split"),
    };
    let mut broken = std::collections::BTreeMap::new();
    let compiler = Compiler {
        app,
        lab,
        sdk,
        options,
    };
    let imports = fixed_imports(paths.iter().chain(wrappers.values()), graph)?;
    for name in layout.clone().into_iter().collect::<BTreeSet<_>>() {
        loop {
            let (framework, ready) = compiler.framework(&imports)?;
            let code = program(paths, wrappers, &layout, name, &framework.program)?;
            note!(
                "GROUP {name} {}",
                layout.iter().filter(|&&x| x == name).count()
            );
            let image = env::var("FUSE_APPJIT").as_deref() == Ok("1");
            let custom = custom();
            ensure!(!image || custom, "AppJIT requires a custom tester");
            ensure!(!custom || strict, "strict tester only");
            let Err(error) = compiler.compile(name, &code, &framework, ready) else {
                break;
            };
            let Some(compiler::Broken(text)) = error.downcast_ref() else {
                return Err(error);
            };
            let more = affected(text, app, paths, graph)?;
            if !more.iter().any(|i| layout[*i] == name) {
                return Err(error);
            }
            for i in more {
                layout[i] = "";
                broken.insert(i, text.clone());
            }
        }
    }
    Ok((layout, broken))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn tier_walks_cycles_only_once() {
        let graph = json!({"a":{"imports":["b"]},"b":{"imports":["a"]}});
        assert_eq!(tier("a", &graph).unwrap(), "small");
        assert!(tier("z", &graph).is_err());
    }
    #[test]
    fn an_image_serves_the_suites_whose_code_is_the_same() -> Result<()> {
        let paths = ["/a", "/b", "/c"].map(String::from);
        let graph = json!({"/a":{"imports":["/x"]},"/b":{"imports":["/y"]},"/c":{"imports":[]},
            "/x":{"imports":["/y"]},"/y":{"imports":["/x","/other"]},"/other":{"imports":[]}});
        let old = "1  /a\n2  /b\n3  /c\n4  /x\n5  /y\n6  /main\n7  /pubspec.yaml\n";
        let ask = |inputs: &str, graph: &Value, broken: &[usize]| {
            let broken = broken.iter().map(|i| (*i, String::new())).collect();
            suites(
                inputs,
                Path::new("/main"),
                "package:own/",
                &paths,
                graph,
                &broken,
            )
        };
        let (was, rest) = ask(old, &graph, &[])?;
        let same = |(now, more): (Suites, String)| {
            assert_eq!(rest, more);
            now.into_iter()
                .filter(|(path, suite)| was[path] == *suite)
                .map(|(path, _)| path)
                .collect::<Vec<_>>()
        };
        assert_eq!(same(ask(&old.replace("6  ", "8  "), &graph, &[])?), paths);
        assert_eq!(
            same(ask(&old.replace("1  ", "8  "), &graph, &[])?),
            ["/b", "/c"]
        );
        assert_eq!(same(ask(&old.replace("5  ", "8  "), &graph, &[])?), ["/c"]);
        assert_eq!(
            same(ask(&format!("{old}9  /other\n"), &graph, &[])?),
            ["/c"]
        );
        assert_eq!(same(ask(old, &graph, &[0])?), ["/b", "/c"]);
        // Another flutter_test_config.dart.
        let mut wrapped = graph.clone();
        wrapped["/c"]["imports"] = json!(["/other"]);
        assert_eq!(same(ask(old, &wrapped, &[])?), ["/a", "/b"]);
        // Anything else that shaped the program changes what all of them share.
        assert_ne!(ask(&old.replace("7  ", "8  "), &graph, &[])?.1, rest);
        // A local package that imports the project.
        let file = env::temp_dir().join(format!("fuse-{:032x}.dart", rand::random::<u128>()));
        fs::write(&file, "import 'package:own/x.dart';")?;
        let more = format!("{old}9  {}\n", file.display());
        let first = ask(&more, &graph, &[])?.1;
        assert_ne!(ask(&more.replace("4  ", "8  "), &graph, &[])?.1, first);
        fs::remove_file(file)?;
        Ok(())
    }
    #[test]
    fn only_selected_libraries_are_imported() {
        let text = program(
            &["/a.dart".into(), "/b.dart".into()],
            &Wrappers::from([("/b.dart".into(), "/c.dart".into())]),
            &["small", "large"],
            "large",
            Path::new("/f.dart"),
        )
        .unwrap();
        assert!(!text.contains("/a.dart"));
        assert!(text.contains("c0.testExecutable(() async { await (t1.main as"));
        assert!(text.contains("wrong kernel"));
    }
}
