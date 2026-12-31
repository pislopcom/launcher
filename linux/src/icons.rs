//! Names and icons of apps from their desktop files, and the pictures with a number that Waybar shows.
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::{env, fs, io};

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

/// The file of an icon. Apps put theirs in hicolor; for those of the desktop a few common themes are tried.
fn file(icon: &str) -> Option<PathBuf> {
    if icon.is_empty() { return None }
    if icon.starts_with('/') { return Some(PathBuf::from(icon)).filter(|p| p.is_file()) }
    let sizes = ["scalable", "64x64", "48x48", "128x128", "256x256", "512x512", "32x32", "24x24", "16x16"];
    let dirs = data();
    let hicolor = sizes.iter().flat_map(|s| dirs.iter().map(move |d| d.join("icons/hicolor").join(s).join("apps")));
    let themes = ["breeze/apps/48", "breeze/apps/64", "Adwaita/scalable/apps", "Papirus/64x64/apps"].iter().flat_map(|t| dirs.iter().map(move |d| d.join("icons").join(t)));
    let old = dirs.iter().map(|d| d.join("pixmaps"));
    hicolor.chain(themes).chain(old).flat_map(|d| ["svg", "png"].map(|e| d.join(format!("{icon}.{e}")))).find(|p| p.is_file())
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

fn base64(b: &[u8]) -> String {
    const A: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    b.chunks(3).flat_map(|c| {
        let n = c.iter().fold(0u32, |n, b| n << 8 | *b as u32) << (8 * (3 - c.len()));
        (0..4).map(move |i| if i > c.len() { '=' } else { A[(n >> (18 - 6 * i)) as usize & 63] as char })
    }).collect()
}

pub fn escaped(s: &str) -> String { s.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;").replace('"', "&quot;") }

/// Draws the number (none past ten) and the icon in one picture, once, and gives its file.
pub fn picture(dir: &Path, number: Option<usize>, app: &Entry) -> io::Result<PathBuf> {
    let key: String = format!("{}-{}", app.name, app.icon).bytes().map(|b| if b.is_ascii_alphanumeric() { (b as char).to_string() } else { format!("_{b:x}") }).collect();
    let to = dir.join(format!("{}-{key:.150}.svg", number.map_or("x".into(), |n| n.to_string())));
    if to.exists() { return Ok(to) }
    // Waybar fits each picture in a square of `size`, so all have the same width.
    let left = 10;
    let icon = match file(&app.icon).and_then(|f| Some((f.extension()? == "svg", fs::read(&f).ok()?))) {
        Some((svg, bytes)) => format!(r#"<image x="{left}" width="16" height="16" xlink:href="data:image/{};base64,{}"/>"#, if svg { "svg+xml" } else { "png" }, base64(&bytes)),
        // Its first letter instead
        None => format!(r##"<rect x="{left}" width="16" height="16" rx="3.5" fill="#6e6a86"/><text x="{}" y="12" text-anchor="middle" font-family="sans-serif" font-weight="bold" font-size="11" fill="#fff">{}</text>"##, left + 8, escaped(&app.name.chars().next().unwrap_or('?').to_uppercase().to_string())),
    };
    let digit = number.map(|n| format!(r##"<text x="0" y="12.5" font-family="sans-serif" font-size="11.5" fill="#e4e2f0">{}</text>"##, n % 10)).unwrap_or_default();
    write(&to, &format!(r#"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="26" height="16">{digit}{icon}</svg>"#))?;
    Ok(to)
}
/// Between two rows
pub fn gap(dir: &Path) -> io::Result<PathBuf> {
    let to = dir.join("gap.svg");
    if !to.exists() { write(&to, r##"<svg xmlns="http://www.w3.org/2000/svg" width="2" height="26"><rect y="5" width="1" height="16" fill="#6e6a86"/></svg>"##)?; }
    Ok(to)
}
/// Whoever reads it gets the old one or the new one, never half of it.
pub fn write(to: &Path, text: &str) -> io::Result<()> {
    let new = to.with_extension("new");
    fs::write(&new, text)?;
    fs::rename(new, to)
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
    #[test] fn encoding() { assert_eq!(["", "f", "fo", "foo", "foob"].map(|s| base64(s.as_bytes())), ["", "Zg==", "Zm8=", "Zm9v", "Zm9vYg=="]); }
}
