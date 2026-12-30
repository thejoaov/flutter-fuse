//! FUSE_FALLBACK=1: a file that does not pass on the configured engine runs again
//! on the official flutter_tester, whose verdict is final. Nothing from the
//! discarded attempt reaches the report.
use crate::*;
use std::{
    cell::{Cell, RefCell},
    io::ErrorKind::{TimedOut, WouldBlock},
};

thread_local! {
    pub static HELD: RefCell<Option<Vec<Value>>> = const { RefCell::new(None) };
    static PID: Cell<u32> = const { Cell::new(0) };
}

/// Files and folders that fuse_test.yaml leaves to the official engine.
pub static LISTED: std::sync::OnceLock<Vec<PathBuf>> = std::sync::OnceLock::new();

/// Whether this file starts on the official engine.
pub fn official(path: &str) -> Result<bool> {
    let listed = LISTED.get().into_iter().flatten();
    let listed = listed.into_iter().any(|p| Path::new(path).starts_with(p));
    Ok(listed || Known::new(path)?.contains())
}
pub fn enabled() -> bool {
    env::var("FUSE_FALLBACK").as_deref() == Ok("1")
}
/// Keeps an event while its attempt may still be discarded.
pub fn hold(event: Value) -> Option<Value> {
    HELD.with_borrow_mut(|held| match held {
        Some(events) => {
            events.push(event);
            None
        }
        None => Some(event),
    })
}
/// Tells a blocked process from a slow one by its CPU time.
pub struct Watch {
    pid: u32,
    cpu: u64,
    active: Instant,
    message: Instant,
    pub limit: Option<Duration>,
    /// Being idle proves nothing about this suite.
    pub waits: bool,
}
const TICK: Duration = Duration::from_millis(250);
const STALL: Duration = Duration::from_secs(3);
/// The latest process of this lane, named if its attempt is discarded.
pub fn started(pid: u32) {
    PID.set(pid);
}
pub fn watch(socket: &mut Socket, pid: u32) -> Result<()> {
    #[cfg_attr(not(test), allow(irrefutable_let_patterns))]
    if let Socket::Web(ws, watch) = socket
        && let Some(cpu) = system::cpu(pid)
    {
        ws.get_ref().set_read_timeout(Some(TICK))?;
        let now = Instant::now();
        *watch = Some(Watch {
            pid,
            cpu,
            active: now,
            message: now,
            limit: Some(Duration::from_secs(40)),
            waits: false,
        });
    }
    Ok(())
}
impl Watch {
    pub fn read(&mut self, ws: &mut WebSocket<TcpStream>) -> Result<Message> {
        self.active = Instant::now();
        self.message = self.active;
        loop {
            match ws.read() {
                Err(tungstenite::Error::Io(e)) if matches!(e.kind(), WouldBlock | TimedOut) => {}
                other => return Ok(other?),
            }
            // Up to 20 ms are background noise, not progress.
            let now = system::cpu(self.pid).context("process ended")?;
            if now > self.cpu + 20 {
                (self.cpu, self.active) = (now, Instant::now());
            }
            ensure!(
                self.waits || self.active.elapsed() < STALL,
                "stalled: no CPU used for {STALL:?}"
            );
            ensure!(
                self.limit.is_none_or(|l| self.message.elapsed() < l),
                "no reply for {:?}",
                self.limit
            );
        }
    }
}

/// Files that passed only on the official engine start there until someone edits them.
struct Known(Option<PathBuf>, String);
impl Known {
    fn new(path: &str) -> Result<Self> {
        let app = env::current_dir()?;
        let name = path
            .strip_prefix(app.to_str().context("app path")?)
            .unwrap_or(path)
            .trim_start_matches(['/', '\\']);
        let file = env::var_os("FUSE_DILL_CACHE").map(|p| PathBuf::from(p).join("official.txt"));
        let content = blake3::hash(&fs::read(path)?);
        Ok(Self(file, format!("{content} {name}")))
    }
    fn contains(&self) -> bool {
        let text = self.0.as_ref().and_then(|p| fs::read_to_string(p).ok());
        text.is_some_and(|t| t.lines().any(|l| l == self.1))
    }
    fn add(&self) -> Result<()> {
        if let Some(path) = &self.0 {
            let mut file = File::options().create(true).append(true).open(path)?;
            file.write_all(format!("{}\n", self.1).as_bytes())?;
        }
        Ok(())
    }
}

impl Run {
    /// The last try. Its failure is one of this file, and other files still run.
    fn official(
        &self,
        index: usize,
        path: &str,
        once: &mut dyn FnMut(Engine) -> Result<bool>,
    ) -> Result<bool> {
        HELD.set(Some(vec![]));
        let result = once(Engine::Official);
        let events = HELD.take().unwrap_or_default();
        match result {
            Ok(passed) => {
                let mut log = self.report.lock().unwrap();
                for event in events {
                    log.write(&event)?;
                }
                Ok(passed)
            }
            Err(e) => {
                self.record(
                    json!({"type":"suite","suite":{"id":index,"path":path,"platform":"vm"}}),
                )?;
                self.broken(index, path, &json!(format!("{e:#}")))
            }
        }
    }
    pub fn with_fallback(
        &self,
        index: usize,
        path: &str,
        once: &mut dyn FnMut(Engine) -> Result<bool>,
    ) -> Result<bool> {
        if official(path)? {
            note!("OFFICIAL {path}");
            return self.official(index, path, once);
        }
        HELD.set(Some(vec![]));
        let trial = once(Engine::Trial);
        let events = HELD.take().unwrap_or_default();
        let reason = match trial {
            Ok(true) => {
                let mut log = self.report.lock().unwrap();
                for event in events {
                    log.write(&event)?;
                }
                return Ok(true);
            }
            Ok(false) => "test failure".into(),
            Err(e) => e.root_cause().to_string(),
        };
        let pid = PID.get();
        note!("FALLBACK {pid} {path}: {reason}");
        let passed = self.official(index, path, once)?;
        if passed {
            Known::new(path)?.add()?;
        }
        Ok(passed)
    }
}
