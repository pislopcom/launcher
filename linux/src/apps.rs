//! Names and icons of apps, from their desktop files.
use std::collections::HashMap;
use std::path::PathBuf;
use std::{env, fs};

#[derive(Clone, Default, PartialEq, Debug)]
pub struct Entry { pub id: String, pub name: String, pub icon: String, program: String, class: String }

impl Entry {
    fn read(id: &str, text: &str) -> Self {
        // Only the first part is about the app. Others are for actions such as a new window.
        let main = text.split("\n[").next().unwrap_or("");
        let get = |k: &str| main.lines().find_map(|l| l.strip_prefix(k)?.strip_prefix('=')).unwrap_or("").trim().to_string();
        let program = get("Exec").split_whitespace().next().and_then(|p| p.trim_matches('"').rsplit('/').next()).unwrap_or("").to_lowercase();
        Self { id: id.to_lowercase(), name: get("Name"), icon: get("Icon"), program, class: get("StartupWMClass").to_lowercase() }
    }
}

/// The desktop file for the name a window gives: that of the file, its last part, the class it announces, or the program
fn find<'a>(all: &'a [Entry], app: &str) -> Option<&'a Entry> {
    let want = app.to_lowercase();
    if want.is_empty() { return None }
    let tests: [fn(&Entry) -> &str; 5] = [|e| &e.id, |e| &e.class, |e| e.id.rsplit('.').next().unwrap_or(""), |e| &e.program, |e| &e.name];
    tests.iter().find_map(|t| all.iter().find(|e| t(e).eq_ignore_ascii_case(&want)))
}

/// Folders for data, the user's own first
fn data() -> Vec<PathBuf> {
    let own = env::var_os("XDG_DATA_HOME").map(PathBuf::from).or_else(|| Some(PathBuf::from(env::var_os("HOME")?).join(".local/share")));
    let all = env::var_os("XDG_DATA_DIRS").filter(|d| !d.is_empty()).unwrap_or_else(|| "/usr/local/share:/usr/share".into());
    own.into_iter().chain(env::split_paths(&all)).collect()
}

fn installed() -> Vec<Entry> {
    let mut out = vec![];
    for dir in data() {
        for f in fs::read_dir(dir.join("applications")).into_iter().flatten().flatten() {
            let p = f.path();
            if p.extension().is_none_or(|e| e != "desktop") { continue }
            if let (Some(id), Ok(text)) = (p.file_stem().and_then(|s| s.to_str()), fs::read_to_string(&p)) { out.push(Entry::read(id, &text)); }
        }
    }
    out
}

#[derive(Default)]
pub struct Apps(HashMap<String, Entry>);
impl Apps {
    /// A new app is looked up once.
    pub fn get(&mut self, app: &str) -> &Entry {
        self.0.entry(app.to_string()).or_insert_with(|| {
            let mut e = find(&installed(), app).cloned().unwrap_or_default();
            if e.name.is_empty() { e.name = if app.is_empty() { "Unknown".into() } else { app.to_string() } }
            e
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test] fn desktop_files() {
        let all = [Entry::read("org.x.Files", "[Desktop Entry]\nName=Files\nName[de]=Dateien\nExec=\"/usr/bin/fm\" %U\nIcon=fm\n\n[Desktop Action new]\nName=New Window\nIcon=other"),
            Entry::read("code", "[Desktop Entry]\nExec=/opt/c/code\nStartupWMClass=Code-X\nName=Code")];
        assert_eq!((all[0].name.as_str(), all[0].icon.as_str(), all[0].program.as_str()), ("Files", "fm", "fm"));
        assert_eq!(["org.x.files", "files", "fm", "code-x", "nothing", ""].map(|a| find(&all, a).map(|e| e.name.as_str())), [Some("Files"), Some("Files"), Some("Files"), Some("Code"), None, None]);
    }
}
