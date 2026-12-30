//! Coordinator of the test processes. See ../../../README.md.
use anyhow::{Context, Result, bail, ensure};
use serde_json::{Value, json};
use std::{
    env,
    ffi::OsStr,
    fs::{self, File},
    io::{BufRead, BufReader, Write},
    net::{TcpListener, TcpStream},
    path::{Path, PathBuf},
    process::{Child, Command, ExitCode, Stdio},
    sync::{
        Mutex,
        atomic::{AtomicUsize, Ordering::Relaxed},
    },
    thread,
    time::{Duration, Instant},
};
use tungstenite::{
    Message, WebSocket, accept_hdr,
    handshake::server::{Request, Response},
    protocol::{CloseFrame, frame::coding::CloseCode},
};

mod compiler;
mod config;
mod fallback;
mod kernels;
mod official;
mod report;
mod source;
mod standalone;
mod system;
mod tuning;
use report::Report;
#[cfg(test)]
use system::Pipe;

/// What a process starts from. See `kernels::KERNEL` and the others. To save the image
/// of a level, it starts from kernels and writes the image when it ends.
#[derive(Clone, Copy)]
struct Image {
    level: u8,
    save: bool,
}
/// The older entry points know only the benchmark, which has its own configuration.
fn packages(app: &Path) -> PathBuf {
    match official::PROJECT.get() {
        Some(project) => project.packages.clone(),
        None => app.join(".dart_tool").join("package_config.json"),
    }
}
/// Whether suites run on something other than the official flutter_tester.
fn custom() -> bool {
    env::var_os("FUSE_UI_LIB").is_some()
}

struct Worker(Child, Option<std::sync::mpsc::Receiver<usize>>);
impl Drop for Worker {
    fn drop(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}
impl Worker {
    fn launch(route: Option<&str>) -> Result<Self> {
        Self::launch_kernel(route, "worker", kernels::KERNEL, false)
    }
    fn command(dedicated: bool, kernel: &str, official: bool, image: Image) -> Result<Command> {
        let lab = PathBuf::from(env::var("W")?).join("lab");
        let app = env::current_dir()?;
        if let Some(library) = env::var_os("FUSE_UI_LIB").filter(|_| !official) {
            ensure!(dedicated, "the plain Dart VM requires a dedicated process");
            return Self::plain(&library, &lab, kernel, &app, image);
        }
        let assets = app.join("build/unit_test_assets");
        let mut cmd = Command::new(system::tester(&system::sdk()?)?);
        cmd.args([
            "--disable-vm-service",
            "--enable-checked-mode",
            "--verify-entry-points",
            "--enable-software-rendering",
            "--skia-deterministic-rendering",
        ]);
        // Sampling is optional. Leave assertions, debug VM and isolation intact.
        if env::var("FUSE_NO_SAMPLING").as_deref() != Ok("1") {
            cmd.arg("--enable-dart-profiling");
        }
        cmd.args([
            "--non-interactive",
            "--use-test-fonts",
            "--disable-asset-fonts",
        ])
        .arg(format!("--packages={}", packages(&app).display()))
        .arg(format!("--flutter-assets-dir={}", assets.display()))
        .env("FONTCONFIG_FILE", lab.join("fonts.conf"));
        Self::environment(&mut cmd, &app);
        if env::var("FUSE_HOST").as_deref() == Ok("resident")
            && env::var("FUSE_THREADS").as_deref() == Ok("1")
            && !dedicated
        {
            cmd.arg("--force-multithreading");
        }
        cmd.arg(kernels::joined(&lab, kernel)?);
        Ok(cmd)
    }
    /// What `flutter test` sets, and what worker.dart.in reads.
    fn environment(cmd: &mut Command, app: &Path) {
        cmd.env("FLUTTER_TEST", "true")
            .env("APP_NAME", official::PROJECT.get().map_or("", |p| &p.name))
            .env(
                "UNIT_TEST_ASSETS",
                app.join("build").join("unit_test_assets"),
            )
            .stdin(Stdio::piped());
        for name in ["FUSE_ROUTE", "FUSE_TRAIN_ROUTES", "FUSE_UI", "FUSE_PROJECT"] {
            cmd.env_remove(name);
        }
    }
    /// The SDK's own Dart VM. The program opens the Rust library as dart:ui.
    fn plain(
        library: &OsStr,
        lab: &Path,
        kernel: &str,
        app: &Path,
        image: Image,
    ) -> Result<Command> {
        let sdk = system::sdk()?;
        let mut cmd = Command::new(system::dart(&sdk, "dartvm"));
        cmd.arg("--enable-asserts");
        if env::var("FUSE_JIT_MODE").as_deref() == Ok("sync") {
            cmd.arg("--no-background_compilation");
        }
        let flags = match (image.save, tuning::flags("FUSE_TRAIN_FLAGS")) {
            (true, Some(flags)) => flags,
            _ => tuning::flags("FUSE_DART_FLAGS").unwrap_or_default(),
        };
        cmd.args(flags.split_whitespace())
            .arg(format!("--packages={}", packages(app).display()));
        let project = image.level == kernels::PROJECT;
        let folder = kernels::folder(image.level, kernel)?;
        if image.save {
            // The VM's own option. It writes the image when the program exits.
            cmd.arg("--snapshot-kind=app-jit")
                .arg(format!("--snapshot={}", folder.join("data").display()));
            fs::write(folder.join("code"), "unused")?;
        }
        cmd.arg(match image {
            Image {
                save: false,
                level: kernels::KERNEL,
            }
            | Image { save: true, .. } => {
                kernels::joined(lab, if project { kernel } else { "framework" })?
            }
            _ => folder.join("data"),
        });
        Self::environment(&mut cmd, app);
        system::beside(&mut cmd, Path::new(library))?;
        cmd.env("FUSE_UI", library)
            .env("FUSE_ICU", system::engine(&sdk)?.join("icudtl.dat"));
        if !project && !image.save {
            cmd.env("FUSE_PROJECT", lab.join(format!("{kernel}.part")));
        }
        Ok(cmd)
    }
    fn launch_kernel(route: Option<&str>, kernel: &str, level: u8, official: bool) -> Result<Self> {
        ensure!(
            level == kernels::KERNEL || route.is_some() && custom(),
            "AppJIT requires strict custom tester"
        );
        let image = Image { level, save: false };
        let mut cmd = Self::command(route.is_some(), kernel, official, image)?;
        if let Some(r) = route {
            cmd.env("FUSE_ROUTE", r);
        } else {
            cmd.stdout(Stdio::piped());
        }
        Ok(Self(cmd.spawn()?, None))
    }
    fn ready(&mut self) -> Result<()> {
        let mut out = BufReader::new(self.0.stdout.take().context("stdout")?);
        let mut line = String::new();
        while out.read_line(&mut line)? != 0 {
            if line.trim() == "FUSE_READY" {
                let (send, receive) = std::sync::mpsc::channel();
                self.1 = Some(receive);
                thread::spawn(move || {
                    for line in out.lines().map_while(Result::ok) {
                        if let Some(s) = line.strip_prefix("FUSE_EXIT ") {
                            if send.send(s.parse().expect("exit index")).is_err() {
                                break;
                            }
                        } else {
                            println!("{line}");
                        }
                    }
                });
                return Ok(());
            }
            print!("{line}");
            line.clear();
        }
        bail!("worker exited before FUSE_READY")
    }
}

#[derive(Clone, Copy, PartialEq)]
enum Engine {
    Configured,
    /// The configured engine, whose failures are not final.
    Trial,
    Official,
}

struct Run {
    report: Mutex<Report>,
    start: Instant,
    next_id: AtomicUsize,
    next_file: AtomicUsize,
    /// Reported cases, hooks aside.
    cases: AtomicUsize,
    settings: config::Settings,
    paths: Vec<String>,
    indices: Vec<usize>,
    kernels: Vec<&'static str>,
    quiet: bool,
    /// The best verified image so far. Suites started earlier run without it.
    image: std::sync::atomic::AtomicU8,
    /// Suites that start from the image of the project whatever `image` says.
    old: std::collections::HashMap<usize, usize>,
}

enum Socket {
    Web(Box<WebSocket<TcpStream>>, Option<fallback::Watch>),
    #[cfg(test)]
    Native(BufReader<Pipe>),
}
impl Socket {
    fn read(&mut self) -> Result<Message> {
        match self {
            Self::Web(ws, None) => Ok(ws.read()?),
            Self::Web(ws, Some(watch)) => watch.read(ws),
            #[cfg(test)]
            Self::Native(pipe) => {
                let mut line = String::new();
                ensure!(
                    pipe.read_line(&mut line)? > 0 && line.ends_with('\n'),
                    "engine disconnected"
                );
                Ok(Message::text(line))
            }
        }
    }
    /// How long the next answer may take.
    fn limit(&mut self, limit: Option<Duration>) -> Result<()> {
        match self {
            Self::Web(_, Some(watch)) => watch.limit = limit,
            Self::Web(ws, None) => ws.get_ref().set_read_timeout(limit)?,
            #[cfg(test)]
            Self::Native(_) => {}
        }
        Ok(())
    }
    fn finish(&mut self) -> Result<()> {
        match self {
            Self::Web(ws, _) => {
                ws.get_ref()
                    .set_read_timeout(Some(Duration::from_secs(40)))?;
                ws.close(Some(CloseFrame {
                    code: CloseCode::Normal,
                    reason: "".into(),
                }))?;
                match ws.read() {
                    Ok(Message::Close(_)) | Err(tungstenite::Error::ConnectionClosed) => {}
                    other => bail!("unexpected late message or incomplete close: {other:?}"),
                }
            }
            #[cfg(test)]
            Self::Native(pipe) => {
                let mut line = String::new();
                pipe.read_line(&mut line)?;
                ensure!(line == "done\n", "incomplete close: {line:?}");
                pipe.get_mut().write_all(b"stop\n")?;
            }
        }
        Ok(())
    }
}
fn connect(listener: &TcpListener, token: &str, mut child: Option<&mut Worker>) -> Result<Socket> {
    listener.set_nonblocking(true)?;
    let deadline = Instant::now() + Duration::from_secs(45);
    let (stream, _) = loop {
        match listener.accept() {
            Ok(pair) => break pair,
            Err(e) if e.kind() == std::io::ErrorKind::WouldBlock && Instant::now() < deadline => {
                if let Some(worker) = child.as_deref_mut()
                    && let Some(status) = worker.0.try_wait()?
                {
                    bail!("host exited before connecting: {status}");
                }
                thread::sleep(Duration::from_millis(2))
            }
            Err(e) => return Err(e).context("tester did not connect"),
        }
    };
    stream.set_nonblocking(false)?;
    stream.set_nodelay(true)?;
    stream.set_read_timeout(Some(Duration::from_secs(40)))?;
    stream.set_write_timeout(Some(Duration::from_secs(5)))?;
    let socket = accept_hdr(stream, |req: &Request, response: Response| {
        if req.uri().path().strip_prefix('/') == Some(token) {
            Ok(response)
        } else {
            Err(tungstenite::http::Response::builder()
                .status(403)
                .body(None)
                .unwrap())
        }
    })
    .map_err(|_| anyhow::anyhow!("handshake failed"))?;
    Ok(Socket::Web(Box::new(socket), None))
}

fn send(socket: &mut Socket, frame: Value) -> Result<()> {
    match socket {
        Socket::Web(ws, _) => ws.send(Message::text(frame.to_string()))?,
        #[cfg(test)]
        Socket::Native(pipe) => writeln!(pipe.get_mut(), "{frame}")?,
    }
    Ok(())
}
fn receive(socket: &mut Socket, id: u64) -> Result<Value> {
    loop {
        let text = socket.read()?.into_text()?;
        let (channel, msg): (u64, Value) = serde_json::from_str(&text)?;
        if channel == 0 && msg["type"] == "print" {
            println!("{}", msg["line"].as_str().unwrap_or_default());
            continue;
        }
        ensure!(channel == id, "unexpected message or late error: {msg}");
        return Ok(msg);
    }
}

/// The first message of package:test to a suite.
fn initial(path: &str, loaded: &config::Loaded, settings: &config::Settings) -> Value {
    json!([0,{"type":"initial","platform":{"runtime":"vm","compiler":"kernel","os":system::NAME,"inGoogle":false},
        "metadata":loaded.metadata,"asciiGlyphs":cfg!(windows),"path":path,"collectTraces":true,"noRetry":false,
        "foldTraceExcept":settings.fold_except,"foldTraceOnly":settings.fold_only,
        "allowDuplicateTestNames":loaded.duplicates,"ignoreTimeouts":false,"platformVariables":["vm"]}])
}

/// One file on its way through `Engine._runGroup`.
struct Suite<'a> {
    run: &'a Run,
    socket: &'a mut Socket,
    index: usize,
    path: &'a str,
    run_skipped: bool,
    channels: u64,
    /// Real time is scarce on a busy machine. Only the test itself may end the last try.
    patience: u32,
}
impl Suite<'_> {
    /// Whether the tag options leave anything of this entry.
    fn keeps(&self, entry: &Value) -> bool {
        match entry["entries"].as_array() {
            Some(entries) => entries.is_empty() || entries.iter().any(|e| self.keeps(e)),
            // The process marks those with another name. See `mark` in framework.dart.in.
            None => entry["unnamed"].is_null() && self.run.settings.selects(&entry["metadata"]),
        }
    }
    fn skips(&self, entry: &Value) -> bool {
        !self.run_skipped && entry["metadata"]["skip"] == true
    }
    fn group(&mut self, group: &Value) -> Result<bool> {
        let hooks = !self.skips(group);
        let mut ok = true;
        if hooks && !group["setUpAll"].is_null() {
            ok = self.test(&group["setUpAll"], true)?;
        }
        if ok {
            for entry in group["entries"].as_array().context("group entries")? {
                if !self.keeps(entry) {
                    continue;
                }
                ok &= match entry["type"].as_str() {
                    Some("group") => self.group(entry)?,
                    Some("test") if self.skips(entry) => {
                        let reason = entry["metadata"]["skipReason"].as_str();
                        let name = entry["name"].as_str().context("test name")?;
                        self.run.skipped(self.index, name, reason)?
                    }
                    Some("test") => self.test(entry, false)?,
                    _ => bail!("unknown declaration"),
                };
            }
        }
        // Even after a failed setUpAll.
        if hooks && !group["tearDownAll"].is_null() {
            ok &= self.test(&group["tearDownAll"], true)?;
        }
        Ok(ok)
    }
    fn test(&mut self, test: &Value, hook: bool) -> Result<bool> {
        let (run, path) = (self.run, self.path);
        let name = test["name"].as_str().context("test name")?;
        let id = run.begin(self.index, name)?;
        // The suite ends the test itself. This only notices that it can not.
        let limit = config::limit(&test["metadata"]);
        if !run.quiet {
            let limit = limit.map(|l| (l + Duration::from_secs(10)) * self.patience);
            self.socket.limit(limit)?;
        }
        let retries = test["metadata"]["retry"].as_u64().unwrap_or(0) > 0;
        // stream_channel: locally allocated channels send odd ids and receive even ids.
        let remote = test["channel"].as_u64().context("test channel")?;
        let local = self.channels;
        self.channels += 2;
        send(
            self.socket,
            json!([remote+1,{"command":"run","channel":local}]),
        )?;
        let mut complete = false;
        let mut result = String::new();
        let mut error = false;
        loop {
            let msg = receive(self.socket, local + 1)?;
            match msg["type"].as_str() {
                Some("state-change") => {
                    complete = msg["status"] == "complete";
                    result = msg["result"].as_str().context("result")?.into();
                }
                Some("error") => {
                    if !run.quiet {
                        note!("ERROR {path}: {name}: {}", msg["error"]);
                    }
                    run.record(json!({"type":"error","testID":id,"error":msg["error"]}))?;
                    error = true;
                }
                Some("message") => {
                    run.record(json!({"type":"print","testID":id,"message":msg["text"]}))?
                }
                Some("complete") => break,
                _ => bail!("unexpected test event: {msg}"),
            }
        }
        ensure!(complete, "missing final state");
        // Only an earlier try of the same test may have failed.
        let ok = matches!(&*result, "success" | "skipped");
        ensure!(!(ok && error) || retries, "error in a test that passed");
        run.end(id, &result, hook && ok)?;
        Ok(ok)
    }
}

impl Run {
    fn raise(&self, level: u8) {
        self.image
            .fetch_max(level, std::sync::atomic::Ordering::Release);
    }
    fn record(&self, mut event: Value) -> Result<()> {
        event["time"] = json!(self.start.elapsed().as_millis());
        // Training runs while the events of a real suite are held. Never mix them.
        let event = match self.quiet {
            true => event,
            false => match fallback::hold(event) {
                Some(event) => event,
                None => return Ok(()),
            },
        };
        self.report.lock().unwrap().write(&event)
    }

    fn begin(&self, suite: usize, name: &str) -> Result<usize> {
        let id = self.next_id.fetch_add(1, Relaxed);
        self.record(json!({"type":"testStart","test":{"id":id,"suiteID":suite,"name":name}}))?;
        Ok(id)
    }
    fn end(&self, id: usize, result: &str, hidden: bool) -> Result<()> {
        if !hidden {
            self.cases.fetch_add(1, Relaxed);
        }
        let skipped = result == "skipped";
        let result = if skipped { "success" } else { result };
        self.record(
            json!({"type":"testDone","testID":id,"result":result,"skipped":skipped,"hidden":hidden}),
        )
    }
    fn skipped(&self, suite: usize, name: &str, reason: Option<&str>) -> Result<bool> {
        let id = self.begin(suite, name)?;
        if let Some(reason) = reason {
            self.record(json!({"type":"print","testID":id,"messageType":"skip","message":format!("Skip: {reason}")}))?;
        }
        self.end(id, "skipped", false)?;
        Ok(true)
    }
    /// A file that its own annotations or dart_test.yaml skip as a whole.
    fn skipped_file(&self, path: &str, reason: Option<&str>) -> Result<bool> {
        let id = self.next_id.fetch_add(1, Relaxed);
        self.record(json!({"type":"suite","suite":{"id":id,"path":path,"platform":"vm"}}))?;
        self.skipped(id, "(suite)", reason)
    }
    /// A file that did not load, or whose process did not reach its end.
    fn broken(&self, suite: usize, path: &str, error: &Value) -> Result<bool> {
        let id = self.begin(suite, &format!("loading {path}"))?;
        if !self.quiet {
            note!("ERROR {path}: {error}");
        }
        self.record(json!({"type":"error","testID":id,"error":error}))?;
        self.end(id, "error", false)?;
        Ok(false)
    }

    fn suite(&self, socket: &mut Socket, index: usize, engine: Engine) -> Result<bool> {
        let path = &self.paths[index];
        self.record(json!({"type":"suite","suite":{"id":index,"path":path,"platform":"vm"}}))?;
        let default;
        let loaded = match self.settings.suites.get(index) {
            Some(loaded) => loaded,
            None => {
                default = config::Loaded::default();
                &default
            }
        };
        if let Socket::Web(_, Some(watch)) = socket {
            watch.waits = loaded.waits;
        }
        let patience = if engine == Engine::Official { 10 } else { 1 };
        if !self.quiet {
            socket.limit(Some(Duration::from_secs(40) * patience))?;
        }
        send(socket, initial(path, loaded, &self.settings))?;
        let reply = receive(socket, 0)?;
        if matches!(reply["type"].as_str(), Some("error" | "loadException")) {
            let error = if reply["type"] == "error" {
                &reply["error"]
            } else {
                &reply["message"]
            };
            return self.broken(index, path, error);
        }
        ensure!(reply["type"] == "success", "loading {path}: {reply}");
        let mut suite = Suite {
            run: self,
            socket,
            index,
            path,
            run_skipped: loaded.run_skipped,
            channels: 1,
            patience,
        };
        let root = &reply["root"];
        let success = !suite.keeps(root) || suite.group(root)?;
        if env::var("FUSE_HOST").as_deref() == Ok("resident") {
            send(socket, json!([0,{"type":"close"}]))?;
        }
        socket.finish()?;
        Ok(success)
    }

    fn lane(
        &self,
        mut pool: Option<&mut Worker>,
        local: Option<&[usize]>,
        policy: &str,
        isolated: Option<&std::collections::HashSet<usize>>,
    ) -> Result<bool> {
        let mut assigned = local.unwrap_or_default().iter();
        let listener = TcpListener::bind("127.0.0.1:0")?;
        let mut success = true;
        loop {
            let idx = match local {
                Some(_) => assigned.next(),
                None => self.indices.get(self.next_file.fetch_add(1, Relaxed)),
            };
            let Some(&idx) = idx else {
                break;
            };
            let path = &self.paths[idx];
            let dedicated = match policy {
                "hybrid" => fs::read_to_string(path)?.contains(".runAsync("),
                "offline" => path.ends_with("/workout_offline_test.dart"),
                "guard" => {
                    path.ends_with("/workout_offline_test.dart")
                        || path.ends_with("/workout_share_view_test.dart")
                }
                "all" => false,
                "standalone" => isolated.context("isolation plan")?.contains(&idx),
                _ => bail!("unknown worker policy"),
            };
            let mut once = |engine| {
                self.attempt(
                    idx,
                    engine,
                    &listener,
                    if dedicated { None } else { pool.as_deref_mut() },
                    local.is_some() || isolated.is_some(),
                )
            };
            success &= if dedicated && fallback::enabled() {
                self.with_fallback(idx, path, &mut once)?
            } else {
                once(Engine::Configured)?
            };
        }
        Ok(success)
    }

    /// Runs one file in the process that then becomes the image of the others.
    fn train(&self, index: usize, training: &kernels::Training) -> Result<bool> {
        let listener = TcpListener::bind("127.0.0.1:0")?;
        let mut once = |engine| match engine {
            Engine::Official => self.attempt(index, engine, &listener, None, true),
            _ => training.run(self, engine),
        };
        match fallback::enabled() {
            true => self.with_fallback(index, &self.paths[index], &mut once),
            false => once(Engine::Configured),
        }
    }

    /// Runs one file in its own process or in the given worker.
    fn attempt(
        &self,
        idx: usize,
        engine: Engine,
        listener: &TcpListener,
        mut pool: Option<&mut Worker>,
        logged: bool,
    ) -> Result<bool> {
        let path = &self.paths[idx];
        let token = format!("{:032x}", rand::random::<u128>());
        let (level, place) = match (engine, self.old.get(&idx)) {
            (Engine::Official, _) => (kernels::KERNEL, idx),
            (_, Some(place)) => (kernels::PROJECT, *place),
            _ => (self.image.load(std::sync::atomic::Ordering::Acquire), idx),
        };
        let route = format!("{place}:{}:{token}", listener.local_addr()?.port());
        let mut child;
        let pid = if pool.is_none() {
            let kernel = self.kernels.get(idx).copied().unwrap_or("worker");
            child = Some(Worker::launch_kernel(
                Some(&route),
                kernel,
                level,
                engine == Engine::Official,
            )?);
            child.as_ref().unwrap().0.id()
        } else {
            child = None;
            let worker = pool.as_deref_mut().unwrap();
            writeln!(worker.0.stdin.as_mut().context("stdin")?, "{route}")?;
            worker.0.id()
        };
        fallback::started(pid);
        // A single write prevents the progress stream splitting this record.
        note!("ASSIGN {pid} {idx} {path}");
        let mut socket = connect(listener, &token, child.as_mut())?;
        if engine == Engine::Trial {
            fallback::watch(&mut socket, pid)?;
        }
        let success = self
            .suite(&mut socket, idx, engine)
            .with_context(|| path.clone())?;
        if let Some(mut child) = child {
            // The tester may remain alive after the reporter closes. Reap it before
            // handing this slot to the next file. Never acknowledge a failed wait.
            if let Some(status) = child.0.try_wait()? {
                ensure!(status.success(), "tester failed at shutdown: {status}");
            } else {
                child.0.kill()?;
                let status = child.0.wait()?;
                ensure!(system::stopped(status), "tester crashed: {status}");
            }
        }
        if logged {
            if pool.is_none() {
                note!("REAP {pid} {idx}");
            } else {
                let exited = pool
                    .as_deref()
                    .context("missing worker")?
                    .1
                    .as_ref()
                    .context("receiver")?
                    .recv_timeout(Duration::from_secs(12))?;
                ensure!(exited == idx, "wrong isolate exit");
                note!("EXIT {pid} {idx}");
            }
        }
        Ok(success)
    }
}

fn main() -> Result<ExitCode> {
    let mut args = env::args().skip(1);
    let first = args.next().context("usage: fuse-test test")?;
    if first == "--compiler" {
        return compiler::serve(args);
    }
    if first == "test" {
        return standalone::test(args.collect());
    }
    if first == "--standalone" {
        return standalone::run(args.collect(), false);
    }
    bail!("usage: fuse-test test")
}

#[cfg(all(test, unix))]
mod tests {
    use super::*;

    #[test]
    fn hooks_skips_retries_and_tags_follow_the_engine_of_package_test() -> Result<()> {
        let (host, peer) = Pipe::pair()?;
        let test = |name: &str, channel: u64, more: Value| {
            let mut out = json!({"type":"test","name":name,"channel":channel,
                "metadata":{"timeout":{"duration":null,"scaleFactor":1},"tags":[]}});
            for (key, value) in more.as_object().unwrap() {
                out["metadata"][key] = value.clone();
            }
            out
        };
        let none = json!({});
        let skip = json!({"skip":true});
        let root = json!({"type":"group","metadata":{},"setUpAll":test("before",3,none.clone()),"entries":[
            test("same",5,none.clone()), test("same",7,json!({"retry":1})),
            test("skipped",9,skip.clone()), test("slow",11,json!({"tags":["slow"]})),
            {"type":"group","metadata":skip,"setUpAll":test("no",13,none.clone()),
                "entries":[test("inner",15,skip.clone())]},
            {"type":"group","metadata":{},"setUpAll":test("bad",17,none.clone()),
                "tearDownAll":test("after bad",19,none.clone()),"entries":[test("never",21,none.clone())]},
            {"type":"group","metadata":{},"setUpAll":test("no",23,none.clone()),
                "entries":[test("slow",25,json!({"tags":["slow"]}))]}],
            "tearDownAll":test("after",27,none)});
        // The suite: every test passes but 7, which passes in its second try, and 17.
        let suite = thread::spawn(move || {
            let mut writer = peer.try_clone().unwrap();
            let mut ran = vec![];
            for line in BufReader::new(peer).lines().map_while(Result::ok) {
                let (remote, msg): (u64, Value) = match serde_json::from_str(&line) {
                    Ok(message) => message,
                    Err(_) => break,
                };
                let channel = msg["channel"].as_u64().unwrap();
                let (remote, reply) = (remote - 1, channel + 1);
                let mut say = |msg: Value| writeln!(writer, "{}", json!([reply, msg])).unwrap();
                ran.push(remote);
                if remote == 7 || remote == 17 {
                    say(json!({"type":"state-change","status":"complete","result":"failure"}));
                    say(json!({"type":"error","error":"x"}));
                }
                if remote != 17 {
                    say(json!({"type":"state-change","status":"complete","result":"success"}));
                }
                say(json!({"type":"complete"}));
            }
            ran
        });
        let file = env::temp_dir().join(format!("fuse-events-{:032x}", rand::random::<u128>()));
        let options = config::Options::take(&mut vec!["--exclude-tags=slow".into()]);
        let run = Run {
            report: Mutex::new(Report::new(&file, false)?),
            start: Instant::now(),
            next_id: AtomicUsize::new(1),
            next_file: AtomicUsize::new(0),
            cases: AtomicUsize::new(0),
            settings: config::Config::read(Path::new("/nowhere"), &options)?.settings(vec![]),
            paths: vec![],
            indices: vec![],
            kernels: vec![],
            quiet: true,
            image: kernels::KERNEL.into(),
            old: Default::default(),
        };
        let mut socket = Socket::Native(BufReader::new(host));
        fallback::HELD.set(Some(vec![])); // As while a suite of the image is running.
        let ok = Suite {
            run: &run,
            socket: &mut socket,
            index: 0,
            path: "x",
            run_skipped: false,
            channels: 1,
            patience: 1,
        }
        .group(&root)?;
        assert_eq!(fallback::HELD.take(), Some(vec![]));
        drop(socket);
        assert!(!ok);
        assert_eq!(suite.join().unwrap(), [3, 5, 7, 17, 19, 27]);
        let mut names = std::collections::HashMap::new();
        let mut done = vec![];
        for line in fs::read_to_string(&file)?.lines() {
            let e: Value = serde_json::from_str(line)?;
            if e["type"] == "testStart" {
                names.insert(e["test"]["id"].as_u64(), e["test"]["name"].clone());
            } else if e["type"] == "testDone" {
                let name = names[&e["testID"].as_u64()].as_str().unwrap().to_owned();
                let word = |b: &str| b.to_owned();
                done.push((
                    name,
                    match (e["skipped"] == true, e["hidden"] == true) {
                        (true, _) => word("skipped"),
                        (_, true) => word("hidden"),
                        _ => word(e["result"].as_str().unwrap()),
                    },
                ));
            }
        }
        let done: Vec<_> = done.iter().map(|(a, b)| (&**a, &**b)).collect();
        assert_eq!(
            done,
            [
                ("before", "hidden"),
                ("same", "success"),
                ("same", "success"),
                ("skipped", "skipped"),
                ("inner", "skipped"),
                ("bad", "failure"),
                ("after bad", "hidden"),
                ("after", "hidden"),
            ]
        );
        fs::remove_file(file)?;
        Ok(())
    }
}

#[cfg(all(test, unix))]
mod channel_tests {
    use super::*;

    fn pair() -> (Socket, Pipe) {
        let (host, peer) = Pipe::pair().unwrap();
        for stream in [&host, &peer] {
            stream
                .set_read_timeout(Some(Duration::from_secs(1)))
                .unwrap();
        }
        (Socket::Native(BufReader::new(host)), peer)
    }

    #[test]
    fn native_channel_preserves_boundaries_and_requires_finish() -> Result<()> {
        let (mut socket, mut peer) = pair();
        let event = json!({"type":"message","text":"á\nβ"});
        writeln!(peer, "{}", json!([2, event]))?;
        peer.write_all(b"done\n")?;
        assert_eq!(receive(&mut socket, 2)?, event);
        socket.finish()?;
        let mut line = String::new();
        BufReader::new(peer).read_line(&mut line)?;
        assert_eq!(line, "stop\n");
        Ok(())
    }

    #[test]
    fn native_channel_rejects_truncation_and_unexpected_events() -> Result<()> {
        for data in ["", "[2,{}]", "[4,{}]\n", "done\n", "broken\n"] {
            let (mut socket, mut peer) = pair();
            peer.write_all(data.as_bytes())?;
            drop(peer);
            assert!(receive(&mut socket, 2).is_err());
        }
        let (mut socket, mut peer) = pair();
        peer.write_all(b"[2,{\"type\":\"error\"}]\ndone\n")?;
        assert!(socket.finish().is_err());
        Ok(())
    }
}
