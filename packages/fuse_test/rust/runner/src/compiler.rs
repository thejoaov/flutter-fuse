//! The frontend server of Flutter, kept between runs. After an edit, loading Flutter
//! into a new compiler takes far longer than compiling what changed.
//!
//! `fuse-test --compiler COMMAND...` holds one server and answers one run at a time on
//! 127.0.0.1. It ends when unused, or when a run of any project started another one.
use super::*;
use std::{collections::BTreeMap, net::Shutdown, time::SystemTime};

/// How long an unused compiler keeps its memory, about 400 MB.
const IDLE: Duration = Duration::from_secs(15 * 60);

/// Errors in the sources, as the compiler prints them.
#[derive(Debug)]
pub struct Broken(pub String);
impl std::fmt::Display for Broken {
    fn fmt(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
        write!(f, "compilation failed:\n{}", self.0)
    }
}
impl std::error::Error for Broken {}

/// What tells one version of a file from another. `None` never equals a later one.
fn version(path: &Path) -> Option<(u64, SystemTime)> {
    let data = path.metadata().ok()?;
    Some((data.len(), data.modified().ok()?))
}

/// The frontend server, in the protocol that `flutter test` uses with it.
struct Frontend {
    input: std::process::ChildStdin,
    output: BufReader<std::process::ChildStdout>,
    /// The first program is Flutter, and the only one that is accepted.
    programs: usize,
    /// Sources since the accepted answer, as they were when it read them.
    sources: BTreeMap<String, Option<(u64, SystemTime)>>,
}
impl Frontend {
    fn line(&mut self) -> Result<String> {
        let mut line = String::new();
        ensure!(
            self.output.read_line(&mut line)? > 0,
            "the compiler stopped"
        );
        line.truncate(line.trim_end().len());
        Ok(line)
    }
    /// Everything that the accepted answer lacks: a kernel, and the sources in it.
    fn compile(&mut self, program: &str) -> Result<Value> {
        let since = SystemTime::now();
        self.programs += 1;
        if self.programs == 2 {
            self.sources.clear();
            writeln!(self.input, "accept")?;
        }
        if self.programs > 1 {
            writeln!(self.input, "recompile {program} fuse")?;
            for (uri, old) in &mut self.sources {
                let now = version(&system::path_of(uri)?);
                if now.is_none() || now != *old {
                    writeln!(self.input, "{uri}")?;
                    *old = now;
                }
            }
            writeln!(self.input, "fuse")?;
        } else {
            writeln!(self.input, "compile {program}")?;
        }
        let mark = loop {
            if let Some(mark) = self.line()?.strip_prefix("result ") {
                break mark.to_owned();
            }
        };
        let (mut errors, mut marks) = (vec![], 0);
        let (file, count) = loop {
            let line = self.line()?;
            if let Some(rest) = line.strip_prefix(&mark) {
                marks += 1;
                // The first empty mark is between the messages and the sources.
                match rest.trim_start().rsplit_once(' ') {
                    Some((file, count)) => break (file.to_owned(), count.to_owned()),
                    None if marks == 1 => {}
                    None => break (String::new(), "?".into()),
                }
            } else if marks == 0 {
                errors.push(line);
            } else if let Some(uri) = line.strip_prefix('+') {
                // One saved meanwhile may be newer than what the compiler read.
                let now = version(&system::path_of(uri)?).filter(|(_, time)| *time <= since);
                self.sources.insert(uri.into(), now);
            } else if let Some(uri) = line.strip_prefix('-') {
                self.sources.remove(uri);
            }
        };
        if count != "0" {
            // Not `reject`: that compiles the same again and drops what it had compiled.
            // The next answer holds this one as well, with what was fixed in it.
            return Ok(json!({"broken": errors.join("\n")}));
        }
        // The compiler still names files that were deleted, though nothing imports them.
        let mut sources = vec![];
        for uri in self.sources.keys() {
            if system::path_of(uri)?.exists() {
                sources.push(uri);
            }
        }
        Ok(json!({"kernel": file, "sources": sources}))
    }
}

pub fn serve(mut args: impl Iterator<Item = String>) -> Result<ExitCode> {
    let token = env::var("FUSE_TOKEN")?;
    let listener = TcpListener::bind("127.0.0.1:0")?;
    let mut child = Command::new(args.next().context("command")?)
        .args(args)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()?;
    let mut frontend = Frontend {
        input: child.stdin.take().context("stdin")?,
        output: BufReader::new(child.stdout.take().context("stdout")?),
        programs: 0,
        sources: BTreeMap::new(),
    };
    println!("{}", listener.local_addr()?.port());
    // When the last run ended, or nothing during one.
    let free = std::sync::Arc::new(Mutex::new(Some(Instant::now())));
    let watched = free.clone();
    thread::spawn(move || {
        loop {
            thread::sleep(Duration::from_secs(5));
            let Some(since) = *watched.lock().unwrap() else {
                continue;
            };
            let current = saved().is_some_and(|(_, _, mine)| mine == token);
            if since.elapsed() > IDLE || since.elapsed() > Duration::from_secs(5) && !current {
                let _ = child.kill();
                std::process::exit(0);
            }
        }
    });
    let token = env::var("FUSE_TOKEN")?;
    for stream in listener.incoming() {
        *free.lock().unwrap() = None;
        // A run that goes away, whatever the reason, does not take the compiler along.
        let _ = answer(stream?, &token, &mut frontend);
        *free.lock().unwrap() = Some(Instant::now());
    }
    Ok(ExitCode::SUCCESS)
}
fn answer(mut stream: TcpStream, token: &str, frontend: &mut Frontend) -> Result<()> {
    stream.set_nodelay(true)?;
    stream.set_read_timeout(Some(Duration::from_secs(5)))?;
    let mut lines = BufReader::new(stream.try_clone()?).lines();
    ensure!(lines.next().context("token")?? == token, "token");
    writeln!(stream, "ready")?;
    stream.set_read_timeout(None)?;
    for line in lines {
        match frontend.compile(&line?) {
            Ok(answer) => writeln!(stream, "{answer}")?,
            Err(e) => {
                writeln!(stream, "{}", json!({"stopped": format!("{e:#}")}))?;
                // Its state is unknown now. The next run starts another one.
                std::process::exit(1);
            }
        }
    }
    Ok(())
}

/// Names the only compiler that stays. More would fill the memory of a small machine.
fn place() -> Option<PathBuf> {
    // A build server should not find a process left over from a job.
    if env::var_os("CI").is_some() {
        return None;
    }
    let home = match cfg!(windows) {
        true => PathBuf::from(env::var_os("LOCALAPPDATA")?),
        false => PathBuf::from(env::var_os("HOME")?).join(".cache"),
    };
    Some(home.join("fuse").join("compiler.json"))
}
/// What it was started for, its port and its token.
fn saved() -> Option<(String, u16, String)> {
    serde_json::from_slice(&fs::read(place()?).ok()?).ok()
}

/// The connection of this run, and whether the options turned out to be wrong.
static CURRENT: Mutex<(bool, Option<TcpStream>)> = Mutex::new((false, None));
pub fn cancel(wrong: bool) {
    let mut current = CURRENT.lock().unwrap();
    current.0 = wrong;
    if let (true, Some(stream)) = (wrong, &current.1) {
        let _ = stream.shutdown(Shutdown::Both);
    }
}

pub struct Client {
    stream: BufReader<TcpStream>,
    port: u16,
    token: String,
}
/// `CURRENT` holds the connection as well, and the compiler answers one at a time.
impl Drop for Client {
    fn drop(&mut self) {
        let _ = self.stream.get_ref().shutdown(Shutdown::Both);
    }
}
impl Client {
    fn connect(port: u16, token: String) -> Result<Self> {
        let mut stream = TcpStream::connect(("127.0.0.1", port))?;
        stream.set_nodelay(true)?;
        writeln!(stream, "{token}")?;
        // Another program may have the port by now.
        stream.set_read_timeout(Some(Duration::from_secs(5)))?;
        let mut current = CURRENT.lock().unwrap();
        ensure!(!current.0, "these compiler options are wrong");
        current.1 = Some(stream.try_clone()?);
        let mut stream = BufReader::new(stream);
        let mut line = String::new();
        stream.read_line(&mut line)?;
        ensure!(line == "ready\n", "not the compiler");
        stream.get_ref().set_read_timeout(None)?;
        Ok(Self {
            stream,
            port,
            token,
        })
    }
    pub fn again(key: &str) -> Option<Self> {
        let (old, port, token) = saved()?;
        if old != key {
            return None;
        }
        Self::connect(port, token).ok()
    }
    pub fn start(command: &Command) -> Result<Self> {
        let token = format!("{:032x}", rand::random::<u128>());
        let mut server = Command::new(env::current_exe()?);
        server
            .arg("--compiler")
            .arg(command.get_program())
            .args(command.get_args())
            .env("FUSE_TOKEN", &token)
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null());
        system::detach(&mut server);
        let mut port = String::new();
        let output = server.spawn()?.stdout.take().context("stdout")?;
        BufReader::new(output).read_line(&mut port)?;
        Self::connect(port.trim().parse().context("no compiler")?, token)
    }
    /// Lets later runs find it, for as long as `key` is what they need.
    pub fn keep(&self, key: &str) -> Result<()> {
        let Some(place) = place() else {
            return Ok(());
        };
        fs::create_dir_all(place.parent().context("folder")?)?;
        let part = place.with_extension(self.port.to_string());
        serde_json::to_writer(system::private(&part)?, &(key, self.port, &self.token))?;
        Ok(fs::rename(part, place)?)
    }
    /// The kernel of a program, and the sources read. All but the first program of a
    /// compiler leave out what the first one holds.
    pub fn compile(&mut self, program: &Path) -> Result<(PathBuf, Vec<String>)> {
        let uri = system::uri(program.to_str().context("path")?)?;
        writeln!(self.stream.get_mut(), "{uri}")?;
        let mut line = String::new();
        self.stream.read_line(&mut line)?;
        let answer: Value = serde_json::from_str(&line).context("the compiler stopped")?;
        if let Some(errors) = answer["broken"].as_str() {
            return Err(Broken(errors.into()).into());
        }
        let kernel = answer["kernel"]
            .as_str()
            .with_context(|| format!("the compiler stopped: {answer}"))?;
        Ok((
            kernel.into(),
            serde_json::from_value(answer["sources"].clone())?,
        ))
    }
}
