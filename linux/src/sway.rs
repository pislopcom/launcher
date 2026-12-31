//! Sway's socket: `man 7 sway-ipc`.
use crate::windows::Id;
use serde_json::Value;
use std::io::{self, Read, Write};
use std::os::unix::net::UnixStream;
use std::time::Duration;

const MAGIC: &[u8] = b"i3-ipc";
const COMMAND: u32 = 0;
const SUBSCRIBE: u32 = 2;
const TREE: u32 = 4;

pub struct Sway(UnixStream);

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
        let r = s.ask(SUBSCRIBE, r#"["window","binding","shutdown"]"#)?;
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
    pub fn windows(&mut self) -> io::Result<Vec<Window>> { Ok(windows(&self.ask(TREE, "")?)) }
    /// A command that fails, such as for a window that just closed, is only noted.
    pub fn run(&mut self, command: &str) -> io::Result<()> {
        for r in self.ask(COMMAND, command)?.as_array().into_iter().flatten().filter(|r| r["success"] != true) {
            eprintln!("{command}: {}", r["error"].as_str().unwrap_or("failed"));
        }
        Ok(())
    }
}

#[derive(Clone, PartialEq, Debug, Default)]
pub struct Window { pub id: Id, pub app: String, pub title: String, pub away: bool, pub focused: bool }

/// The windows in Sway's tree. Each part of it lists what was used last first, so this is nearly the order of use, for windows from before Launcher started.
fn windows(n: &Value) -> Vec<Window> {
    fn walk(n: &Value, away: bool, out: &mut Vec<Window>) {
        let away = away || n["name"] == "__i3_scratch";
        let mut inside: Vec<&Value> = ["nodes", "floating_nodes"].iter().filter_map(|k| n[*k].as_array()).flatten().collect();
        if inside.is_empty() && n["pid"].is_i64() {
            let app = n["app_id"].as_str().or(n["window_properties"]["class"].as_str()).unwrap_or("").to_string();
            out.push(Window { id: n["id"].as_i64().unwrap_or(0), app, title: n["name"].as_str().unwrap_or("").to_string(), away, focused: n["focused"] == true });
        }
        inside.sort_by_key(|c| n["focus"].as_array().and_then(|f| f.iter().position(|id| *id == c["id"])).unwrap_or(usize::MAX));
        for c in inside { walk(c, away, out); }
    }
    let mut out = vec![];
    walk(n, false, &mut out);
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    #[test] fn reads_the_tree() {
        let win = |id: Id, focused: bool| json!({"type": "con", "id": id, "pid": 1, "app_id": "a", "name": "t", "focused": focused, "nodes": [], "floating_nodes": []});
        let w = windows(&json!({"type": "root", "focus": [2, 1], "nodes": [
            {"id": 1, "name": "__i3", "nodes": [{"id": 9, "name": "__i3_scratch", "nodes": [], "floating_nodes": [{"type": "floating_con", "id": 90, "pid": 1, "app_id": null, "window_properties": {"class": "X"}, "name": null, "nodes": []}]}]},
            {"id": 2, "name": "A", "focus": [4, 3], "nodes": [
                {"id": 3, "name": "1", "nodes": [win(10, false)]},
                {"id": 4, "name": "2", "focus": [12, 11], "nodes": [win(11, false)], "floating_nodes": [win(12, true)]}]}]}));
        assert_eq!(w.iter().map(|w| w.id).collect::<Vec<_>>(), [12, 11, 10, 90]);
        assert!(w[0].focused && !w[0].away && w[3].away && w[3].app == "X" && w[3].title.is_empty());
    }
}
