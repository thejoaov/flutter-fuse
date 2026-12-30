//! What package:test reads before a suite starts: dart_test.yaml and the annotations
//! of the file. Everything here is public, documented format.
//!
//! The merge rules are a literal port of `Metadata` and `SuiteConfiguration`, with
//! their quirks, and `dart_ui/probe/config_oracle.dart` compares both. Whatever this
//! module does not know is an error, and the run then belongs to `flutter test`.
use super::*;
use crate::source::{Annotation, Expr};
use std::fmt;
use yaml_rust2::{Yaml, YamlLoader, yaml::Hash};

/// A boolean selector, for platforms or tags.
#[derive(Clone, Debug, PartialEq)]
pub enum Selector {
    Name(String),
    Not(Box<Selector>),
    And(Box<Selector>, Box<Selector>),
    Or(Box<Selector>, Box<Selector>),
    If(Box<Selector>, Box<Selector>, Box<Selector>),
}
impl Selector {
    pub fn parse(text: &str) -> Result<Self> {
        ensure!(!text.contains('/'), "comment in selector {text:?}");
        let mut parser = SelectorParser(text.trim_start());
        let out = parser.conditional()?;
        ensure!(parser.0.is_empty(), "invalid selector {text:?}");
        Ok(out)
    }
    /// A selector whose names package:test would accept for a platform.
    fn platform(text: &str) -> Result<Self> {
        let out = Self::parse(text)?;
        let mut unknown = None;
        out.names(&mut |name| {
            if !PLATFORMS.contains(&name) {
                unknown = Some(name.to_owned());
            }
        });
        ensure!(unknown.is_none(), "unknown platform {unknown:?}");
        Ok(out)
    }
    fn names(&self, each: &mut dyn FnMut(&str)) {
        match self {
            Self::Name(name) => each(name),
            Self::Not(a) => a.names(each),
            Self::And(a, b) | Self::Or(a, b) => [a, b].iter().for_each(|x| x.names(each)),
            Self::If(a, b, c) => [a, b, c].iter().for_each(|x| x.names(each)),
        }
    }
    pub fn test(&self, on: &dyn Fn(&str) -> bool) -> bool {
        match self {
            Self::Name(name) => on(name),
            Self::Not(a) => !a.test(on),
            Self::And(a, b) => a.test(on) && b.test(on),
            Self::Or(a, b) => a.test(on) || b.test(on),
            Self::If(a, b, c) => if a.test(on) { b } else { c }.test(on),
        }
    }
    fn here(&self) -> bool {
        self.test(&|name| match name {
            "vm" | "dart-vm" | "kernel" => true,
            "posix" => !cfg!(windows),
            _ => name == system::NAME,
        })
    }
}
impl fmt::Display for Selector {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Name(name) => f.write_str(name),
            Self::Not(a) => write!(f, "!({a})"),
            Self::And(a, b) => write!(f, "({a}) && ({b})"),
            Self::Or(a, b) => write!(f, "({a}) || ({b})"),
            Self::If(a, b, c) => write!(f, "({a}) ? ({b}) : ({c})"),
        }
    }
}
/// Names that every supported version of package:test knows.
const PLATFORMS: &[&str] = &[
    "vm",
    "chrome",
    "firefox",
    "safari",
    "edge",
    "node",
    "posix",
    "dart-vm",
    "browser",
    "js",
    "blink",
    "google",
    "wasm",
    "kernel",
    "source",
    "exe",
    "dart2js",
    "dart2wasm",
    "windows",
    "mac-os",
    "linux",
    "android",
    "ios",
];

struct SelectorParser<'a>(&'a str);
impl SelectorParser<'_> {
    fn eat(&mut self, what: &str) -> bool {
        match self.0.strip_prefix(what) {
            Some(rest) => {
                self.0 = rest.trim_start();
                true
            }
            None => false,
        }
    }
    fn conditional(&mut self) -> Result<Selector> {
        let test = self.or()?;
        if !self.eat("?") {
            return Ok(test);
        }
        let yes = self.conditional()?;
        ensure!(self.eat(":"), "expected ':' in selector");
        let no = self.conditional()?;
        Ok(Selector::If(test.into(), yes.into(), no.into()))
    }
    fn or(&mut self) -> Result<Selector> {
        let left = self.and()?;
        Ok(match self.eat("||") {
            true => Selector::Or(left.into(), self.or()?.into()),
            false => left,
        })
    }
    fn and(&mut self) -> Result<Selector> {
        let left = self.simple()?;
        Ok(match self.eat("&&") {
            true => Selector::And(left.into(), self.and()?.into()),
            false => left,
        })
    }
    fn simple(&mut self) -> Result<Selector> {
        if self.eat("!") {
            return Ok(Selector::Not(self.simple()?.into()));
        }
        if self.eat("(") {
            let out = self.conditional()?;
            ensure!(self.eat(")"), "expected ')' in selector");
            return Ok(out);
        }
        let end = self.0.find(|c: char| !word(c)).unwrap_or(self.0.len());
        let (name, rest) = self.0.split_at(end);
        ensure!(identifier(name), "expected a name in selector");
        self.0 = rest.trim_start();
        Ok(Selector::Name(name.into()))
    }
}
fn word(c: char) -> bool {
    c.is_ascii_alphanumeric() || matches!(c, '_' | '-')
}
/// An "optionally hyphenated Dart identifier".
fn identifier(name: &str) -> bool {
    !name.is_empty() && !name.starts_with(|c: char| c.is_ascii_digit()) && name.chars().all(word)
}

#[derive(Clone, Copy, Debug, PartialEq)]
enum Timeout {
    Never,
    Micros(i64),
    Factor(f64),
}
impl Timeout {
    fn merge(self, other: Self) -> Self {
        match (self, other) {
            (Self::Never, _) | (_, Self::Never) => Self::Never,
            (_, Self::Micros(_)) => other,
            (Self::Micros(d), Self::Factor(f)) => Self::Micros((d as f64 * f).round() as i64),
            (Self::Factor(a), Self::Factor(b)) => Self::Factor(a * b),
        }
    }
    /// `none`, `2x` or `1m 30s`.
    fn parse(text: &str) -> Result<Self> {
        if text == "none" {
            return Ok(Self::Never);
        }
        let mut rest = text;
        let mut total = 0.0;
        loop {
            let end = rest
                .find(|c: char| !(c.is_ascii_digit() || c == '.'))
                .with_context(|| format!("invalid timeout {text:?}"))?;
            let number: f64 = rest[..end].parse().context("invalid timeout")?;
            rest = &rest[end..];
            if matches!(rest, "x" | "X") {
                ensure!(rest.len() + end == text.len(), "invalid timeout {text:?}");
                return Ok(Self::Factor(number));
            }
            let units = [
                ("us", 1.0),
                ("ms", 1e3),
                ("d", 864e8),
                ("h", 36e8),
                ("m", 6e7),
                ("s", 1e6),
            ];
            let (unit, scale) = units
                .iter()
                .find(|(unit, _)| rest.starts_with(unit))
                .with_context(|| format!("invalid timeout {text:?}"))?;
            total += number * scale;
            rest = rest[unit.len()..].trim_start();
            if rest.is_empty() {
                return Ok(Self::Micros(total.round() as i64));
            }
        }
    }
    fn json(self) -> Value {
        match self {
            Self::Never => json!("none"),
            Self::Micros(d) => json!({"duration":d,"scaleFactor":null}),
            Self::Factor(f) => json!({"duration":null,"scaleFactor":f}),
        }
    }
}
/// How long a test may take, from metadata that the suite sent. `None` is forever.
pub fn limit(metadata: &Value) -> Option<Duration> {
    let timeout = &metadata["timeout"];
    if timeout == "none" {
        return None;
    }
    let base = match timeout["duration"].as_f64() {
        Some(micros) => micros / 1e6,
        None => 30.0 * timeout["scaleFactor"].as_f64().unwrap_or(1.0),
    };
    // A year stands for "forever", and is safe to add to an instant.
    Some(Duration::from_secs_f64(base.clamp(0.0, 3e7)))
}

type Map<T> = Vec<(Selector, T)>;
/// Dart's `mergeMaps`: the order of the first map, then the new keys.
fn join<T: Clone>(a: &Map<T>, b: &Map<T>, merge: impl Fn(&T, &T) -> T) -> Map<T> {
    let mut out = a.clone();
    for (key, value) in b {
        match out.iter_mut().find(|(k, _)| k == key) {
            Some((_, old)) => *old = merge(old, value),
            None => out.push((key.clone(), value.clone())),
        }
    }
    out
}
/// Dart's map literal: a repeated key keeps its place and takes the last value.
fn unique<T: Clone>(entries: Map<T>) -> Map<T> {
    entries.into_iter().fold(vec![], |all, entry| {
        join(&all, &vec![entry], |_, last| last.clone())
    })
}
fn has<'a>(tags: &'a [String]) -> impl Fn(&str) -> bool + 'a {
    |name| tags.iter().any(|t| t == name)
}

/// `Metadata` of package:test_api.
#[derive(Clone, Debug)]
struct Metadata {
    test_on: Option<Selector>,
    timeout: Timeout,
    skip: Option<bool>,
    reason: Option<String>,
    verbose: Option<bool>,
    chain: Option<bool>,
    retry: Option<u64>,
    tags: Vec<String>,
    on_platform: Map<Metadata>,
    for_tag: Map<Metadata>,
}
impl Default for Metadata {
    fn default() -> Self {
        Self {
            test_on: None,
            timeout: Timeout::Factor(1.0),
            skip: None,
            reason: None,
            verbose: None,
            chain: None,
            retry: None,
            tags: vec![],
            on_platform: vec![],
            for_tag: vec![],
        }
    }
}
impl Metadata {
    /// The public constructor. What was given wins over what a tag brings.
    fn resolved(mut self) -> Self {
        let (matched, rest): (Map<_>, Map<_>) = std::mem::take(&mut self.for_tag)
            .into_iter()
            .partition(|(selector, _)| selector.test(&has(&self.tags)));
        self.for_tag = rest;
        if matched.is_empty() {
            return self;
        }
        let empty = Self::default();
        let tagged = matched.iter().fold(empty, |all, (_, one)| all.merge(one));
        tagged.merge(&self)
    }
    fn merge(&self, other: &Self) -> Self {
        let mut tags = self.tags.clone();
        for tag in &other.tags {
            if !tags.contains(tag) {
                tags.push(tag.clone());
            }
        }
        Self {
            test_on: match (&self.test_on, &other.test_on) {
                (Some(a), Some(b)) => Some(Selector::And(a.clone().into(), b.clone().into())),
                (a, b) => a.clone().or_else(|| b.clone()),
            },
            timeout: self.timeout.merge(other.timeout),
            skip: other.skip.or(self.skip),
            reason: other.reason.clone().or_else(|| self.reason.clone()),
            verbose: other.verbose.or(self.verbose),
            chain: other.chain.or(self.chain),
            retry: other.retry.or(self.retry),
            tags,
            on_platform: join(&self.on_platform, &other.on_platform, Self::merge),
            for_tag: join(&self.for_tag, &other.for_tag, Self::merge),
        }
        .resolved()
    }
    fn json(&self) -> Value {
        json!({
            "testOn": self.test_on.as_ref().map(|s| s.to_string()),
            "timeout": self.timeout.json(),
            "skip": self.skip,
            "skipReason": self.reason,
            "verboseTrace": self.verbose,
            "chainStackTraces": self.chain,
            "retry": self.retry,
            "tags": self.tags,
            "onPlatform": self.on_platform.iter()
                .map(|(s, m)| json!([s.to_string(), m.json()])).collect::<Vec<_>>(),
            "forTag": self.for_tag.iter()
                .map(|(s, m)| (s.to_string(), m.json())).collect::<serde_json::Map<_, _>>(),
            "languageVersionComment": null,
        })
    }
}

/// `SuiteConfiguration` of package:test_core.
#[derive(Clone, Debug, Default)]
struct Suite {
    /// Whether this is not the constant `empty`, which merges as if it were absent.
    present: bool,
    duplicates: Option<bool>,
    run_skipped: Option<bool>,
    own: Metadata,
    tags: Map<Suite>,
    on_platform: Map<Suite>,
}
impl Suite {
    fn new(own: Metadata) -> Self {
        Self {
            present: true,
            own,
            ..Self::default()
        }
    }
    fn metadata(&self) -> Metadata {
        if self.tags.is_empty() && self.on_platform.is_empty() {
            return self.own.clone();
        }
        let all = |map: &Map<Suite>| map.iter().map(|(k, s)| (k.clone(), s.metadata())).collect();
        Metadata {
            for_tag: all(&self.tags),
            on_platform: all(&self.on_platform),
            ..self.own.clone()
        }
        .resolved()
    }
    fn of(metadata: &Metadata) -> Self {
        let all = |map: &Map<Metadata>| map.iter().map(|(k, m)| (k.clone(), Self::of(m))).collect();
        Self {
            tags: all(&metadata.for_tag),
            on_platform: all(&metadata.on_platform),
            ..Self::new(Metadata {
                for_tag: vec![],
                on_platform: vec![],
                ..metadata.clone()
            })
        }
    }
    fn merge(&self, other: &Self) -> Self {
        if !self.present {
            return other.clone();
        }
        if !other.present {
            return self.clone();
        }
        Self {
            present: true,
            duplicates: other.duplicates.or(self.duplicates),
            run_skipped: other.run_skipped.or(self.run_skipped),
            own: self.metadata().merge(&other.metadata()),
            tags: join(&self.tags, &other.tags, Self::merge),
            on_platform: join(&self.on_platform, &other.on_platform, Self::merge),
        }
        .resolved()
    }
    /// Unlike in `Metadata`, what a tag brings wins here.
    fn resolved(mut self) -> Self {
        if self.own.tags.is_empty() {
            return self; // Even if a selector such as `!slow` would match.
        }
        let (matched, rest): (Map<_>, Map<_>) = std::mem::take(&mut self.tags)
            .into_iter()
            .partition(|(selector, _)| selector.test(&has(&self.own.tags)));
        self.tags = rest;
        if matched.is_empty() {
            return self;
        }
        let tagged = matched
            .iter()
            .fold(Self::default(), |all, (_, one)| all.merge(one));
        self.changed().merge(&tagged)
    }
    /// `change()` builds the metadata again, which resolves its tags.
    fn changed(mut self) -> Self {
        self.own = self.own.resolved();
        self
    }
    fn here(&self) -> Self {
        if self.on_platform.is_empty() {
            return self.clone();
        }
        let mut out = self.clone();
        for (selector, one) in &self.on_platform {
            if selector.here() {
                out = out.merge(one);
            }
        }
        out.on_platform.clear();
        out.changed().resolved()
    }
}

/// What dart_test.yaml and the command line say about the whole run.
#[derive(Clone, Default)]
pub struct Config {
    suite: Suite,
    include: Vec<Selector>,
    exclude: Vec<Selector>,
    fold: Option<(bool, Vec<String>)>,
}
/// What only this runner needs, from fuse_test.yaml or the `tests` key of the Fuse
/// config, which arrives as JSON. The rest is in dart_test.yaml.
#[derive(Debug)]
pub struct Own {
    pub concurrency: Option<usize>,
    pub flutter_tester: Vec<PathBuf>,
    /// Folders with tests, and how their files are called.
    pub paths: Vec<PathBuf>,
    pub filename: Vec<String>,
}
pub static OWN: std::sync::OnceLock<Own> = std::sync::OnceLock::new();
const FILENAME: &str = "*_test.dart";

/// `*` is any text, and `?` any character.
fn matches(pattern: &str, name: &str) -> bool {
    let mut rest = pattern.chars();
    match rest.next() {
        None => name.is_empty(),
        Some('*') => {
            let mut ends = name.char_indices().map(|(i, _)| i).chain([name.len()]);
            ends.any(|i| matches(rest.as_str(), &name[i..]))
        }
        Some(c) => {
            let mut name = name.chars();
            name.next().is_some_and(|n| c == '?' || c == n) && matches(rest.as_str(), name.as_str())
        }
    }
}
impl Own {
    fn new(app: &Path) -> Self {
        Self {
            concurrency: None,
            flutter_tester: vec![],
            paths: vec![app.join("test")],
            filename: vec![FILENAME.into()],
        }
    }
    pub fn is_test(&self, name: &str) -> bool {
        self.filename.iter().any(|p| matches(p, name))
    }
    /// What `flutter test` has to be told, because it does not read this configuration.
    pub fn told(&self, app: &Path, files: &[String]) -> Result<Vec<String>> {
        let relative = |path: &Path| -> Result<String> {
            Ok(path.strip_prefix(app)?.to_str().context("path")?.into())
        };
        if self.filename != [FILENAME] {
            // shortcut: Windows allows 32,000 characters, about 500 files. Then split the run.
            ensure!(!files.is_empty(), "no test files");
            return files.iter().map(|f| relative(Path::new(f))).collect();
        }
        match self.paths == [app.join("test")] {
            true => Ok(vec![]),
            false => self.paths.iter().map(|p| relative(p)).collect(),
        }
    }
    pub fn read(app: &Path, fuse: Option<&str>) -> Result<Self> {
        let path = app.join("fuse_test.yaml");
        match (path.exists(), fuse) {
            (false, None) => Ok(Self::new(app)),
            (true, None) => Self::parse(app, &fs::read_to_string(path)?, "flutter_tester")
                .context("fuse_test.yaml"),
            // JSON is YAML. The keys follow the style of each file.
            (false, Some(text)) => {
                Self::parse(app, text, "flutterTester").context("tests in the Fuse config")
            }
            _ => bail!("fuse_test.yaml and the tests key of the Fuse config both exist. Keep one"),
        }
    }
    fn parse(app: &Path, text: &str, listed: &str) -> Result<Self> {
        let mut documents = YamlLoader::load_from_str(text)?;
        let map = match documents.pop() {
            None | Some(Yaml::Null) => return Ok(Self::new(app)),
            Some(Yaml::Hash(map)) => map,
            _ => bail!("expected keys and values"),
        };
        for key in map.keys() {
            let key = key.as_str().context("a key is not a string")?;
            ensure!(
                ["paths", "filename", "concurrency", listed].contains(&key),
                "unknown key {key:?}. Use paths, filename, concurrency or {listed}"
            );
        }
        let fields = Fields(&map);
        let concurrency = match fields.get("concurrency") {
            Yaml::Null => None,
            Yaml::Integer(n @ 1..=15) => Some(*n as usize),
            _ => bail!("concurrency must be a number from 1 to 15"),
        };
        // One value, or a list of them.
        let several = |key: &str| match fields.get(key) {
            Yaml::String(one) => Ok(vec![one.clone()]),
            _ => fields.list(key),
        };
        let existing = |key: &str| -> Result<Vec<PathBuf>> {
            let mut out = vec![];
            for name in several(key)? {
                let path = app.join(&name);
                ensure!(path.exists(), "{key}: {name} does not exist");
                // The same form as the paths of the tests, also with `./` or `..`.
                out.push(system::canonical(&path)?);
            }
            Ok(out)
        };
        let mut own = Self::new(app);
        own.concurrency = concurrency;
        own.flutter_tester = existing(listed)?;
        let paths = existing("paths")?;
        for path in &paths {
            // The package itself also has build outputs and other packages.
            ensure!(
                path.is_dir() && path.starts_with(app) && path != app,
                "paths: {} is not a folder inside the package",
                path.display()
            );
        }
        if !paths.is_empty() {
            own.paths = paths;
        }
        let filename = several("filename")?;
        for name in &filename {
            ensure!(
                name.ends_with(".dart") && !name.contains(['/', '\\', '[', '{']),
                "filename: {name:?} must be a file name that ends in .dart, where * is any text"
            );
        }
        if !filename.is_empty() {
            own.filename = filename;
        }
        Ok(own)
    }
}
/// Options of `flutter test` that this runner understands.
#[derive(Clone, Default)]
pub struct Options {
    pub tags: Vec<String>,
    pub exclude_tags: Vec<String>,
    pub run_skipped: bool,
    /// Regular expressions and plain texts that the name of a test must all have.
    pub names: Vec<String>,
    pub plain_names: Vec<String>,
    /// Files and folders of the project, or none for all.
    pub paths: Vec<String>,
}
impl Options {
    /// Whether only tests with some name run.
    pub fn named(&self) -> bool {
        !self.names.is_empty() || !self.plain_names.is_empty()
    }
    pub fn take(args: &mut Vec<String>) -> Self {
        let mut out = Self::default();
        args.retain(|arg| {
            if let Some(tag) = arg.strip_prefix("--tags=") {
                out.tags.push(tag.into());
            } else if let Some(tag) = arg.strip_prefix("--exclude-tags=") {
                out.exclude_tags.push(tag.into());
            } else if let Some(name) = arg.strip_prefix("--name=") {
                out.names.push(name.into());
            } else if let Some(name) = arg.strip_prefix("--plain-name=") {
                out.plain_names.push(name.into());
            } else if let Some(path) = arg.strip_prefix("--path=") {
                out.paths.push(path.into());
            } else if arg == "--run-skipped" {
                out.run_skipped = true;
            } else {
                return true;
            }
            false
        });
        out
    }
    pub fn args(&self) -> Vec<String> {
        let mut out: Vec<_> = self.tags.iter().map(|t| format!("--tags={t}")).collect();
        out.extend(
            self.exclude_tags
                .iter()
                .map(|t| format!("--exclude-tags={t}")),
        );
        out.extend(self.run_skipped.then(|| "--run-skipped".into()));
        out.extend(self.names.iter().map(|n| format!("--name={n}")));
        out.extend(self.plain_names.iter().map(|n| format!("--plain-name={n}")));
        out.extend(self.paths.iter().cloned());
        out
    }
}

/// How one file of the project takes part in the run.
#[derive(Debug)]
pub enum Decision {
    Run(Loaded),
    /// Reported as skipped without being loaded, or even compiled.
    Skip(Option<String>),
    /// For another platform, or left out by a tag. It does not appear in the report.
    Leave,
}
#[derive(Clone, Debug)]
pub struct Loaded {
    pub metadata: Value,
    pub run_skipped: bool,
    pub duplicates: bool,
    /// It may start a program and only wait for it.
    pub waits: bool,
}
impl Default for Loaded {
    fn default() -> Self {
        let chain = Metadata {
            chain: Some(true),
            ..Metadata::default()
        };
        Self {
            waits: false,
            metadata: chain.json(),
            run_skipped: false,
            duplicates: true,
        }
    }
}
/// What a running suite needs from the configuration of the whole run.
#[derive(Clone, Default)]
pub struct Settings {
    pub suites: Vec<Loaded>,
    include: Vec<Selector>,
    exclude: Vec<Selector>,
    pub fold_except: Vec<String>,
    pub fold_only: Vec<String>,
}
fn select(include: &[Selector], exclude: &[Selector], tags: &dyn Fn(&str) -> bool) -> bool {
    include.iter().all(|s| s.test(tags)) && !exclude.iter().any(|s| s.test(tags))
}
impl Settings {
    pub fn selects(&self, metadata: &Value) -> bool {
        let tags: Vec<_> = metadata["tags"].as_array().into_iter().flatten().collect();
        let on = |name: &str| tags.iter().any(|t| *t == name);
        select(&self.include, &self.exclude, &on)
    }
}

impl Config {
    pub fn read(app: &Path, options: &Options) -> Result<Self> {
        let global = match (env::var_os("DART_TEST_CONFIG"), cfg!(windows)) {
            (Some(path), _) => Some(PathBuf::from(path)),
            (None, true) => {
                env::var_os("LOCALAPPDATA").map(|d| PathBuf::from(d).join("DartTest.yaml"))
            }
            (None, false) => env::var_os("HOME").map(|d| PathBuf::from(d).join(".dart_test.yaml")),
        };
        let mut config = Self::default();
        for path in [global, Some(app.join("dart_test.yaml"))]
            .into_iter()
            .flatten()
        {
            if path.is_file() {
                let one = Self::file(&path, 0).with_context(|| path.display().to_string())?;
                config = config.merge(&one)?;
            }
        }
        // Flutter always passes --chain-stack-traces.
        let mut line = Suite::new(Metadata {
            chain: Some(true),
            ..Metadata::default()
        });
        line.run_skipped = options.run_skipped.then_some(true);
        let selectors = |all: &[String]| -> Result<Vec<_>> {
            all.iter()
                .flat_map(|t| t.split(','))
                .map(Selector::parse)
                .collect()
        };
        config.merge(&Self {
            suite: line,
            include: selectors(&options.tags)?,
            exclude: selectors(&options.exclude_tags)?,
            fold: None,
        })
    }
    fn file(path: &Path, depth: usize) -> Result<Self> {
        ensure!(depth < 9, "include cycle");
        let mut documents = YamlLoader::load_from_str(&fs::read_to_string(path)?)?;
        ensure!(documents.len() <= 1, "more than one YAML document");
        match documents.pop() {
            None | Some(Yaml::Null) => Ok(Self::default()),
            Some(Yaml::Hash(map)) => Self::map(&map, true, path, depth),
            _ => bail!("the configuration must be a map"),
        }
    }
    fn merge(&self, other: &Self) -> Result<Self> {
        ensure!(
            self.fold.is_none() || other.fold.is_none(),
            "fold_stack_frames is given twice"
        );
        Ok(Self {
            suite: self.suite.merge(&other.suite),
            include: [&self.include[..], &other.include].concat(),
            exclude: [&self.exclude[..], &other.exclude].concat(),
            fold: self.fold.clone().or_else(|| other.fold.clone()),
        })
    }
    /// The order of the merges is that of `_ConfigurationLoader.load`.
    fn map(map: &Hash, runner: bool, path: &Path, depth: usize) -> Result<Self> {
        let fields = Fields(map);
        for (key, value) in map {
            let key = key.as_str().context("a key is not a string")?;
            let known = match key {
                "timeout"
                | "skip"
                | "retry"
                | "test_on"
                | "add_tags"
                | "tags"
                | "on_platform"
                | "on_os"
                | "presets"
                | "verbose_trace"
                | "chain_stack_traces"
                | "js_trace"
                | "allow_duplicate_test_names"
                | "allow_test_randomization"
                | "fold_stack_frames" => true,
                // Flutter passes the files and the concurrency, and owns the output.
                "include" | "run_skipped" | "include_tags" | "exclude_tags" | "concurrency"
                | "paths" | "filename" | "reporter" => runner,
                "platforms" => runner && fields.list(key)?.iter().all(|p| p == "vm"),
                _ => false,
            };
            ensure!(known || value.is_null(), "{key} is not supported here");
        }
        let nested = |value: &Yaml, runner| match value {
            Yaml::Null => Ok(Self::default()),
            Yaml::Hash(map) => Self::map(map, runner, path, depth),
            _ => bail!("expected a map"),
        };
        for (_, preset) in fields.map("presets")? {
            nested(preset, runner)?; // Only used if chosen, but it has to be valid.
        }
        for name in ["js_trace", "allow_test_randomization"] {
            fields.flag(name)?;
        }

        let mut out = match fields.text("include")? {
            None => Self::default(),
            Some(file) => Self::file(&path.with_file_name(file), depth + 1)?,
        };
        let suite = |suite| Self {
            suite,
            ..Self::default()
        };
        let mut global = suite(Suite::new(Metadata {
            timeout: match fields.text("timeout")? {
                Some(text) => Timeout::parse(text)?,
                None => Timeout::Factor(1.0),
            },
            verbose: fields.flag("verbose_trace")?,
            chain: fields.flag("chain_stack_traces")?,
            ..Metadata::default()
        }));
        for (key, value) in fields.map("fold_stack_frames")? {
            let only = match key {
                "only" => true,
                "except" => false,
                _ => bail!("fold_stack_frames has only or except"),
            };
            ensure!(global.fold.is_none(), "fold_stack_frames is given twice");
            global.fold = Some((only, strings(value)?));
        }
        let platforms = fields
            .map("on_platform")?
            .into_iter()
            .map(|(key, value)| Ok((Selector::platform(key)?, nested(value, false)?.suite)))
            .collect::<Result<Map<_>>>()?;
        if !platforms.is_empty() {
            global = global.merge(&suite(Suite {
                on_platform: unique(platforms),
                ..Suite::new(Metadata::default())
            }))?;
        }
        for (os, value) in fields.map("on_os")? {
            ensure!(
                ["windows", "mac-os", "linux", "android", "ios"].contains(&os),
                "unknown system {os}"
            );
            let one = nested(value, runner)?;
            if os == system::NAME {
                global = global.merge(&one)?;
            }
        }

        let (skip, reason) = match &map.get(&Yaml::String("skip".into())) {
            None | Some(Yaml::Null) => (None, None),
            Some(Yaml::Boolean(skip)) => (Some(*skip), None),
            Some(Yaml::String(reason)) => (Some(true), Some(reason.clone())),
            _ => bail!("skip must be a boolean or a string"),
        };
        let retry = match map.get(&Yaml::String("retry".into())) {
            None | Some(Yaml::Null) => None,
            Some(value) => Some(value.as_i64().context("retry")?.try_into()?),
        };
        let tags = fields.list("add_tags")?;
        ensure!(tags.iter().all(|t| identifier(t)), "invalid tag");
        let mut local = Suite::new(Metadata {
            skip,
            reason,
            retry,
            test_on: fields
                .text("test_on")?
                .map(Selector::platform)
                .transpose()?,
            tags,
            ..Metadata::default()
        });
        local.duplicates = fields.flag("allow_duplicate_test_names")?;
        let tagged = fields
            .map("tags")?
            .into_iter()
            .map(|(key, value)| Ok((Selector::parse(key)?, nested(value, false)?.suite)))
            .collect::<Result<Map<_>>>()?;
        if !tagged.is_empty() {
            local = local.merge(&Suite {
                tags: unique(tagged),
                ..Suite::new(Metadata::default())
            });
        }
        out = out.merge(&global)?.merge(&suite(local))?;
        if runner {
            let mut own = suite(Suite::new(Metadata::default()));
            own.suite.run_skipped = fields.flag("run_skipped")?;
            let selector = |name| -> Result<Vec<_>> {
                fields
                    .text(name)?
                    .map(Selector::parse)
                    .into_iter()
                    .collect()
            };
            own.include = selector("include_tags")?;
            own.exclude = selector("exclude_tags")?;
            // Two groups of options there. Each merge applies `!tag` rules once more.
            let more = suite(Suite::new(Metadata::default()));
            out = out.merge(&own)?.merge(&more)?;
        }
        Ok(out)
    }

    /// `Loader.loadFile`, for the only platform of a Flutter test.
    pub fn decide(&self, annotations: &[Annotation]) -> Result<Decision> {
        let suite = self.suite.merge(&Suite::of(&annotated(annotations)?));
        let metadata = suite.metadata();
        if self.exclude.iter().any(|s| s.test(&has(&metadata.tags)))
            || metadata.test_on.is_some_and(|s| !s.here())
        {
            return Ok(Decision::Leave);
        }
        let suite = suite.here();
        let metadata = suite.metadata();
        let run_skipped = suite.run_skipped.unwrap_or(false);
        if metadata.skip == Some(true) && !run_skipped {
            // Its stand-in "(suite)" is a test, which the tag options may leave out.
            return Ok(match self.selects(&has(&metadata.tags)) {
                true => Decision::Skip(metadata.reason),
                false => Decision::Leave,
            });
        }
        Ok(Decision::Run(Loaded {
            waits: false,
            metadata: metadata.json(),
            run_skipped,
            duplicates: suite.duplicates.unwrap_or(true),
        }))
    }
    fn selects(&self, tags: &dyn Fn(&str) -> bool) -> bool {
        select(&self.include, &self.exclude, tags)
    }
    pub fn settings(&self, suites: Vec<Loaded>) -> Settings {
        let (only, except) = match &self.fold {
            Some((true, names)) => (names.clone(), vec![]),
            Some((false, names)) => (vec![], names.clone()),
            None => (vec![], vec![]),
        };
        Settings {
            suites,
            include: self.include.clone(),
            exclude: self.exclude.clone(),
            fold_except: except,
            fold_only: only,
        }
    }
}

struct Fields<'a>(&'a Hash);
impl<'a> Fields<'a> {
    fn get(&self, name: &str) -> &'a Yaml {
        self.0
            .get(&Yaml::String(name.into()))
            .unwrap_or(&Yaml::Null)
    }
    fn flag(&self, name: &str) -> Result<Option<bool>> {
        match self.get(name) {
            Yaml::Null => Ok(None),
            value => Ok(Some(value.as_bool().with_context(|| name.to_owned())?)),
        }
    }
    fn text(&self, name: &str) -> Result<Option<&'a str>> {
        match self.get(name) {
            Yaml::Null => Ok(None),
            value => Ok(Some(value.as_str().with_context(|| name.to_owned())?)),
        }
    }
    fn list(&self, name: &str) -> Result<Vec<String>> {
        match self.get(name) {
            Yaml::Null => Ok(vec![]),
            value => strings(value).with_context(|| name.to_owned()),
        }
    }
    fn map(&self, name: &str) -> Result<Vec<(&'a str, &'a Yaml)>> {
        match self.get(name) {
            Yaml::Null => Ok(vec![]),
            Yaml::Hash(map) => map
                .iter()
                .map(|(k, v)| Ok((k.as_str().with_context(|| name.to_owned())?, v)))
                .collect(),
            _ => bail!("{name} must be a map"),
        }
    }
}
fn strings(value: &Yaml) -> Result<Vec<String>> {
    let list = value.as_vec().context("expected a list")?;
    list.iter()
        .map(|v| Ok(v.as_str().context("expected a string")?.to_owned()))
        .collect()
}

/// `parseMetadata`: the annotations before the first directive of a file.
fn annotated(annotations: &[Annotation]) -> Result<Metadata> {
    let mut out = Metadata::default();
    let mut seen = vec![];
    for a in annotations.iter().filter(|a| a.first) {
        let (class, constructor) = a.class();
        let all = a.arguments.as_deref();
        let first = || -> Result<&Expr> {
            let first = all.and_then(|all| all.first());
            Ok(&first.with_context(|| format!("@{class}"))?.1)
        };
        match class {
            "TestOn" => out.test_on = Some(Selector::platform(first()?.text()?)?),
            "Timeout" => {
                out.timeout = match constructor {
                    Some("none") => Timeout::Never,
                    None => Timeout::Micros(first()?.duration()?),
                    Some(_) => Timeout::Factor(first()?.number()?),
                }
            }
            "Skip" => {
                out.skip = Some(true);
                let all = a.arguments.as_ref().context("@Skip")?;
                if !all.is_empty() {
                    out.reason = Some(first()?.text()?.into());
                }
            }
            "Tags" => {
                for tag in first()?.list()? {
                    let tag = tag.text()?;
                    ensure!(identifier(tag), "invalid tag {tag:?}");
                    if !out.tags.iter().any(|t| t == tag) {
                        out.tags.push(tag.into());
                    }
                }
            }
            "Retry" => out.retry = Some(first()?.integer()?.try_into()?),
            "OnPlatform" => {
                for (key, value) in first()?.map()? {
                    let one = platform_options(value)?;
                    let key = Selector::platform(key.text()?)?;
                    match out.on_platform.iter_mut().find(|(k, _)| *k == key) {
                        Some((_, old)) => *old = one,
                        None => out.on_platform.push((key, one)),
                    }
                }
            }
            _ => continue,
        }
        ensure!(
            class == "Retry" || !seen.contains(&class),
            "only a single @{class} may be used"
        );
        seen.push(class);
    }
    Ok(out)
}
fn platform_options(value: &Expr) -> Result<Metadata> {
    let mut out = Metadata::default();
    let (mut timeout, mut skip) = (false, false);
    let one = std::slice::from_ref(value);
    for option in value.list().unwrap_or(one) {
        let (path, arguments) = match option {
            Expr::Name(path) => (path, None),
            Expr::Call(path, arguments) => (path, Some(arguments)),
            _ => bail!("expected a Timeout or Skip"),
        };
        let path: Vec<_> = path.iter().map(String::as_str).collect();
        // Only what reads the same with and without an import prefix.
        match (&path[..], arguments) {
            (["Timeout", "none"], None) => out.timeout = Timeout::Never,
            (["Timeout"], Some(a)) => {
                out.timeout = Timeout::Micros(a.first().context("Timeout")?.1.duration()?)
            }
            (["Timeout", "factor"], Some(a)) => {
                out.timeout = Timeout::Factor(a.first().context("Timeout")?.1.number()?)
            }
            (["Skip"], Some(a)) => {
                out.skip = Some(true);
                out.reason = a
                    .first()
                    .map(|a| Ok::<_, anyhow::Error>(a.1.text()?.to_owned()))
                    .transpose()?;
            }
            _ => bail!("expected a Timeout or Skip"),
        }
        let again = match path[0] {
            "Skip" => std::mem::replace(&mut skip, true),
            _ => std::mem::replace(&mut timeout, true),
        };
        ensure!(!again, "only a single {} may be used", path[0]);
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Same values, whatever the order of tags and the parentheses of selectors.
    fn normal(key: &str, value: &Value) -> Value {
        let selector = |text: &str| json!(format!("{:?}", Selector::parse(text).unwrap()));
        match (key, value) {
            // `(a && b) && c` is `a && (b && c)`.
            ("testOn", Value::String(text)) => {
                let (mut todo, mut out) = (vec![Selector::parse(text).unwrap()], vec![]);
                while let Some(one) = todo.pop() {
                    match one {
                        Selector::And(a, b) => todo.extend([*b, *a]),
                        other => out.push(format!("{other:?}")),
                    }
                }
                json!(out)
            }
            ("tags", Value::Array(tags)) => {
                let mut tags: Vec<_> = tags.iter().map(|t| t.as_str().unwrap()).collect();
                tags.sort();
                json!(tags)
            }
            ("onPlatform", Value::Array(all)) => all
                .iter()
                .map(|p| json!([selector(p[0].as_str().unwrap()), normal("", &p[1])]))
                .collect(),
            ("forTag", Value::Object(all)) => all
                .iter()
                .map(|(k, v)| json!([selector(k), normal("", v)]))
                .collect(),
            (_, Value::Object(all)) => all.iter().map(|(k, v)| (k.clone(), normal(k, v))).collect(),
            // The last bits depend on the order of the products.
            (_, Value::Number(n)) => json!(format!("{:.9e}", n.as_f64().unwrap())),
            _ => value.clone(),
        }
    }
    fn compare(path: &str, a: &Value, b: &Value, out: &mut Vec<String>) {
        match (a, b) {
            (Value::Object(x), Value::Object(y)) if x.keys().all(|k| y.contains_key(k)) => {
                for (k, v) in x {
                    compare(&format!("{path}.{k}"), v, &y[k], out);
                }
            }
            (Value::Array(x), Value::Array(y)) if x.len() == y.len() => {
                for (i, v) in x.iter().enumerate() {
                    compare(&format!("{path}.{i}"), v, &y[i], out);
                }
            }
            _ if a != b => out.push(format!("{path}: expected {a}\n    found {b}")),
            _ => {}
        }
    }
    fn decide(case: &Value, dir: &Path) -> Result<Value> {
        fs::write(dir.join("dart_test.yaml"), case["yaml"].as_str().unwrap())?;
        fs::write(dir.join("x_test.dart"), case["code"].as_str().unwrap())?;
        let mut args = serde_json::from_value(case["options"].clone())?;
        let config = Config::read(dir, &Options::take(&mut args))?;
        let file = source::annotations(dir.join("x_test.dart").to_str().unwrap())?;
        Ok(match config.decide(&file)? {
            Decision::Leave => json!("leave"),
            Decision::Skip(reason) => json!({"skip": reason}),
            Decision::Run(loaded) => {
                let run = config.settings(vec![]);
                let selected: Vec<_> = ["slow", "net", "a-b", "c_d", "_e"]
                    .iter()
                    .map(|tag| run.selects(&json!({"tags":[tag]})))
                    .collect();
                json!({"metadata": loaded.metadata, "runSkipped": loaded.run_skipped,
                    "duplicates": loaded.duplicates, "selected": selected,
                    "only": run.fold_only, "except": run.fold_except})
            }
        })
    }

    /// See dart_ui/probe/config_oracle.dart.
    #[test]
    fn reads_fuse_test_yaml() -> Result<()> {
        let root = env::temp_dir().join(format!("fuse-own-{:032x}", rand::random::<u128>()));
        fs::create_dir_all(root.join("test/goldens"))?;
        let root = system::canonical(&root)?;
        let read = |text: &str| {
            fs::write(root.join("fuse_test.yaml"), text)?;
            Own::read(&root, None)
        };
        let own = read("concurrency: 4\nflutter_tester:\n  - ./test/goldens\n")?;
        assert_eq!(own.concurrency, Some(4));
        assert_eq!(own.flutter_tester, [root.join("test").join("goldens")]);
        assert_eq!(own.paths, [root.join("test")]);
        assert!(own.is_test("a_test.dart") && !own.is_test("a_spec.dart"));
        assert!(own.told(&root, &[])?.is_empty());
        fs::write(root.join("test/x_test.dart"), "")?;
        fs::create_dir(root.join("specs"))?;
        let own = read("paths: [test, ./specs]\nfilename: ['*_spec.dart', 'test_?.dart']\n")?;
        assert_eq!(own.paths, [root.join("test"), root.join("specs")]);
        for (name, test) in [
            ("a_spec.dart", true),
            ("_spec.dart", true),
            ("test_é.dart", true),
            ("test_12.dart", false),
            ("a_test.dart", false),
            ("a_spec.dart.bak", false),
        ] {
            assert_eq!(own.is_test(name), test, "{name}");
        }
        let file = root.join("specs").join("a_spec.dart");
        let told = own.told(&root, &[file.to_str().unwrap().into()])?;
        assert_eq!(
            told,
            [Path::new("specs").join("a_spec.dart").to_str().unwrap()]
        );
        assert_eq!(read("paths: specs")?.told(&root, &[])?, ["specs"]);
        for empty in ["", "# nothing\n", "concurrency:\nflutter_tester:\n"] {
            let own = read(empty)?;
            assert_eq!((own.concurrency, own.flutter_tester.len()), (None, 0));
        }
        for (wrong, why) in [
            ("concurrency: 0", "from 1 to 15"),
            ("concurrency: many", "from 1 to 15"),
            ("jobs: 4", "unknown key \"jobs\""),
            ("flutter_tester: 3", "expected a list"),
            ("paths: test/x_test.dart", "not a folder inside"),
            ("paths: [.]", "not a folder inside"),
            ("paths: ..", "not a folder inside"),
            ("paths: spec", "spec does not exist"),
            ("filename: '*_test'", "must be a file name"),
            ("filename: 'a/*.dart'", "must be a file name"),
            (
                "flutter_tester: [test/golden]",
                "test/golden does not exist",
            ),
            ("- a", "expected keys"),
        ] {
            let error = format!("{:#}", read(wrong).unwrap_err());
            assert!(error.contains(why), "{wrong}: {error}");
        }
        let both = Own::read(&root, Some("{}")).unwrap_err().to_string();
        assert!(both.contains("Keep one"), "{both}");
        fs::remove_file(root.join("fuse_test.yaml"))?;
        let fuse = |text| Own::read(&root, Some(text));
        let own = fuse(r#"{"concurrency":2,"flutterTester":["test/goldens"]}"#)?;
        assert_eq!((own.concurrency, own.flutter_tester.len()), (Some(2), 1));
        assert!(fuse(r#"{"flutter_tester":[]}"#).is_err());
        fs::remove_dir_all(root)?;
        Ok(())
    }
    #[test]
    #[ignore = "needs FUSE_CONFIG_ORACLE"]
    fn agrees_with_package_test() {
        let text = fs::read_to_string(env::var("FUSE_CONFIG_ORACLE").unwrap()).unwrap();
        let cases: Vec<Value> = serde_json::from_str(&text).unwrap();
        let dir = env::temp_dir().join(format!("fuse-config-{:032x}", rand::random::<u128>()));
        fs::create_dir(&dir).unwrap();
        let (mut wrong, mut same, mut refused) = (vec![], [0; 4], 0);
        let mut reasons = std::collections::BTreeMap::new();
        for case in &cases {
            let expected = &case["result"];
            match decide(case, &dir) {
                // The official command then runs it, or explains it.
                Err(_) if expected["error"].is_string() => same[0] += 1,
                Err(e) => {
                    refused += 1;
                    *reasons.entry(e.root_cause().to_string()).or_insert(0) += 1;
                }
                Ok(found) if normal("", &found) == normal("", expected) => {
                    let kind = (expected == "leave", expected["metadata"].is_object());
                    same[match kind {
                        (true, _) => 1,
                        (_, true) => 3,
                        _ => 2,
                    }] += 1
                }
                Ok(found) => {
                    let mut paths = vec![];
                    compare("", &normal("", expected), &normal("", &found), &mut paths);
                    wrong.push(format!("{}\n  {}", paths.join("\n"), case["yaml"]));
                }
            }
        }
        fs::remove_dir_all(dir).unwrap();
        println!(
            "{} cases: errors in both {}, left out {}, skipped {}, run {}, only refused here {refused}, differ {}",
            cases.len(),
            same[0],
            same[1],
            same[2],
            same[3],
            wrong.len()
        );
        println!("refused here: {reasons:?}");
        assert!(
            wrong.is_empty(),
            "{}",
            wrong[..wrong.len().min(4)].join("\n\n")
        );
    }
}
