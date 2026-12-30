//! Reads the imports, suite annotations and risky names of Dart files.
//!
//! Only what decides scheduling. The compiler of the SDK still reads the program,
//! so a file that this module cannot follow is an error and never a guess.
use super::*;
use std::collections::{HashMap, HashSet};

#[derive(Debug, PartialEq)]
enum Token<'a> {
    Name(&'a str),
    /// `None` when interpolated, or escaped in a way that no URI needs.
    Text(Option<String>),
    /// Digits and what follows them, up to a dot.
    Number(&'a str),
    Symbol(u8),
}

fn part(byte: u8) -> bool {
    byte.is_ascii_alphanumeric() || matches!(byte, b'_' | b'$')
}

struct Lexer<'a> {
    text: &'a str,
    at: usize,
}
impl<'a> Lexer<'a> {
    fn new(text: &'a str) -> Self {
        let text = text.strip_prefix('\u{feff}').unwrap_or(text);
        let at = if text.starts_with("#!") {
            text.find('\n').unwrap_or(text.len())
        } else {
            0
        };
        Self { text, at }
    }
    fn starts(&self, what: &str) -> bool {
        self.text.as_bytes()[self.at..].starts_with(what.as_bytes())
    }
    fn space(&mut self) -> Result<()> {
        let bytes = self.text.as_bytes();
        loop {
            if self.starts("//") {
                while self.at < bytes.len() && !matches!(bytes[self.at], b'\n' | b'\r') {
                    self.at += 1;
                }
            } else if self.starts("/*") {
                // Comments nest in Dart.
                let mut depth = 0;
                loop {
                    ensure!(self.at < bytes.len(), "unterminated comment");
                    if self.starts("/*") {
                        depth += 1;
                        self.at += 2;
                    } else if self.starts("*/") {
                        depth -= 1;
                        self.at += 2;
                        if depth == 0 {
                            break;
                        }
                    } else {
                        self.at += 1;
                    }
                }
            } else if bytes.get(self.at).is_some_and(u8::is_ascii_whitespace) {
                self.at += 1;
            } else {
                return Ok(());
            }
        }
    }
    fn word(&mut self) -> &'a str {
        let start = self.at;
        let bytes = self.text.as_bytes();
        while self.at < bytes.len() && part(bytes[self.at]) {
            self.at += 1;
        }
        &self.text[start..self.at]
    }
    /// Names inside `${...}` are names of the program and go to `inner`.
    fn string(&mut self, raw: bool, inner: &mut dyn FnMut(&'a str)) -> Result<Option<String>> {
        let bytes = self.text.as_bytes();
        let quote = bytes[self.at];
        let triple = bytes[self.at..].starts_with(&[quote; 3]);
        let end: &[u8] = if triple { &[quote; 3] } else { &[quote] };
        self.at += end.len();
        let (start, mut plain) = (self.at, true);
        loop {
            ensure!(self.at < bytes.len(), "unterminated string");
            if bytes[self.at..].starts_with(end) {
                let text = &self.text[start..self.at];
                self.at += end.len();
                return Ok((plain && !triple).then(|| text.to_owned()));
            }
            match bytes[self.at] {
                b'\n' if !triple => bail!("unterminated string"),
                b'\\' if !raw => {
                    plain = false;
                    self.at += 2;
                }
                b'$' if !raw => {
                    plain = false;
                    self.at += 1;
                    if bytes.get(self.at) == Some(&b'{') {
                        self.at += 1;
                        let mut depth = 1;
                        while depth > 0 {
                            match self.next(inner)?.context("unterminated string")? {
                                Token::Symbol(b'{') => depth += 1,
                                Token::Symbol(b'}') => depth -= 1,
                                Token::Name(name) => inner(name),
                                _ => {}
                            }
                        }
                    } else {
                        // `$name`: here a second `$` starts another interpolation.
                        let from = self.at;
                        while self.at < bytes.len()
                            && part(bytes[self.at])
                            && bytes[self.at] != b'$'
                        {
                            self.at += 1;
                        }
                        inner(&self.text[from..self.at]);
                    }
                }
                _ => self.at += 1,
            }
        }
    }
    fn next(&mut self, inner: &mut dyn FnMut(&'a str)) -> Result<Option<Token<'a>>> {
        self.space()?;
        let bytes = self.text.as_bytes();
        let Some(&first) = bytes.get(self.at) else {
            return Ok(None);
        };
        Ok(Some(match first {
            b'\'' | b'"' => Token::Text(self.string(false, inner)?),
            b'r' if matches!(bytes.get(self.at + 1), Some(b'\'' | b'"')) => {
                self.at += 1;
                Token::Text(self.string(true, inner)?)
            }
            // A number, whose exponent or suffix must not look like a name.
            b'0'..=b'9' => Token::Number(self.word()),
            _ if part(first) => Token::Name(self.word()),
            _ => {
                self.at += 1;
                Token::Symbol(first)
            }
        }))
    }
}

/// The constants that annotations of package:test may hold.
#[derive(Clone, Debug, PartialEq)]
pub enum Expr {
    Text(String),
    Integer(i64),
    Double(f64),
    List(Vec<Expr>),
    Map(Vec<(Expr, Expr)>),
    Name(Vec<String>),
    Call(Vec<String>, Vec<Argument>),
}
type Argument = (Option<String>, Expr);
impl Expr {
    pub fn text(&self) -> Result<&str> {
        match self {
            Self::Text(text) => Ok(text),
            _ => bail!("expected a string"),
        }
    }
    pub fn integer(&self) -> Result<i64> {
        match self {
            Self::Integer(n) => Ok(*n),
            _ => bail!("expected an integer"),
        }
    }
    pub fn number(&self) -> Result<f64> {
        match self {
            Self::Double(n) => Ok(*n),
            _ => Ok(self.integer()? as f64),
        }
    }
    pub fn list(&self) -> Result<&[Expr]> {
        match self {
            Self::List(all) => Ok(all),
            _ => bail!("expected a list"),
        }
    }
    pub fn map(&self) -> Result<&[(Expr, Expr)]> {
        match self {
            Self::Map(all) => Ok(all),
            _ => bail!("expected a map"),
        }
    }
    /// `Duration(minutes: 1)`, in microseconds.
    pub fn duration(&self) -> Result<i64> {
        let Self::Call(path, arguments) = self else {
            bail!("expected a Duration");
        };
        ensure!(
            path.last().is_some_and(|n| n == "Duration"),
            "expected a Duration"
        );
        let mut total = 0i64;
        for (name, value) in arguments {
            let scale = match name.as_deref() {
                Some("days") => 86_400_000_000,
                Some("hours") => 3_600_000_000,
                Some("minutes") => 60_000_000,
                Some("seconds") => 1_000_000,
                Some("milliseconds") => 1000,
                Some("microseconds") => 1,
                other => bail!("unknown argument {other:?} of Duration"),
            };
            let part = value.integer()?.checked_mul(scale);
            total = part
                .and_then(|part| total.checked_add(part))
                .context("Duration")?;
        }
        Ok(total)
    }
}

#[derive(Debug, Default, PartialEq)]
pub struct Annotation {
    path: Vec<String>,
    /// Whether `path` starts with the prefix of an import.
    prefixed: bool,
    /// `None` without parentheses. An unreadable argument is an error for whoever
    /// needs it, because any annotation may precede a directive.
    pub arguments: Option<Vec<Argument>>,
    /// Before the first directive, where package:test looks.
    pub first: bool,
    unread: bool,
}
impl Annotation {
    pub fn class(&self) -> (&str, Option<&str>) {
        let path = &self.path[usize::from(self.prefixed)..];
        (
            path.first().map_or("", |n| n),
            path.get(1).map(String::as_str),
        )
    }
}
#[derive(Debug, Default, PartialEq)]
struct Unit {
    /// Imports, exports and parts, with every conditional alternative.
    uris: Vec<String>,
    /// Those of directives with alternatives. Which one applies depends on the platform.
    conditional: HashSet<String>,
    annotations: Vec<Annotation>,
    names: HashSet<String>,
}

fn parse(text: &str, wanted: &[&str]) -> Result<Unit> {
    let mut lexer = Lexer::new(text);
    let mut names = HashSet::new();
    let mut tokens = Vec::new();
    let mut keep = |name: &str| {
        if wanted.contains(&name) {
            names.insert(name.to_owned());
        }
    };
    // Directives precede every declaration, so few tokens have to be kept.
    let mut header = true;
    let (mut depth, mut ends) = (0usize, 0usize);
    while let Some(token) = lexer.next(&mut keep)? {
        if let Token::Name(name) = token {
            keep(name);
        }
        if header {
            match token {
                Token::Symbol(b'(' | b'[' | b'{') => depth += 1,
                Token::Symbol(b')' | b']' | b'}') => {
                    depth = depth.saturating_sub(1);
                    // A body. No directive may follow.
                    header = depth > 0 || token != Token::Symbol(b'}');
                }
                Token::Symbol(b';') if depth == 0 => ends = tokens.len() + 1,
                _ => {}
            }
            tokens.push(token);
        }
    }
    tokens.truncate(ends);
    let (uris, conditional, annotations) = directives(&tokens)?;
    Ok(Unit {
        uris,
        conditional,
        annotations,
        names,
    })
}

struct Constants<'a, 'b> {
    tokens: &'b [Token<'a>],
    at: usize,
}
impl Constants<'_, '_> {
    fn eat(&mut self, symbol: u8) -> bool {
        let found = self.tokens.get(self.at) == Some(&Token::Symbol(symbol));
        self.at += usize::from(found);
        found
    }
    fn path(&mut self) -> Vec<String> {
        let mut path = vec![];
        while let Some(Token::Name(name)) = self.tokens.get(self.at) {
            path.push((*name).to_owned());
            self.at += 1;
            if !self.eat(b'.') {
                break;
            }
        }
        path
    }
    /// Values up to `end`, separated by commas. The opening symbol is already read.
    fn until<T>(&mut self, end: u8, one: fn(&mut Self) -> Result<T>) -> Result<Vec<T>> {
        let mut all = vec![];
        while !self.eat(end) {
            all.push(one(self)?);
            if !self.eat(b',') {
                ensure!(self.eat(end), "unknown constant");
                break;
            }
        }
        Ok(all)
    }
    fn arguments(&mut self) -> Result<Vec<Argument>> {
        self.until(b')', |it| {
            let named = matches!(it.tokens.get(it.at), Some(Token::Name(_)))
                && it.tokens.get(it.at + 1) == Some(&Token::Symbol(b':'));
            let name = named.then(|| {
                let name = it.path().pop();
                it.at += 1;
                name
            });
            Ok((name.flatten(), it.value()?))
        })
    }
    fn value(&mut self) -> Result<Expr> {
        let typed = match self.tokens.get(self.at) {
            Some(Token::Name(word @ ("const" | "new"))) => {
                self.at += 1;
                Some(*word)
            }
            _ => None,
        };
        if self.eat(b'<') {
            // The types of a list or map.
            while !self.eat(b'>') {
                ensure!(
                    matches!(
                        self.tokens.get(self.at),
                        Some(Token::Name(_) | Token::Symbol(b',' | b'?' | b'.'))
                    ),
                    "unknown type"
                );
                self.at += 1;
            }
        }
        Ok(match self.tokens.get(self.at).context("constant")? {
            Token::Text(_) => {
                let mut out = String::new();
                while let Some(Token::Text(text)) = self.tokens.get(self.at) {
                    out += text.as_deref().context("unknown string")?;
                    self.at += 1;
                }
                Expr::Text(out)
            }
            Token::Number(whole) => {
                self.at += 1;
                let digits = whole.replace('_', "");
                if !self.eat(b'.') {
                    return Ok(match digits.parse() {
                        Ok(n) => Expr::Integer(n),
                        Err(_) => Expr::Double(exponent(&digits)?),
                    });
                }
                let Some(Token::Number(rest)) = self.tokens.get(self.at) else {
                    bail!("unknown number");
                };
                self.at += 1;
                Expr::Double(exponent(&format!("{digits}.{}", rest.replace('_', "")))?)
            }
            Token::Name(_) => {
                let path = self.path();
                if self.eat(b'(') {
                    // Without an import, `const a.b()` reads as class `b` of prefix `a`.
                    ensure!(
                        typed.is_none() || path.len() == 1 || path.last().unwrap() == "Duration",
                        "ambiguous constructor"
                    );
                    Expr::Call(path, self.arguments()?)
                } else {
                    ensure!(typed.is_none(), "unknown constant");
                    Expr::Name(path)
                }
            }
            Token::Symbol(b'[') => {
                self.at += 1;
                Expr::List(self.until(b']', Self::value)?)
            }
            Token::Symbol(b'{') => {
                self.at += 1;
                Expr::Map(self.until(b'}', |it| {
                    let key = it.value()?;
                    ensure!(it.eat(b':'), "expected a map entry");
                    Ok((key, it.value()?))
                })?)
            }
            Token::Symbol(other) => bail!("unknown constant at {:?}", *other as char),
        })
    }
}
/// Only digits, a dot and an exponent. Rust also reads words such as `inf`.
fn exponent(text: &str) -> Result<f64> {
    ensure!(
        text.bytes()
            .all(|b| b.is_ascii_digit() || matches!(b, b'.' | b'e' | b'E')),
        "unknown number {text}"
    );
    text.parse()
        .with_context(|| format!("unknown number {text}"))
}

type Directives = (Vec<String>, HashSet<String>, Vec<Annotation>);
fn directives(tokens: &[Token]) -> Result<Directives> {
    let (mut uris, mut all) = (Vec::<String>::new(), Vec::<Annotation>::new());
    let mut conditional = HashSet::new();
    let mut prefixes = HashSet::new();
    let mut at = 0;
    let mut first = true;
    let symbol = |i: usize, s: u8| tokens.get(i) == Some(&Token::Symbol(s));
    // Adjacent strings are one string.
    let text = |at: &mut usize| -> Result<String> {
        let mut out = String::new();
        while let Some(Token::Text(value)) = tokens.get(*at) {
            out += value.as_deref().context("unsupported URI")?;
            *at += 1;
        }
        Ok(out)
    };
    let close = |mut at: usize| {
        let mut depth = 0;
        while let Some(token) = tokens.get(at) {
            at += 1;
            match token {
                Token::Symbol(b'(') => depth += 1,
                Token::Symbol(b')') => {
                    depth -= 1;
                    if depth == 0 {
                        break;
                    }
                }
                _ => {}
            }
        }
        at
    };
    loop {
        let mut found = Vec::new();
        while symbol(at, b'@') {
            at += 1;
            let mut constants = Constants { tokens, at };
            let path = constants.path();
            at = constants.at;
            let mut arguments = None;
            let mut unread = false;
            if symbol(at, b'(') {
                constants.at += 1;
                arguments = constants.arguments().ok();
                unread = arguments.is_none();
                at = close(at);
            }
            found.push(Annotation {
                path,
                prefixed: false,
                arguments,
                first,
                unread,
            });
        }
        let Some(Token::Name(keyword)) = tokens.get(at) else {
            break;
        };
        at += 1;
        let string = matches!(tokens.get(at), Some(Token::Text(_)));
        match *keyword {
            "import" | "export" | "part" if string => {
                let start = uris.len();
                uris.push(text(&mut at)?);
                while at < tokens.len() && !symbol(at, b';') {
                    if *keyword == "import"
                        && tokens[at] == Token::Name("as")
                        && let Some(Token::Name(prefix)) = tokens.get(at + 1)
                    {
                        prefixes.insert(*prefix);
                    }
                    if tokens[at] == Token::Name("if") && symbol(at + 1, b'(') {
                        at = close(at + 1);
                        uris.push(text(&mut at)?);
                    } else {
                        at += 1;
                    }
                }
                if uris.len() > start + 1 {
                    conditional.extend(uris[start..].iter().cloned());
                }
            }
            "library" | "part"
                if symbol(at, b';') || matches!(tokens.get(at), Some(Token::Name(_))) =>
            {
                while at < tokens.len() && !symbol(at, b';') {
                    at += 1;
                }
            }
            // The first declaration. Its annotations are not of the file.
            _ => break,
        }
        ensure!(symbol(at, b';'), "unsupported directive");
        at += 1;
        first = false;
        all.append(&mut found);
    }
    for a in &mut all {
        // `@a.b()` is class `a` or prefix `a`. With three names there is no doubt.
        a.prefixed = a.path.len() > 2 || a.path.len() == 2 && prefixes.contains(&*a.path[0]);
        ensure!(
            !(a.first && a.unread && SUITE.contains(&a.class().0)),
            "unknown argument of @{}",
            a.class().0
        );
    }
    Ok((uris, conditional, all))
}

/// `base/../uri`, without asking the file system.
pub fn resolve(base: &Path, uri: &str) -> Result<PathBuf> {
    ensure!(!uri.contains(['%', '\\', ':']), "unsupported URI {uri}");
    let mut out = base.to_owned();
    for piece in uri.split('/') {
        match piece {
            "" | "." => {}
            ".." => ensure!(out.pop(), "unsupported URI {uri}"),
            _ => out.push(piece),
        }
    }
    Ok(out)
}

/// Annotations that package:test reads without running the file.
const SUITE: &[&str] = &["TestOn", "Skip", "OnPlatform", "Retry", "Timeout", "Tags"];

/// The annotations of one file.
pub fn annotations(path: &str) -> Result<Vec<Annotation>> {
    let read = || parse(&fs::read_to_string(path)?, &[]);
    Ok(read()
        .with_context(|| format!("cannot follow {path}"))?
        .annotations)
}

fn node(path: &str, root: &Path, own: &str, lib: &Path) -> Result<Value> {
    let file = Path::new(path);
    ensure!(file.starts_with(root), "outside the project");
    if !file.exists() {
        // The compiler reports it for the suites that need it.
        return Ok(json!({"imports": [], "certain": [], "packages": [], "symbols": [], "size": 0}));
    }
    ensure!(system::canonical(file)? == file, "behind a link");
    let source = fs::read_to_string(file)?;
    let unit = parse(&source, standalone::RISKS)?;
    let mut imports = std::collections::BTreeSet::new();
    let (mut certain, mut packages) = (vec![], vec![]);
    for uri in &unit.uris {
        let target = if uri.starts_with("dart:") {
            continue;
        } else if let Some(rest) = uri.strip_prefix("package:") {
            match rest.strip_prefix(own).and_then(|r| r.strip_prefix('/')) {
                Some(rest) => resolve(lib, rest)?,
                None => {
                    if !unit.conditional.contains(uri) {
                        packages.push(uri);
                    }
                    continue;
                }
            }
        } else {
            resolve(file.parent().context("folder")?, uri)?
        };
        let target = target.to_str().context("path is not UTF-8")?.to_owned();
        if !unit.conditional.contains(uri) {
            certain.push(target.clone());
        }
        imports.insert(target);
    }
    Ok(json!({
        "imports": imports,
        "certain": certain,
        "packages": packages,
        "symbols": unit.names,
        "size": source.encode_utf16().count(),
    }))
}

/// `start` and every file it reaches through `edge`, one of the lists of a node.
pub fn reach<'a>(graph: &'a Value, start: &'a str, edge: &str) -> Result<HashSet<&'a str>> {
    let mut todo = vec![start];
    let mut seen = HashSet::new();
    while let Some(path) = todo.pop() {
        if seen.insert(path) {
            for next in graph[path][edge]
                .as_array()
                .context("missing dependencies")?
            {
                todo.push(next.as_str().context("import")?);
            }
        }
    }
    Ok(seen)
}

/// Every project file that the suites reach, and what each one imports.
pub fn graph(
    suites: &std::collections::BTreeSet<String>,
    root: &Path,
    name: &str,
    lib: &Path,
) -> Result<Value> {
    let threads = thread::available_parallelism().map_or(1, |n| n.get());
    let mut nodes: HashMap<String, Value> = HashMap::new();
    let mut wave: Vec<String> = suites.iter().cloned().collect();
    while !wave.is_empty() {
        let next = AtomicUsize::new(0);
        let read = thread::scope(|scope| -> Result<Vec<(String, Value)>> {
            let tasks: Vec<_> = (0..threads.min(wave.len()))
                .map(|_| {
                    scope.spawn(|| {
                        let mut out = vec![];
                        while let Some(path) = wave.get(next.fetch_add(1, Relaxed)) {
                            let node = node(path, root, name, lib)
                                .with_context(|| format!("cannot follow {path}"))?;
                            out.push((path.clone(), node));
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
        let mut found = std::collections::BTreeSet::new();
        for (path, node) in read {
            for import in node["imports"].as_array().context("imports")? {
                found.insert(import.as_str().context("import")?.to_owned());
            }
            nodes.insert(path, node);
        }
        wave = found
            .into_iter()
            .filter(|p| !nodes.contains_key(p))
            .collect();
    }
    Ok(json!(nodes))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn directives_strings_and_comments() {
        let unit = parse(
            "\u{feff}#!/usr/bin/env dart\n/* a /* import 'no.dart'; */ */ // import 'no.dart';\n\
             @TestOn('browser')\n@a.Tags(['x'])\nlibrary a.b;\n\
             import 'a.dart' if (dart.library.io) \"b.dart\" if (x.y == 'z') 'c.dart' as if_ show D;\n\
             export r'd.dart' hide E; @other(f('x', g())) part 'e' '.dart'; part of 'no.dart';\n\
             final s = r'\\'; final t = '${{'k': \"${exit(1)}\"}} $runAsync$x \\' FontLoader';\n\
             const u = '''\n import 'no.dart'; '''; var Native_ = 0xFF; // Process\n\
             void f() { import('no.dart'); }",
            &["exit", "runAsync", "FontLoader", "Native", "Process"],
        )
        .unwrap();
        assert_eq!(
            unit.uris,
            ["a.dart", "b.dart", "c.dart", "d.dart", "e.dart"]
        );
        assert_eq!(unit.names, ["exit", "runAsync"].map(String::from).into());
        let names: Vec<_> = unit
            .annotations
            .iter()
            .map(|a| (a.class().0, a.first))
            .collect();
        assert_eq!(names, [("TestOn", true), ("a", true), ("other", false)]);
        // An annotated declaration is not an annotated file.
        let unit = parse("import 'a.dart';\n@Skip()\nvoid main() {}", &[]).unwrap();
        assert!(unit.annotations.is_empty() && unit.uris.len() == 1);
        for bad in [
            "import '$x.dart';",
            "/* ",
            "var x = 'a\n';",
            "var x = '${';",
        ] {
            assert!(parse(bad, &[]).is_err(), "{bad}");
        }
    }

    /// See dart_ui/probe/source_oracle.dart.
    #[test]
    #[ignore = "needs FUSE_ORACLE and FUSE_WORDS"]
    fn agrees_with_the_analyzer() {
        let text = fs::read_to_string(env::var("FUSE_ORACLE").unwrap()).unwrap();
        let oracle: HashMap<String, Value> = serde_json::from_str(&text).unwrap();
        let words = env::var("FUSE_WORDS").unwrap();
        let words: Vec<_> = words.split(',').collect();
        let mut wrong = vec![];
        for (path, expected) in &oracle {
            let found = parse(&fs::read_to_string(path).unwrap(), &words).map(|unit| {
                let mut names: Vec<_> = unit.names.into_iter().collect();
                names.sort();
                let annotations: Vec<_> = unit
                    .annotations
                    .iter()
                    .map(|a| a.path.last().cloned().unwrap_or_default())
                    .collect();
                json!({"uris": unit.uris, "names": names, "annotations": annotations})
            });
            if found.as_ref().ok() != Some(expected) {
                wrong.push(format!("{path}\n  {expected}\n  {found:?}"));
            }
        }
        println!("{} files, {} differ", oracle.len(), wrong.len());
        assert!(
            wrong.is_empty(),
            "{}",
            wrong[..wrong.len().min(9)].join("\n")
        );
    }

    #[test]
    fn relative_uris() {
        let base = Path::new("/a/b");
        assert_eq!(
            resolve(base, "../c/./d.dart").unwrap(),
            Path::new("/a/c/d.dart")
        );
        for bad in ["http://x", "a%20b.dart", "a\\b.dart"] {
            assert!(resolve(base, bad).is_err());
        }
    }
}
