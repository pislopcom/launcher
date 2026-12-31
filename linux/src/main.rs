//! A list of the open windows, the one used last first. Sway tells when its key was pressed (`sway.conf`), and fuzzel shows it.
mod apps;
mod sway;
mod windows;

use apps::Apps;
use serde_json::Value;
use std::collections::HashSet;
use std::io::{self, Read, Write};
use std::path::PathBuf;
use std::process::{self, Child, Command, Stdio};
use std::sync::mpsc::{Sender, channel};
use std::{env, fs, thread};
use sway::Sway;
use windows::{Id, Letters};

enum Heard {
    Sway(u32, Value),
    /// The list with this number closed, with the row that was chosen
    Chosen(u32, Option<usize>),
    Lost(io::Error),
}

struct List { number: u32, windows: Vec<Id>, previous: Option<Id>, program: Child }

struct App {
    sway: Sway, heard: Sender<Heard>, letters: Letters, apps: Apps,
    /// Windows in the order they were used, the last one at the end
    recent: Vec<Id>,
    list: Option<List>, lists: u32,
}

impl App {
    fn show(&mut self) -> io::Result<()> {
        let all = self.sway.windows()?;
        let (open, away): (Vec<Id>, HashSet<Id>) = (all.iter().map(|w| w.id).collect(), all.iter().filter(|w| w.away).map(|w| w.id).collect());
        self.recent.retain(|id| open.contains(id));
        let mut named = vec![];
        for w in &all { named.push((w.id, self.apps.get(&w.app).name.clone())); }
        self.letters.update(&named);
        let current = all.iter().find(|w| w.focused).map(|w| w.id);
        let windows = windows::order(current, &self.recent, &open, &away);
        let mut lines = String::new();
        for w in windows.iter().filter_map(|id| all.iter().find(|w| w.id == *id)) {
            let app = self.apps.get(&w.app);
            let letter = self.letters.of.get(&w.id).map_or(' ', |c| c.to_ascii_uppercase());
            // A control character in a title would start a new row or another icon.
            let title: String = w.title.chars().map(|c| if c.is_control() { ' ' } else { c }).collect();
            lines += &format!("{letter}  {}  {title}\0icon\x1f{}\n", app.name, app.icon);
        }
        // The window used before the one in use is chosen at first.
        let first = usize::from(current.is_some() && windows.len() > 1);
        let started = Command::new("fuzzel").args(["--dmenu", "--index", "--minimal-lines", "--select-index", &first.to_string()]).stdin(Stdio::piped()).stdout(Stdio::piped()).spawn();
        let mut program = match started { Ok(p) => p, Err(e) => { eprintln!("fuzzel: {e}"); return self.close() } };
        let (stdin, stdout) = (program.stdin.take(), program.stdout.take());
        self.lists += 1;
        let (number, heard) = (self.lists, self.heard.clone());
        thread::spawn(move || {
            if let Some(mut i) = stdin { let _ = i.write_all(lines.as_bytes()); }
            let mut text = String::new();
            if let Some(mut o) = stdout { let _ = o.read_to_string(&mut text); }
            let _ = heard.send(Heard::Chosen(number, text.trim().parse().ok()));
        });
        self.list = Some(List { number, previous: windows.get(first).copied(), windows, program });
        Ok(())
    }
    fn close(&mut self) -> io::Result<()> {
        if let Some(mut l) = self.list.take() { let _ = l.program.kill(); let _ = l.program.wait(); }
        self.sway.run("mode default")
    }
    fn go(&mut self, id: Option<Id>) -> io::Result<()> {
        self.close()?;
        match id { Some(id) => self.sway.run(&format!("[con_id={id}] focus")), None => Ok(()) }
    }
    /// What a key asks for, as in `sway.conf`
    fn does(&mut self, what: &str) -> io::Result<()> {
        match (what.split_whitespace().collect::<Vec<_>>()[..].as_ref(), &self.list) {
            (["list"], None) => self.show(),
            (["list" | "close"], _) => self.close(),
            (["previous"], Some(l)) => { let id = l.previous; self.go(id) }
            (["letter", c], Some(l)) => match l.windows.iter().copied().find(|id| self.letters.of.get(id).is_some_and(|l| c.starts_with(*l))) { Some(id) => self.go(Some(id)), None => Ok(()) },
            // The list closed in the meantime.
            (["previous"] | ["letter", _], None) => Ok(()),
            _ => { eprintln!("Unknown: {what}"); Ok(()) }
        }
    }
    fn hear(&mut self, h: Heard) -> io::Result<()> {
        match h {
            Heard::Lost(e) => Err(e),
            // An older list was closed by a key, which did its own thing.
            Heard::Chosen(n, row) => match &self.list { Some(l) if l.number == n => { let id = row.and_then(|r| l.windows.get(r).copied()); self.go(id) } _ => Ok(()) },
            Heard::Sway(kind, e) => match kind & 0x7fff_ffff {
                3 if e["change"] == "focus" => {
                    if let Some(id) = e["container"]["id"].as_i64() { self.recent.retain(|r| *r != id); self.recent.push(id); }
                    // Of windows that closed. The list takes them out as well.
                    if self.recent.len() > 300 { self.recent.drain(..100); }
                    Ok(())
                }
                5 => match asked(e["binding"]["command"].as_str()) { Some(w) => self.does(w), None => Ok(()) },
                6 => process::exit(0),
                _ => Ok(()),
            },
        }
    }
}

/// `nop launcher list`, also after other commands
fn asked(command: Option<&str>) -> Option<&str> { command?.rsplit(';').find_map(|c| c.trim().strip_prefix("nop launcher ")) }

fn run() -> io::Result<()> {
    // Only one copy: two would both answer each key.
    let dir = env::var_os("XDG_RUNTIME_DIR").ok_or_else(|| io::Error::other("XDG_RUNTIME_DIR isn't set"))?;
    let display = env::var("WAYLAND_DISPLAY").unwrap_or_default().replace('/', "_");
    let lock = fs::File::create(PathBuf::from(dir).join(format!("pislop-launcher-{display}.lock")))?;
    if lock.try_lock().is_err() { return Err(io::Error::other("it is running already")) }
    let (sway, mut events) = (Sway::connect()?, Sway::events()?);
    let (heard, all) = channel();
    let to = heard.clone();
    thread::spawn(move || loop {
        let (h, last) = match events.read() { Ok((kind, e)) => (Heard::Sway(kind, e), false), Err(e) => (Heard::Lost(e), true) };
        if to.send(h).is_err() || last { return }
    });
    let mut app = App { sway, heard, letters: Letters::default(), apps: Apps::default(), recent: vec![], list: None, lists: 0 };
    // In case it stopped while the list was open
    app.close()?;
    app.recent = app.sway.windows()?.into_iter().rev().filter(|w| !w.away).map(|w| w.id).collect();
    for h in all { app.hear(h)?; }
    Ok(())
}

fn main() {
    match env::args().nth(1).as_deref() {
        None => if let Err(e) = run() { eprintln!("Launcher: {e}"); process::exit(1) },
        Some("--version") => println!("Launcher {}", env!("CARGO_PKG_VERSION")),
        Some(_) => { eprintln!("Without arguments it runs in the background, inside Sway. --version prints the version."); process::exit(2) }
    }
}

#[cfg(test)]
mod tests {
    use super::asked;
    #[test] fn keys() {
        assert_eq!(asked(Some("nop launcher letter b")), Some("letter b"));
        assert_eq!(asked(Some("mode default; nop launcher close")), Some("close"));
        assert_eq!((asked(Some("exec launcher x")), asked(Some("focus left")), asked(None)), (None, None, None));
    }
}
