//! Keys to go to the open windows. Sway tells which key was pressed (`sway.conf`), Waybar shows the icons and fuzzel the list.
mod icons;
mod rows;
mod sway;

use icons::Apps;
use rows::{Direction, Id, Letters, Rows};
use serde_json::{Value, json};
use std::collections::HashSet;
use std::io::{self, Read, Write};
use std::path::PathBuf;
use std::process::{self, Child, Command, Stdio};
use std::sync::mpsc::{Sender, channel};
use std::{env, fs, thread};
use sway::{Sway, Tree, focus};

enum Heard {
    Sway(u32, Value),
    /// The list with this number closed, with the row that was chosen
    Chosen(u32, Option<usize>),
    Lost(io::Error),
}

struct List { number: u32, windows: Vec<Id>, program: Child }

struct App {
    sway: Sway, heard: Sender<Heard>, dir: PathBuf, socket: String,
    tree: Tree, rows: Rows, letters: Letters, apps: Apps,
    /// Windows in the order they were used, the last one at the end
    recent: Vec<Id>,
    current: Option<Id>, list: Option<List>, lists: u32, saved: String, drawn: String,
}

impl App {
    /// The order from before a restart. Sway's numbers are only good for as long as it runs.
    fn restore(&mut self) {
        let Some(v) = fs::read_to_string(self.dir.join("rows.json")).ok().and_then(|t| serde_json::from_str::<Value>(&t).ok()).filter(|v| v["socket"] == *self.socket) else { return };
        let ids = |v: &Value| v.as_array().into_iter().flatten().filter_map(Value::as_i64).collect::<Vec<_>>();
        self.rows = Rows(v["rows"].as_array().into_iter().flatten().map(ids).collect());
        self.recent = ids(&v["recent"]);
    }
    fn save(&mut self) -> io::Result<()> {
        let text = json!({"socket": self.socket, "rows": self.rows.0, "recent": self.recent}).to_string();
        if self.saved != text { icons::write(&self.dir.join("rows.json"), &text)?; self.saved = text; }
        Ok(())
    }

    fn refresh(&mut self) -> io::Result<()> {
        let mut tree = self.sway.tree()?;
        let mut known: HashSet<Id> = self.rows.all().into_iter().collect();
        // Another one can open in the meantime, so until there is nothing left to do. Each is moved once at most.
        loop {
            let spread = tree.spread(|id| known.contains(&id));
            if spread.is_empty() { break }
            for (id, commands) in spread { known.insert(id); self.sway.run(&commands)?; }
            tree = self.sway.tree()?;
        }
        let open: Vec<Id> = tree.windows.iter().map(|w| w.id).collect();
        self.rows.update(&open, self.current);
        self.recent.retain(|id| open.contains(id));
        // While nothing has the focus, the window used last is still the one that new ones join.
        if let Some(id) = tree.current() { self.current = Some(id); self.used(id); }
        else if self.current.is_some_and(|c| !open.contains(&c)) { self.current = None; }
        self.tree = tree;
        self.save()?;
        self.draw()
    }
    fn used(&mut self, id: Id) { self.recent.retain(|r| *r != id); self.recent.push(id); }
    fn away(&self) -> HashSet<Id> { self.tree.windows.iter().filter(|w| w.away).map(|w| w.id).collect() }
    fn order(&self) -> Vec<Id> { rows::order(self.tree.current(), &self.recent, &self.rows.all(), &self.away()) }

    /// Writes what Waybar shows, and tells it.
    fn draw(&mut self) -> io::Result<()> {
        let (mut out, mut n) = (vec![], 0);
        for (y, row) in self.rows.0.iter().enumerate() {
            if y > 0 { out.push(json!({"path": icons::gap(&self.dir)?, "marker": "gap"})); }
            for w in row.iter().filter_map(|id| self.tree.window(*id)) {
                n += 1;
                let app = self.apps.get(&w.app);
                let marker = if w.focused { "current" } else if w.urgent { "urgent" } else if w.away { "away" } else { "window" };
                out.push(json!({"path": icons::picture(&self.dir, (n <= 10).then_some(n), app)?, "marker": marker, "tooltip": app.name, "on-click": format!("swaymsg '{}'", focus(w.id))}));
            }
        }
        let text = Value::Array(out).to_string();
        if self.drawn == text { return Ok(()) }
        icons::write(&self.dir.join("icons.json"), &text)?;
        self.drawn = text;
        // -H: one that is just starting has no handler yet, and the signal would end it. It reads the file by itself.
        let mut p = match Command::new("pkill").args(["-H", "-RTMIN+8", "-x", "waybar"]).spawn() { Ok(p) => p, Err(e) => { eprintln!("pkill: {e}"); return Ok(()) } };
        p.wait().map(|_| ())
    }

    fn go(&mut self, id: Option<Id>) -> io::Result<()> {
        let Some(id) = id else { return Ok(()) };
        self.sway.run(&[focus(id)])?;
        self.refresh()
    }

    // MARK: The list

    fn show(&mut self) -> io::Result<()> {
        let mut named = vec![];
        for w in &self.tree.windows { named.push((w.id, self.apps.get(&w.app).name.clone())); }
        self.letters.update(&named);
        let windows = self.order();
        let mut lines = String::new();
        for w in windows.iter().filter_map(|id| self.tree.window(*id)) {
            let app = self.apps.get(&w.app);
            let letter = self.letters.of.get(&w.id).map_or(' ', |c| c.to_ascii_uppercase());
            // A control character in a title would start a new row or another icon.
            let title: String = w.title.chars().map(|c| if c.is_control() { ' ' } else { c }).collect();
            lines += &format!("{letter}  {}  {title}\0icon\x1f{},application-x-executable\n", app.name, app.icon);
        }
        // The one used before the window in use is chosen at first.
        let first = if self.tree.current().is_some() && windows.len() > 1 { "1" } else { "0" };
        let started = Command::new("fuzzel").args(["--dmenu", "--index", "--minimal-lines", "--select-index", first]).stdin(Stdio::piped()).stdout(Stdio::piped()).spawn();
        let mut program = match started { Ok(p) => p, Err(e) => { eprintln!("fuzzel: {e}"); return self.sway.run(&["mode default".into()]) } };
        let (stdin, stdout) = (program.stdin.take(), program.stdout.take());
        self.lists += 1;
        let (number, heard) = (self.lists, self.heard.clone());
        thread::spawn(move || {
            if let Some(mut i) = stdin { let _ = i.write_all(lines.as_bytes()); }
            let mut text = String::new();
            if let Some(mut o) = stdout { let _ = o.read_to_string(&mut text); }
            let _ = heard.send(Heard::Chosen(number, text.trim().parse().ok()));
        });
        self.list = Some(List { number, windows, program });
        Ok(())
    }
    fn close(&mut self) -> io::Result<()> {
        if let Some(mut l) = self.list.take() { let _ = l.program.kill(); let _ = l.program.wait(); }
        self.sway.run(&["mode default".into()])
    }

    // MARK: What happens

    /// What a key asks for, as in `sway.conf`
    fn does(&mut self, what: &str) -> io::Result<()> {
        // Two keys can follow each other faster than Sway's events are read.
        self.refresh()?;
        let words: Vec<&str> = what.split_whitespace().collect();
        match words[..] {
            ["window", n] => {
                let id = n.parse::<usize>().ok().and_then(|n| self.rows.all().get(n.wrapping_sub(1)).copied());
                if self.list.is_some() { self.close()?; }
                self.go(id)
            }
            ["go", d] => { let id = Direction::named(d).and_then(|d| self.rows.next(d, self.tree.current(), &self.away())); self.go(id) }
            ["move", d] => {
                if let (Some(d), Some(id)) = (Direction::named(d), self.tree.current()) { self.rows.shift(id, d); }
                self.save()?;
                self.draw()
            }
            ["back"] => {
                if self.list.is_some() { self.close()?; }
                let id = self.order().into_iter().find(|id| Some(*id) != self.tree.current());
                self.go(id)
            }
            ["place", side] => {
                let Some(id) = self.tree.current() else { return Ok(()) };
                let commands = if side == "whole" { self.tree.whole(id) } else { self.tree.place(id, side == "right", &self.order()) };
                self.sway.run(&commands)?;
                self.refresh()
            }
            ["list"] if self.list.is_none() => self.show(),
            ["list" | "close"] => self.close(),
            ["letter", l] => {
                let Some(open) = &self.list else { return Ok(()) };
                match open.windows.iter().copied().find(|id| self.letters.of.get(id).is_some_and(|c| l.starts_with(*c))) { Some(id) => { self.close()?; self.go(Some(id)) } None => Ok(()) }
            }
            _ => { eprintln!("Unknown: {what}"); Ok(()) }
        }
    }
    fn hear(&mut self, h: Heard) -> io::Result<()> {
        let (kind, e) = match h {
            Heard::Lost(e) => return Err(e),
            // An older list was closed by a key, which did its own thing.
            Heard::Chosen(n, _) if self.list.as_ref().is_none_or(|l| l.number != n) => return Ok(()),
            Heard::Chosen(_, row) => {
                let id = self.list.as_ref().and_then(|l| l.windows.get(row?).copied());
                self.close()?;
                return self.go(id);
            }
            Heard::Sway(kind, e) => (kind & 0x7fff_ffff, e),
        };
        match kind {
            5 => if let Some(w) = asked(e["binding"]["command"].as_str()) { self.does(w)? },
            7 => if let Some(w) = asked(e["payload"].as_str()) { self.does(w)? },
            6 => process::exit(0),
            3 => {
                let (what, id) = (e["change"].as_str().unwrap_or(""), e["container"]["id"].as_i64());
                // Titles change all the time. The list reads them when it opens.
                if what == "title" { return Ok(()) }
                // The tree may be further already: this one was in use in between.
                if let ("focus", Some(id)) = (what, id) { self.used(id); }
                let was = self.current;
                self.refresh()?;
                // The window in use closed or was put away, and an empty screen is left: go to the one used before, on this screen if there is one.
                if matches!(what, "close" | "move") && id == was && self.tree.current().is_none() {
                    let left: Vec<Id> = self.order().into_iter().filter(|id| !self.away().contains(id)).collect();
                    let next = left.iter().find(|id| self.tree.window(**id).is_some_and(|w| w.output == self.tree.output)).or(left.first()).copied();
                    self.go(next)?;
                }
            }
            _ => self.refresh()?,
        }
        Ok(())
    }
}

/// `nop launcher go left`, also after other commands, or the same in a tick
fn asked(command: Option<&str>) -> Option<&str> { command?.rsplit(';').find_map(|c| c.trim().trim_start_matches("nop ").trim().strip_prefix("launcher ")) }

/// Only for this user, and gone after logging out. Each display has its own.
fn folder() -> io::Result<PathBuf> {
    let dir = env::var_os("XDG_RUNTIME_DIR").ok_or_else(|| io::Error::other("XDG_RUNTIME_DIR isn't set"))?;
    let display = env::var("WAYLAND_DISPLAY").unwrap_or_default().replace('/', "_");
    let dir = PathBuf::from(dir).join("pislop-launcher").join(display);
    fs::create_dir_all(&dir)?;
    Ok(dir)
}

fn run() -> io::Result<()> {
    let dir = folder()?;
    // Only one copy: two would both answer each key.
    let lock = fs::File::create(dir.join("lock"))?;
    if lock.try_lock().is_err() { return Err(io::Error::other("it is running already")) }
    let (sway, mut events) = (Sway::connect()?, Sway::events()?);
    let (heard, all) = channel();
    let to = heard.clone();
    thread::spawn(move || loop {
        let (h, last) = match events.read() { Ok((kind, e)) => (Heard::Sway(kind, e), false), Err(e) => (Heard::Lost(e), true) };
        if to.send(h).is_err() || last { return }
    });
    let mut app = App {
        sway, heard, dir, socket: env::var("SWAYSOCK").unwrap_or_default(), tree: Tree::default(), rows: Rows::default(), letters: Letters::default(), apps: Apps::default(),
        recent: vec![], current: None, list: None, lists: 0, saved: String::new(), drawn: String::new(),
    };
    app.restore();
    // In case it stopped while the list was open
    app.close()?;
    app.refresh()?;
    for h in all { app.hear(h)?; }
    Ok(())
}

fn main() {
    match env::args().nth(1).as_deref() {
        None => if let Err(e) = run() { eprintln!("Launcher: {e}"); process::exit(1) },
        Some("--icons") => println!("{}", folder().and_then(|d| fs::read_to_string(d.join("icons.json"))).unwrap_or_else(|_| "[]".into())),
        Some("--version") => println!("Launcher {}", env!("CARGO_PKG_VERSION")),
        Some(_) => { eprintln!("Without arguments it runs in the background, inside Sway.\n--icons    prints the icons for Waybar\n--version  prints the version"); process::exit(2) }
    }
}

#[cfg(test)]
mod tests {
    use super::asked;
    #[test] fn keys() {
        assert_eq!(asked(Some("nop launcher go left")), Some("go left"));
        assert_eq!(asked(Some("mode default; nop launcher close")), Some("close"));
        assert_eq!(asked(Some("launcher window 3")), Some("window 3"));
        assert_eq!((asked(Some("exec launcher x")), asked(Some("focus left")), asked(None)), (None, None, None));
    }
}
