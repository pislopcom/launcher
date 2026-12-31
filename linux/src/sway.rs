//! Sway's socket: `man 7 sway-ipc`.
use crate::rows::Id;
use serde_json::Value;
use std::io::{self, Read, Write};
use std::os::unix::net::UnixStream;
use std::time::Duration;

const MAGIC: &[u8] = b"i3-ipc";
const COMMAND: u32 = 0;
const SUBSCRIBE: u32 = 2;
const TREE: u32 = 4;

pub struct Sway(pub UnixStream);

impl Sway {
    pub fn connect() -> io::Result<Self> {
        let path = std::env::var_os("SWAYSOCK").ok_or_else(|| io::Error::other("SWAYSOCK isn't set: start this inside Sway"))?;
        let s = UnixStream::connect(path)?;
        s.set_read_timeout(Some(Duration::from_secs(5)))?;
        Ok(Self(s))
    }
    /// A second connection, on which only events arrive
    pub fn events() -> io::Result<Self> {
        let mut s = Self::connect()?;
        let r = s.ask(SUBSCRIBE, r#"["window","workspace","binding","tick","shutdown"]"#)?;
        if r["success"] != true { return Err(io::Error::other("Sway refused the subscription")) }
        s.0.set_read_timeout(None)?;
        Ok(s)
    }
    fn ask(&mut self, kind: u32, body: &str) -> io::Result<Value> {
        let mut m = MAGIC.to_vec();
        m.extend((body.len() as u32).to_ne_bytes());
        m.extend(kind.to_ne_bytes());
        m.extend(body.as_bytes());
        self.0.write_all(&m)?;
        Ok(self.read()?.1)
    }
    pub fn read(&mut self) -> io::Result<(u32, Value)> {
        let mut head = [0; 14];
        self.0.read_exact(&mut head)?;
        if &head[..6] != MAGIC { return Err(io::Error::other("not an answer from Sway")) }
        let n = |at: usize| u32::from_ne_bytes(head[at..at + 4].try_into().unwrap());
        let mut body = vec![0; n(6) as usize];
        self.0.read_exact(&mut body)?;
        Ok((n(10), serde_json::from_slice(&body)?))
    }
    pub fn tree(&mut self) -> io::Result<Tree> { Ok(Tree::of(&self.ask(TREE, "")?)) }
    /// Runs one command after the other. If one fails, such as for a window that just closed, the rest would go to the wrong place.
    pub fn run(&mut self, commands: &[String]) -> io::Result<()> {
        for c in commands {
            for r in self.ask(COMMAND, c)?.as_array().into_iter().flatten().filter(|r| r["success"] != true) {
                eprintln!("{c}: {}", r["error"].as_str().unwrap_or("failed"));
                return Ok(());
            }
        }
        Ok(())
    }
}

#[derive(Clone, PartialEq, Debug, Default)]
pub struct Window { pub id: Id, pub app: String, pub title: String, pub workspace: String, pub output: String, pub floating: bool, pub away: bool, pub urgent: bool, pub focused: bool }

/// What matters of Sway's tree. In a workspace, windows are from left to right.
#[derive(Default, Debug)]
pub struct Tree {
    pub windows: Vec<Window>,
    pub workspaces: Vec<String>,
    /// The output in use
    pub output: String,
}

impl Tree {
    pub fn of(root: &Value) -> Self {
        let mut t = Self::default();
        t.walk(root, &Window::default());
        t
    }
    fn walk(&mut self, n: &Value, at: &Window) {
        let text = |v: &Value| v.as_str().unwrap_or("").to_string();
        let mut at = at.clone();
        match n["type"].as_str() {
            Some("output") => at.output = text(&n["name"]),
            Some("workspace") => {
                at.workspace = text(&n["name"]);
                at.away = at.workspace == "__i3_scratch";
                self.workspaces.push(at.workspace.clone());
            }
            Some("floating_con") => at.floating = true,
            _ => {}
        }
        let focused = n["focused"] == true;
        if focused { self.output = at.output.clone(); }
        let children: Vec<&Value> = ["nodes", "floating_nodes"].iter().filter_map(|k| n[*k].as_array()).flatten().collect();
        if children.is_empty() && n["pid"].as_i64().is_some() && !at.workspace.is_empty() {
            let app = n["app_id"].as_str().or(n["window_properties"]["class"].as_str()).unwrap_or("").to_string();
            self.windows.push(Window { id: n["id"].as_i64().unwrap_or(0), app, title: text(&n["name"]), urgent: n["urgent"] == true, focused, ..at });
            return;
        }
        for c in children { self.walk(c, &at); }
    }
    pub fn window(&self, id: Id) -> Option<&Window> { self.windows.iter().find(|w| w.id == id) }
    pub fn current(&self) -> Option<Id> { self.windows.iter().find(|w| w.focused).map(|w| w.id) }
    /// The tiled windows of a workspace
    pub fn beside(&self, workspace: &str) -> Vec<Id> {
        self.windows.iter().filter(|w| w.workspace == workspace && !w.floating && !w.away).map(|w| w.id).collect()
    }
    fn free_name(&self, id: Id, taken: &[String]) -> String {
        (0..).map(|n| if n == 0 { format!("w{id}") } else { format!("w{id}-{n}") }).find(|n| !self.workspaces.contains(n) && !taken.contains(n)).unwrap()
    }
    /// The commands that give a window a workspace of its own, on the output it is on. Sway makes new ones on the output in use.
    fn alone(&self, w: &Window, taken: &mut Vec<String>) -> Vec<String> {
        let name = self.free_name(w.id, taken);
        let mut out = vec![];
        if w.output != self.output { out.push(focus(w.id)); }
        out.push(format!("[con_id={}] move container to workspace {name}", w.id));
        if w.focused { out.push(focus(w.id)); }
        if w.output != self.output { out.extend(self.current().map(focus)); }
        taken.push(name);
        out
    }
    /// Gives each new window the whole screen: the commands for each. Those already `known` stay where they are: the user put them there.
    pub fn spread(&self, known: impl Fn(Id) -> bool) -> Vec<(Id, Vec<String>)> {
        let (mut out, mut taken) = (vec![], vec![]);
        for ws in &self.workspaces {
            let mut there = self.beside(ws);
            for w in self.windows.iter().filter(|w| !w.away && !w.floating && w.workspace == *ws && !known(w.id)).collect::<Vec<_>>().into_iter().rev() {
                if there.len() < 2 { break }
                there.retain(|id| *id != w.id);
                out.push((w.id, self.alone(w, &mut taken)));
            }
        }
        out
    }
    /// Puts the window in use at the left or right of the one used before on the same screen.
    pub fn place(&self, id: Id, right: bool, order: &[Id]) -> Vec<String> {
        let Some(w) = self.window(id).filter(|w| !w.floating) else { return vec![] };
        let to = if right { "right" } else { "left" };
        let row = self.beside(&w.workspace);
        if row.len() > 1 {
            // Past the edge Sway would send it to the next screen.
            let edge = if right { row.last() } else { row.first() };
            return if edge == Some(&id) { vec![] } else { vec![format!("[con_id={id}] move {to}")] };
        }
        let Some(other) = order.iter().filter_map(|o| self.window(*o)).find(|o| o.id != id && !o.floating && !o.away && o.output == w.output) else { return vec![] };
        // Sway puts it at the right of the window in use there, so that one has to be `other`.
        let mut out = vec![focus(other.id), format!("[con_id={}] splith", other.id), format!("[con_id={id}] move container to workspace {}", quoted(&other.workspace)), focus(id)];
        if !right { out.push(format!("[con_id={id}] move left")); }
        out
    }
    /// Gives a window the whole screen again.
    pub fn whole(&self, id: Id) -> Vec<String> {
        match self.window(id) { Some(w) if !w.floating && self.beside(&w.workspace).len() > 1 => self.alone(w, &mut vec![]), _ => vec![] }
    }
}

fn quoted(s: &str) -> String { format!("\"{}\"", s.replace('\\', "\\\\").replace('"', "\\\"")) }
pub fn focus(id: Id) -> String { format!("[con_id={id}] focus") }

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    fn win(id: Id, focused: bool) -> Value { json!({"type": "con", "id": id, "pid": 1, "app_id": "a", "name": "t", "focused": focused, "nodes": [], "floating_nodes": []}) }
    fn tree(a: Vec<Value>, b: Vec<Value>, other: Vec<Value>) -> Tree {
        Tree::of(&json!({"type": "root", "nodes": [
            {"type": "output", "name": "__i3", "nodes": [{"type": "workspace", "name": "__i3_scratch", "nodes": [], "floating_nodes": [{"type": "floating_con", "id": 90, "pid": 1, "app_id": null, "window_properties": {"class": "X"}, "name": null, "nodes": []}]}]},
            {"type": "output", "name": "A", "nodes": [{"type": "workspace", "name": "1", "nodes": a}, {"type": "workspace", "name": "2", "nodes": b}]},
            {"type": "output", "name": "B", "nodes": [{"type": "workspace", "name": "3", "nodes": other}]}]}))
    }
    #[test] fn reads_the_tree() {
        let t = tree(vec![win(1, true)], vec![json!({"type": "con", "nodes": [win(2, false), win(3, false)]})], vec![]);
        assert_eq!(t.windows.iter().map(|w| w.id).collect::<Vec<_>>(), [90, 1, 2, 3]);
        assert!(t.window(90).is_some_and(|w| w.away && w.app == "X") && t.current() == Some(1) && t.output == "A");
        assert_eq!(t.beside("2"), [2, 3]);
    }
    #[test] fn new_windows_get_the_screen() {
        let t = tree(vec![win(1, false), win(4, true)], vec![win(2, false)], vec![]);
        let commands = |t: &Tree| t.spread(|id| id != 4 && id != 3).into_iter().flat_map(|s| s.1).collect::<Vec<_>>();
        assert_eq!(commands(&t), ["[con_id=4] move container to workspace w4", "[con_id=4] focus"]);
        assert!(t.spread(|_| true).is_empty(), "windows put side by side stay");
        assert_eq!(t.spread(|_| false).iter().map(|s| s.0).collect::<Vec<_>>(), [4], "one stays at the start");
        let t = tree(vec![win(1, true)], vec![], vec![win(2, false), win(3, false)]);
        assert_eq!(commands(&t), ["[con_id=3] focus", "[con_id=3] move container to workspace w3", "[con_id=1] focus"], "on its own screen");
    }
    #[test] fn side_by_side() {
        let t = tree(vec![win(1, true)], vec![win(2, false)], vec![win(3, false)]);
        assert_eq!(t.place(1, false, &[1, 3, 2]), ["[con_id=2] focus", "[con_id=2] splith", "[con_id=1] move container to workspace \"2\"", "[con_id=1] focus", "[con_id=1] move left"]);
        assert!(t.place(3, true, &[3, 1, 2]).is_empty(), "nothing else on that screen");
        let t = tree(vec![win(1, true), win(2, false)], vec![], vec![]);
        assert!(t.place(1, false, &[1, 2]).is_empty() && t.place(1, true, &[1, 2]) == ["[con_id=1] move right"] && t.whole(1).len() == 2);
        assert!(tree(vec![win(1, true)], vec![], vec![]).whole(1).is_empty());
    }
}
