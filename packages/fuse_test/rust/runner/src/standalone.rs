//! First run from a clean, dependency-resolved project. No preheat, times or reports.
use super::*;
use std::collections::{BTreeSet, HashSet};

pub(super) const RISKS: &[&str] = &[
    "FontLoader",
    "loadFontFromList",
    "runAsync",
    "IsolateNameServer",
    "DynamicLibrary",
    "Native",
    "FfiNative",
    "Process",
    "ProcessSignal",
    "exit",
];

pub(super) fn risks<'a>(graph: &'a Value, file: &'a str) -> Result<BTreeSet<&'a str>> {
    let mut found = BTreeSet::new();
    for path in source::reach(graph, file, "imports")? {
        for symbol in graph[path]["symbols"].as_array().context("syntax data")? {
            found.extend(RISKS.iter().find(|r| symbol == **r));
        }
    }
    Ok(found)
}

fn discover(dir: &Path, own: &config::Own, files: &mut BTreeSet<String>) -> Result<()> {
    for item in fs::read_dir(dir)? {
        let item = item?;
        let ty = item.file_type()?;
        ensure!(!ty.is_symlink(), "symlink in test tree: {:?}", item.path());
        if ty.is_dir() {
            discover(&item.path(), own, files)?;
        } else {
            let path = item.path();
            // `._` files hold macOS metadata. flutter test leaves them out as well.
            let name = item.file_name().to_string_lossy().into_owned();
            if !name.starts_with("._") && name != WRAPPER && own.is_test(&name) {
                files.insert(path.to_str().context("test path")?.to_owned());
            }
        }
    }
    Ok(())
}

struct Plan {
    /// Name of the compiled program.
    program: &'static str,
    paths: Vec<String>,
    queue: Vec<usize>,
    kernels: Vec<&'static str>,
    isolated: HashSet<usize>,
    /// Suites that gain least from an image, because they may need real time.
    sensitive: HashSet<usize>,
    images: kernels::Images,
    settings: config::Settings,
    /// Reported without being loaded, with the reason.
    skipped: Vec<(String, Option<String>)>,
    /// Suites that do not compile, with the errors.
    broken: std::collections::BTreeMap<usize, String>,
    waits: HashSet<usize>,
}

/// What `flutter test` looks for from the folder of a test up to its package.
const WRAPPER: &str = "flutter_test_config.dart";
fn wrapper(app: &Path, test: &str) -> Result<Option<String>> {
    for dir in Path::new(test).ancestors().skip(1) {
        let file = dir.join(WRAPPER);
        if file.exists() {
            return Ok(Some(file.to_str().context("path")?.into()));
        }
        if dir == app || dir.join("pubspec.yaml").exists() {
            break;
        }
    }
    Ok(None)
}

/// The test files that someone asked for, by their path or by a folder.
fn wanted(
    app: &Path,
    own: &config::Own,
    asked: &[String],
    files: &BTreeSet<String>,
) -> Result<BTreeSet<String>> {
    let mut out = BTreeSet::new();
    for name in asked {
        let path = system::canonical(&app.join(name)).with_context(|| name.clone())?;
        let found: Vec<_> = files
            .iter()
            .filter(|f| Path::new(f).starts_with(&path))
            .cloned()
            .collect();
        // Flutter runs others as well, for example those of integration_test on a device.
        ensure!(
            !found.is_empty() || path.is_dir() && own.paths.iter().any(|p| path.starts_with(p)),
            "{name} has none of the test files"
        );
        out.extend(found);
    }
    Ok(out)
}

/// Splits the files by what the configuration says, without running anything.
struct Chosen {
    run: BTreeSet<String>,
    loaded: Vec<config::Loaded>,
    skipped: Vec<(String, Option<String>)>,
    left: Vec<String>,
}
fn choose(config: &config::Config, files: BTreeSet<String>) -> Result<Chosen> {
    let mut out = Chosen {
        run: BTreeSet::new(),
        loaded: vec![],
        skipped: vec![],
        left: vec![],
    };
    for path in files {
        let decision = config
            .decide(&source::annotations(&path)?)
            .with_context(|| format!("configuration of {path}"))?;
        match decision {
            config::Decision::Run(loaded) => {
                out.loaded.push(loaded);
                out.run.insert(path);
            }
            config::Decision::Skip(reason) => out.skipped.push((path, reason)),
            config::Decision::Leave => out.left.push(path),
        }
    }
    Ok(out)
}

fn plan(
    app: &Path,
    lab: &Path,
    files: BTreeSet<String>,
    graph: &Value,
    strict: bool,
) -> Result<Plan> {
    let mut paths = Vec::new();
    let mut isolated = HashSet::new();
    let mut sensitive = HashSet::new();
    let mut waits = HashSet::new();
    let mut summary = Vec::new();
    for path in files {
        let relative = Path::new(&path).strip_prefix(app)?;
        let reasons = risks(graph, &path)?;
        if !reasons.is_empty() {
            sensitive.insert(paths.len());
        }
        if reasons.contains("Process") {
            waits.insert(paths.len());
        }
        let separate = strict || !reasons.is_empty();
        if separate {
            isolated.insert(paths.len());
        }
        summary.push(
            json!({"path":relative,"mode":if separate {"process"}else{"isolate"},"risks":reasons}),
        );
        paths.push(path);
    }
    let mut queue: Vec<_> = (0..paths.len()).collect();
    // Largest sources first. Whenever a worker frees up it takes the next file.
    queue.sort_by_key(|&i| std::cmp::Reverse(graph[&paths[i]]["size"].as_u64().unwrap_or(0)));
    // Exploration only. The audit rejects a partial run.
    if let Ok(step) = env::var("FUSE_SAMPLE") {
        if let Some(name) = step.strip_prefix('=') {
            queue.retain(|&i| name.split('|').any(|n| paths[i].contains(n)));
        } else {
            queue = queue.into_iter().step_by(step.parse()?).collect();
        }
        note!("SAMPLE {}", queue.len());
    }
    fs::write(lab.join("plan.json"), serde_json::to_vec_pretty(&summary)?)?;
    Ok(Plan {
        program: kernels::ALL,
        paths,
        queue,
        kernels: vec![],
        isolated,
        sensitive,
        images: kernels::Images {
            level: kernels::KERNEL,
            old: Default::default(),
            framework: None,
            training: None,
        },
        settings: Default::default(),
        skipped: vec![],
        broken: Default::default(),
        waits,
    })
}

fn prepare(
    app: &Path,
    sdk: &Path,
    lab: &Path,
    strict: bool,
    options: &config::Options,
) -> Result<(Plan, Option<official::Official>)> {
    let start = Instant::now();
    let clock = std::time::SystemTime::now();
    let own = config::OWN.get().context("settings")?;
    let mut files = BTreeSet::new();
    for dir in &own.paths {
        discover(dir, own, &mut files)?;
    }
    let config = config::Config::read(app, options).context("configuration")?;
    // Flutter and the packages are compiled once for all files, also if few of them run.
    let mut every = BTreeSet::new();
    let mut program = kernels::ALL;
    if !options.paths.is_empty() {
        let some = wanted(app, own, &options.paths, &files)?;
        every = choose(&config, files)?.run;
        files = some;
        program = kernels::CHOSEN;
    }
    let mut chosen = choose(&config, files)?;
    if options.named() {
        // A skipped file stands for one test called "(suite)".
        chosen.skipped.clear();
    }
    every.extend(chosen.run.iter().cloned());
    fs::write(lab.join("left.json"), json!(chosen.left).to_string())?;
    let mut wrappers = kernels::Wrappers::new();
    for path in &every {
        if let Some(file) = wrapper(app, path)? {
            wrappers.insert(path.clone(), file);
        }
    }
    let settings = config.settings(chosen.loaded);
    let build = |asked: &official::Options| -> Result<(Plan, Value)> {
        let project = official::Project::read(app, &asked.packages)?;
        let project = official::PROJECT.get_or_init(|| project);
        ensure!(
            project.packages == asked.packages,
            "two package configurations"
        );
        let mut roots = every.clone();
        roots.extend(wrappers.values().cloned());
        let mut graph = source::graph(&roots, app, &project.name, &project.lib)?;
        for (path, file) in &wrappers {
            for edge in ["imports", "certain"] {
                let list = graph[path][edge].as_array_mut().context("imports")?;
                list.push(json!(file));
            }
        }
        fs::write(lab.join("graph.json"), graph.to_string())?;
        let imports = kernels::fixed_imports(roots.iter(), &graph)?;
        let mut plan = plan(app, lab, chosen.run.clone(), &graph, strict)?;
        plan.program = program;
        let mut wrappers = wrappers.clone();
        wrappers.retain(|path, _| chosen.run.contains(path));
        if !plan.paths.is_empty() {
            let start = Instant::now();
            (plan.kernels, plan.broken) = kernels::build(
                program,
                &plan.paths,
                &imports,
                &wrappers,
                &graph,
                asked,
                app,
                lab,
                sdk,
                strict,
            )?;
            note!("COMPILE {:.4}", start.elapsed().as_secs_f64());
        }
        Ok((plan, graph))
    };
    // Compile with the options Flutter will probably give, while it prepares the assets.
    let guess = official::guess(app, sdk).ok();
    let same_project = guess
        .as_ref()
        .is_some_and(|g| official::unchanged(app, sdk, g));
    let (mut built, mut asked, mut tool) = thread::scope(|scope| {
        let answer = scope.spawn(|| {
            if let (true, Some(guess)) = (same_project, &guess) {
                note!("FLUTTER {:.4} unchanged", start.elapsed().as_secs_f64());
                tuning::check(sdk, lab)?;
                return Ok((None, guess.clone()));
            }
            let answer = official::Official::ask(app, sdk, lab);
            let right = answer
                .as_ref()
                .is_ok_and(|(_, real)| guess.as_ref() == Some(real));
            note!("FLUTTER {:.4} guess={right}", start.elapsed().as_secs_f64());
            if !right {
                compiler::cancel(true);
            }
            // After Flutter, so that two processors are enough for it and the compiler.
            tuning::check(sdk, lab)?;
            answer.map(|(tool, asked)| (Some(tool), asked))
        });
        let built = guess.as_ref().map(&build);
        let (tool, asked) = answer.join().unwrap()?;
        Ok::<_, anyhow::Error>((built, asked, tool))
    })?;
    // A source that does not exist may be one that Flutter has to generate again.
    let missing = |graph: &Value| {
        let files = graph.as_object();
        files.is_some_and(|files| files.keys().any(|f| !Path::new(f).exists()))
    };
    if tool.is_none() && matches!(&built, Some(Ok((_, graph))) if missing(graph)) {
        let (process, options) = official::Official::ask(app, sdk, lab)?;
        (built, asked, tool) = (None, options, Some(process));
    }
    // Flutter may also have generated sources, for example translations.
    let same = |graph: &Value| {
        let old = |file: &String| {
            let time = fs::metadata(file).and_then(|m| m.modified());
            time.map_or(true, |time| time < clock)
        };
        graph.as_object().is_some_and(|files| files.keys().all(old))
    };
    let (mut plan, graph) = match built {
        Some(Err(e)) if guess.as_ref() == Some(&asked) => return Err(e),
        Some(Ok((plan, graph))) if guess.as_ref() == Some(&asked) && same(&graph) => (plan, graph),
        _ => {
            compiler::cancel(false);
            build(&asked)?
        }
    };
    ensure!(
        app.join("build/unit_test_assets/AssetManifest.bin")
            .is_file(),
        "asset preparation failed"
    );
    plan.settings = settings;
    for i in &plan.waits {
        plan.settings.suites[*i].waits = true;
    }
    plan.skipped = chosen.skipped;
    fs::write(
        lab.join("fonts.conf"),
        format!(
            "<fontconfig><dir>{}/bin/cache/artifacts</dir><cachedir>/var/cache/fontconfig</cachedir></fontconfig>",
            sdk.display()
        ),
    )?;
    if env::var_os("FUSE_EMBEDDER").is_some() {
        ensure!(strict, "engine host requires strict mode");
        for name in plan.kernels.iter().collect::<BTreeSet<_>>() {
            let bundle = lab.join(format!("{name}.bundle"));
            fs::create_dir(&bundle)?;
            for entry in fs::read_dir(app.join("build/unit_test_assets"))? {
                let entry = entry?;
                system::link(&entry.path(), &bundle.join(entry.file_name()))?;
            }
            system::link(
                &kernels::joined(lab, name)?,
                &bundle.join("kernel_blob.bin"),
            )?;
        }
    }
    plan.queue.retain(|i| !plan.broken.contains_key(i));
    if !plan.queue.is_empty() {
        plan.images = kernels::images(
            lab,
            plan.program,
            &plan.paths,
            &plan.settings,
            &graph,
            &plan.broken,
        )?;
    }
    if plan.images.training.is_some() {
        // Keep the other slots busy with these while one slot trains. Stable sort.
        let sensitive = &plan.sensitive;
        plan.queue.sort_by_key(|i| !sensitive.contains(i));
    }
    note!(
        "PREPARE {:.4} files={} dedicated={}",
        start.elapsed().as_secs_f64(),
        plan.paths.len(),
        plan.isolated.len()
    );
    Ok((plan, tool))
}

/// Whatever this runner cannot prepare belongs to the official command, which either
/// runs it or explains what is wrong with it.
fn delegate(
    reason: &anyhow::Error,
    app: &Path,
    dir: &Path,
    jobs: usize,
    options: &config::Options,
) -> Result<ExitCode> {
    let reason = format!("{reason:#}").replace('\n', " ");
    note!("DELEGATED {reason}");
    if report::NOTES.get().is_some() {
        eprintln!("Running `flutter test` instead: {reason}");
    }
    let mut options = options.clone();
    if let (true, Some(own)) = (options.paths.is_empty(), config::OWN.get()) {
        let mut files = BTreeSet::new();
        for dir in &own.paths {
            discover(dir, own, &mut files)?;
        }
        options.paths = own.told(app, &files.into_iter().collect::<Vec<_>>())?;
    }
    let status = official::command(app, &PathBuf::from(env::var("SDK")?))
        .arg(format!("--concurrency={jobs}"))
        .arg(format!(
            "--file-reporter=json:{}",
            dir.join("raw").join("cold.json").display()
        ))
        .args(options.args())
        .status()
        .context("flutter test")?;
    Ok(match status.success() {
        true => ExitCode::SUCCESS,
        false => ExitCode::FAILURE,
    })
}

/// `fuse-test test [--config=JSON] [OPTIONS] [PATHS]`, in the folder of a package.
/// Finds by itself what the experiments give to `run` through the environment, and
/// works in .dart_tool.
pub(super) fn test(mut args: Vec<String>) -> Result<ExitCode> {
    let app = system::canonical(&env::current_dir()?)?;
    ensure!(
        app.join("pubspec.yaml").is_file(),
        "no pubspec.yaml in {}",
        app.display()
    );
    let mut fuse = None;
    args.retain_mut(|arg| {
        if let Some(text) = arg.strip_prefix("--config=") {
            fuse = Some(text.to_owned());
            return false;
        }
        if !arg.starts_with("--") {
            *arg = format!("--path={arg}");
        }
        true
    });
    let own = config::Own::read(&app, fuse.as_deref())?;
    let sdk = official::resolved_sdk(&app)?;
    let work = app.join(".dart_tool").join("fuse_test");
    fs::create_dir_all(&work)?;
    let cache = work.join("cache");
    let program = system::canonical(&env::current_exe()?)?;
    let library = program.with_file_name(system::LIBRARY);
    ensure!(library.is_file(), "missing {}", library.display());
    let gc = "--new_gen_semi_initial_size=32 --new_gen_semi_max_size=32 \
        --old_gen_growth_rate=1000 --old_gen_growth_space_ratio=60 \
        --no-concurrent_mark --marker_tasks=0 --scavenger_tasks=0";
    let settings: [(&str, &OsStr); 12] = [
        ("SDK", sdk.as_os_str()),
        ("W", work.as_os_str()),
        ("FUSE_UI_LIB", library.as_os_str()),
        ("FUSE_DILL_CACHE", cache.as_os_str()),
        ("FUSE_HOST", "resident".as_ref()),
        ("FUSE_FALLBACK", "1".as_ref()),
        ("FUSE_APPJIT", "1".as_ref()),
        ("FUSE_TRAIN_FILES", "32".as_ref()),
        ("FUSE_JIT_MODE", "sync".as_ref()),
        ("FUSE_NO_SAMPLING", "1".as_ref()),
        ("FUSE_DART_FLAGS", gc.as_ref()),
        ("FUSE_QUIET", "1".as_ref()),
    ];
    for (name, value) in settings {
        // Nothing else runs yet.
        unsafe { env::set_var(name, value) };
    }
    unsafe { env::set_var("FUSE_TRAIN_FLAGS", format!("{gc} --background_compilation")) };
    let processors = || thread::available_parallelism().map_or(2, |n| n.get().min(15));
    let jobs = own.concurrency.unwrap_or_else(processors);
    ensure!(config::OWN.set(own).is_ok(), "one run per process");
    run([vec![jobs.to_string()], args].concat(), true)
}

pub(super) fn run(mut args: Vec<String>, plain: bool) -> Result<ExitCode> {
    let mut start = Instant::now();
    let options = config::Options::take(&mut args);
    if options.named() {
        let names = json!([options.names, options.plain_names]).to_string();
        // Nothing else runs yet.
        unsafe { env::set_var("FUSE_NAMES", names) };
    }
    ensure!(
        (1..=3).contains(&args.len()),
        "--standalone JOBS [strict|auto] [WARM_REPEATS] \
         [--tags=T] [--exclude-tags=T] [--run-skipped]"
    );
    let jobs = args[0].parse::<usize>()?;
    let mode = args.get(1).map(String::as_str).unwrap_or("strict");
    let warm = args
        .get(2)
        .map(|n| n.parse::<usize>())
        .transpose()?
        .unwrap_or(0);
    ensure!(
        (1..=15).contains(&jobs) && matches!(mode, "auto" | "strict") && warm <= 10,
        "invalid parameters"
    );
    ensure!(
        env::var("FUSE_HOST").as_deref() == Ok("resident"),
        "set FUSE_HOST=resident"
    );
    let dir = system::canonical(&PathBuf::from(env::var("W")?))?;
    let app = system::canonical(&env::current_dir()?)?;
    ensure!(
        plain || dir.join("benchmark-only").is_file() && app.starts_with(&dir),
        "snapshot"
    );
    // One run at a time writes the cache.
    let lock = env::var_os("FUSE_DILL_CACHE").map(|cache| -> Result<File> {
        fs::create_dir_all(&cache)?;
        let file = File::create(Path::new(&cache).join("lock"))?;
        file.lock()?;
        Ok(file)
    });
    let _lock = lock.transpose()?;
    if plain {
        for old in ["lab", "raw"] {
            if dir.join(old).exists() {
                fs::remove_dir_all(dir.join(old))?;
            }
        }
        let _ = report::NOTES.set(File::create(dir.join("notes.log"))?);
    }
    let lab = dir.join("lab");
    fs::create_dir(&lab).context("use a fresh workspace")?;
    fs::create_dir_all(dir.join("raw"))?;
    let plan = prepare(
        &app,
        &PathBuf::from(env::var("SDK")?),
        &lab,
        mode == "strict",
        &options,
    );
    // Flutter takes a moment to end. Nothing waits for it until the tests are done.
    let (plan, _tool) = match plan {
        Ok(ready) => ready,
        Err(e) if fallback::enabled() => return delegate(&e, &app, &dir, jobs, &options),
        Err(e) => return Err(e),
    };
    let mut workers = (0..jobs)
        .map(|_| {
            if plan.isolated.len() == plan.paths.len() {
                return Ok(None);
            }
            let mut w = Worker::launch(None)?;
            w.ready()?;
            Ok(Some(w))
        })
        .collect::<Result<Vec<_>>>()?;
    let mut level = plan.images.level;
    for round in 0..=warm + usize::from(warm > 0) {
        let mut queue = plan.queue.clone();
        // The first suite of the training is a real run.
        let real = plan.images.training.as_ref().map(|t| t.first());
        let real = real.filter(|i| round == 0 && queue.contains(i));
        queue.retain(|i| Some(*i) != real);
        let name = if round == 0 {
            "cold".into()
        } else if round > warm {
            queue.reverse();
            "reverse".into()
        } else {
            format!("warm{round}")
        };
        let run = Run {
            report: Mutex::new(Report::new(&dir.join(format!("raw/{name}.json")), true)?),
            start,
            next_id: AtomicUsize::new(plan.paths.len()),
            next_file: AtomicUsize::new(0),
            cases: AtomicUsize::new(0),
            settings: plan.settings.clone(),
            paths: plan.paths.clone(),
            indices: queue,
            kernels: plan.kernels.clone(),
            quiet: false,
            image: level.into(),
            old: plan.images.old.clone(),
        };
        note!("BEGIN {name}");
        run.record(json!({"type":"start"}))?;
        for (path, reason) in &plan.skipped {
            run.skipped_file(path, reason.as_deref())?;
        }
        for (&index, errors) in &plan.broken {
            let path = &plan.paths[index];
            run.record(json!({"type":"suite","suite":{"id":index,"path":path,"platform":"vm"}}))?;
            let text = format!("Failed to load \"{path}\":\nCompilation failed: {errors}");
            run.broken(index, path, &json!(text))?;
        }
        let mut success = thread::scope(|scope| -> Result<bool> {
            if let (0, Some(missing)) = (round, &plan.images.framework) {
                let run = &run;
                scope.spawn(move || match kernels::exercise(missing) {
                    Ok(()) => run.raise(kernels::FRAMEWORK),
                    // An image only makes suites faster. Losing it is no failure.
                    Err(e) => note!("APPJIT unavailable: {e:#}"),
                });
            }
            let tasks = workers
                .iter_mut()
                .enumerate()
                .map(|(slot, worker)| {
                    let (run, plan) = (&run, &plan);
                    scope.spawn(move || {
                        let mut ok = true;
                        if slot == 0
                            && let (Some(index), Some(training)) = (real, &plan.images.training)
                        {
                            ok = run.train(index, training)?;
                        }
                        ok &=
                            run.lane(worker.as_mut(), None, "standalone", Some(&plan.isolated))?;
                        Ok::<_, anyhow::Error>(ok)
                    })
                })
                .collect::<Vec<_>>();
            let mut ok = plan.broken.is_empty();
            for task in tasks {
                ok &= task.join().unwrap()?;
            }
            Ok(ok)
        })?;
        if run.cases.load(Relaxed) == 0 {
            note!("No tests were found.");
            if plain {
                eprintln!(
                    "{}",
                    match options.named() {
                        true => "No tests have that name.",
                        false => "No tests were found.",
                    }
                );
            }
            success = false;
        }
        run.record(json!({"type":"done","success":success}))?;
        level = run.image.into_inner();
        note!("END {name} {:.4} {success}", start.elapsed().as_secs_f64());
        if !success {
            return Ok(ExitCode::FAILURE);
        }
        start = Instant::now();
    }
    for w in workers.iter_mut().flatten() {
        drop(w.0.stdin.take());
    }
    for w in workers.iter_mut().flatten() {
        ensure!(w.0.wait()?.success(), "tester shutdown");
    }
    Ok(ExitCode::SUCCESS)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn transitive_cycle_and_missing_node() {
        let g = json!({"renamed":{"imports":["helper"],"symbols":[]},
            "helper":{"imports":["renamed"],"symbols":["FontLoader","runAsync"]},
            "clean":{"imports":[],"symbols":["other"]}});
        assert_eq!(
            risks(&g, "renamed").unwrap(),
            BTreeSet::from(["FontLoader", "runAsync"])
        );
        assert!(risks(&g, "clean").unwrap().is_empty());
        assert!(risks(&g, "absent").is_err());
    }
    #[test]
    fn finds_the_chosen_files() -> Result<()> {
        let root = env::temp_dir().join(format!("fuse-paths-{:032x}", rand::random::<u128>()));
        fs::create_dir_all(root.join("test/a"))?;
        fs::create_dir_all(root.join("integration_test"))?;
        let root = system::canonical(&root)?;
        for file in [
            "test/a/x_test.dart",
            "test/a/y_test.dart",
            "test/a_test.dart",
            "test/helper.dart",
            "integration_test/z_test.dart",
        ] {
            fs::write(root.join(file), "")?;
        }
        let mut files = BTreeSet::new();
        let own = config::Own::read(&root, None)?;
        discover(&root.join("test"), &own, &mut files)?;
        let ask = |names: &[&str]| {
            let names: Vec<_> = names.iter().map(|n| n.to_string()).collect();
            wanted(&root, &own, &names, &files)
        };
        assert_eq!(ask(&["test"])?, files);
        assert_eq!(ask(&["."])?, files);
        assert_eq!(ask(&["./test/a", "test/a/x_test.dart"])?.len(), 2);
        assert_eq!(ask(&["test/a_test.dart", "test/a_test.dart"])?.len(), 1);
        for other in [
            "test/none_test.dart",
            "test/helper.dart",
            "integration_test",
        ] {
            assert!(ask(&[other]).is_err(), "{other}");
        }
        fs::remove_dir_all(root)?;
        Ok(())
    }
    #[test]
    fn discovery_and_isolation_are_independent_of_prior_results() -> Result<()> {
        let root = env::temp_dir().join(format!("fuse-plan-{:032x}", rand::random::<u128>()));
        fs::create_dir(&root)?;
        let test = root.join("test");
        fs::create_dir_all(test.join("web"))?;
        let web = Path::new("web").join("b_test.dart");
        let files = [Path::new("z_test.dart"), Path::new("a_test.dart"), &web]
            .map(|p| test.join(p).to_str().unwrap().to_owned());
        for path in &files {
            fs::write(path, "")?;
        }
        let mut graph = json!({});
        for (i, path) in files.iter().enumerate() {
            graph[path] = json!({"imports":[],"symbols":[],"size":100-i});
        }
        graph[&files[1]]["symbols"] = json!(["IsolateNameServer"]);
        let mut found = BTreeSet::new();
        discover(&test, &config::Own::read(&root, None)?, &mut found)?;
        assert_eq!(found, files.iter().cloned().collect());
        // Not for the VM, and left out even when its source is unusable there.
        fs::write(&files[2], "@TestOn('browser')\nimport 'missing.dart';")?;
        fs::write(&files[0], "@Skip('why')\nimport 'missing.dart';")?;
        let chosen = choose(&Default::default(), found.clone())?;
        assert_eq!(chosen.left, vec![files[2].clone()]);
        assert_eq!(chosen.skipped, vec![(files[0].clone(), Some("why".into()))]);
        assert_eq!((chosen.run.len(), chosen.loaded.len()), (1, 1));
        found.remove(&files[2]);
        let automatic = plan(&root, &root, found.clone(), &graph, false)?;
        assert_eq!(automatic.paths, vec![files[1].clone(), files[0].clone()]);
        assert_eq!(automatic.queue, vec![1, 0]);
        assert_eq!(automatic.isolated, HashSet::from([0]));
        assert_eq!(
            plan(&root, &root, found.clone(), &graph, true)?.isolated,
            HashSet::from([0, 1])
        );
        // A file without syntax data must not run with an unknown platform.
        found.insert(test.join("new_test.dart").to_str().unwrap().into());
        assert!(plan(&root, &root, found, &graph, false).is_err());
        // The nearest configuration applies, up to the package that holds the test.
        let [near, far] = [test.join("web").join(WRAPPER), test.join(WRAPPER)];
        assert_eq!(wrapper(&root, &files[2])?, None);
        fs::write(&far, "")?;
        assert_eq!(wrapper(&root, &files[2])?.as_deref(), far.to_str());
        fs::write(&near, "")?;
        assert_eq!(wrapper(&root, &files[2])?.as_deref(), near.to_str());
        assert_eq!(wrapper(&root, &files[0])?.as_deref(), far.to_str());
        fs::remove_file(near)?;
        fs::write(test.join("web").join("pubspec.yaml"), "")?;
        assert_eq!(wrapper(&root, &files[2])?, None);
        fs::remove_dir_all(root)?;
        Ok(())
    }
}
