//! What a run leaves behind: the events of `flutter test --file-reporter=json`, and
//! on the screen only failures, what the tests print, and the totals.
use super::*;
use std::{
    collections::{HashMap, HashSet},
    io::IsTerminal,
    sync::OnceLock,
};

/// Where notes about the runner itself go. By default to stderr.
pub static NOTES: OnceLock<File> = OnceLock::new();
/// A single write, so that lines of several threads do not mix.
pub fn note(line: std::fmt::Arguments) {
    let line = format!("{line}\n");
    let _ = match NOTES.get() {
        Some(mut file) => file.write_all(line.as_bytes()),
        None => std::io::stderr().write_all(line.as_bytes()),
    };
}
#[macro_export]
macro_rules! note {
    ($($text:tt)*) => { $crate::report::note(format_args!($($text)*)) };
}

pub struct Report {
    file: File,
    screen: Option<Screen>,
}
impl Report {
    pub fn new(path: &Path, shown: bool) -> Result<Self> {
        let screen = shown.then(|| Screen {
            app: env::current_dir().unwrap_or_default(),
            live: std::io::stdout().is_terminal(),
            ..Default::default()
        });
        let file = File::create_new(path).with_context(|| format!("create {}", path.display()))?;
        Ok(Self { file, screen })
    }
    pub fn write(&mut self, event: &Value) -> Result<()> {
        writeln!(self.file, "{event}")?;
        if let Some(screen) = &mut self.screen {
            let text = screen.show(event);
            let mut out = std::io::stdout().lock();
            out.write_all(text.as_bytes())?;
            out.flush()?;
        }
        Ok(())
    }
}

#[derive(Default)]
struct Screen {
    app: PathBuf,
    /// Whether someone is watching, who likes to see that it moves.
    live: bool,
    suites: HashMap<u64, String>,
    tests: HashMap<u64, String>,
    failed: Vec<String>,
    /// Many files may fail to load for the same reason.
    reasons: HashSet<String>,
    passed: usize,
    skipped: usize,
}
impl Screen {
    fn totals(&self) -> String {
        let mut out = format!("{} passed", self.passed);
        for (count, word) in [(self.failed.len(), "failed"), (self.skipped, "skipped")] {
            if count > 0 {
                out += &format!(", {count} {word}");
            }
        }
        out
    }
    fn show(&mut self, event: &Value) -> String {
        let id = |v: &Value| v.as_u64().unwrap_or(u64::MAX);
        let mut out = String::new();
        match event["type"].as_str() {
            Some("suite") => {
                let path = Path::new(event["suite"]["path"].as_str().unwrap_or_default());
                let short = path.strip_prefix(&self.app).unwrap_or(path);
                self.suites
                    .insert(id(&event["suite"]["id"]), short.display().to_string());
            }
            Some("testStart") => {
                let test = &event["test"];
                let suite = self.suites.get(&id(&test["suiteID"]));
                let name = test["name"].as_str().unwrap_or_default();
                let suite = suite.map_or("", String::as_str);
                let name = match name.strip_prefix("loading ") {
                    Some(path) if Path::new(path).ends_with(suite) => suite.to_owned(),
                    _ => format!("{suite}: {name}"),
                };
                self.tests.insert(id(&test["id"]), name);
            }
            Some("print") => out = format!("{}\n", event["message"].as_str().unwrap_or_default()),
            Some("error") => {
                let error = &event["error"];
                let text = error["toString"].as_str().or(error.as_str());
                let text = text.map_or_else(|| error.to_string(), String::from);
                let name = self.tests.get(&id(&event["testID"]));
                out = format!("\n✗ {}\n", name.map_or("", String::as_str));
                let reason = text.split_once('\n').map_or(&*text, |(_, rest)| rest);
                if error.is_object() || self.reasons.insert(reason.into()) {
                    let inner = [
                        "package:test_api/",
                        "package:stack_trace",
                        "dart:async",
                        "=====",
                    ];
                    let stack = error["stackChain"].as_str().unwrap_or_default().lines();
                    let stack = stack.filter(|l| {
                        !inner.iter().any(|i| l.starts_with(i)) && !l.contains("fuse_test/")
                    });
                    for line in text.trim_end().lines().chain(stack) {
                        out += &format!("  {line}\n");
                    }
                }
            }
            Some("testDone") => {
                let hidden = event["hidden"] == true;
                if event["result"] != "success" {
                    let name = self.tests.get(&id(&event["testID"]));
                    self.failed.push(name.cloned().unwrap_or_default());
                } else if event["skipped"] == true {
                    self.skipped += 1;
                } else if !hidden {
                    self.passed += 1;
                }
            }
            Some("done") => {
                for name in &self.failed {
                    out += &format!("\n✗ {name}");
                }
                let mark = if event["success"] == true {
                    "✓"
                } else {
                    "✗"
                };
                let seconds = event["time"].as_f64().unwrap_or(0.0) / 1000.0;
                out += &format!("\n{mark} {} in {seconds:.2} s\n", self.totals());
            }
            _ => {}
        }
        if self.live {
            let next = if event["type"] == "done" {
                String::new()
            } else {
                self.totals()
            };
            out = format!("\r\x1b[K{out}{next}");
        }
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn the_screen_shows_failures_prints_and_totals() {
        let mut screen = Screen {
            app: "/app".into(),
            ..Default::default()
        };
        let mut all = String::new();
        let load = "Failed to load \"/app/test/b\":\nwhy";
        for event in [
            json!({"type":"suite","suite":{"id":0,"path":"/app/test/a"}}),
            json!({"type":"suite","suite":{"id":1,"path":"/app/test/b"}}),
            json!({"type":"testStart","test":{"id":2,"suiteID":0,"name":"good"}}),
            json!({"type":"print","testID":2,"message":"hello"}),
            json!({"type":"testDone","testID":2,"result":"success","skipped":false,"hidden":false}),
            json!({"type":"testStart","test":{"id":3,"suiteID":0,"name":"bad"}}),
            json!({"type":"error","testID":3,"error":{"toString":"1 is not 2\n","stackChain":
                "test/a 3:1  main\ndart:async  x\npackage:test_api/y 1  z"}}),
            json!({"type":"testDone","testID":3,"result":"failure","skipped":false,"hidden":false}),
            json!({"type":"testStart","test":{"id":4,"suiteID":1,"name":"loading /app/test/b"}}),
            json!({"type":"error","testID":4,"error":load}),
            json!({"type":"error","testID":4,"error":load}),
            json!({"type":"testDone","testID":4,"result":"error","skipped":false,"hidden":false}),
            json!({"type":"done","success":false,"time":1500}),
        ] {
            all += &screen.show(&event);
        }
        assert_eq!(
            all,
            "hello\n\n✗ test/a: bad\n  1 is not 2\n  test/a 3:1  main\n\
             \n✗ test/b\n  Failed to load \"/app/test/b\":\n  why\n\n✗ test/b\n\
             \n✗ test/a: bad\n✗ test/b\n✗ 1 passed, 2 failed in 1.50 s\n"
        );
    }
}
