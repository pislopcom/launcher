//! The order of the windows and their letters. Knows nothing about Sway, so it can be tested.
//! The same rules as in `Sources/WindowStack.swift` and `Sources/Switcher.swift`.
use std::collections::{HashMap, HashSet};

pub type Id = i64;

/// The window in use, then the others by when they were used (`recent` has the last one at the end), then those not used yet. Those `away` come last.
pub fn order(current: Option<Id>, recent: &[Id], open: &[Id], away: &HashSet<Id>) -> Vec<Id> {
    let mut seen = HashSet::new();
    current.iter().chain(recent.iter().rev().filter(|w| !away.contains(w))).chain(open.iter().filter(|w| !away.contains(w))).chain(open.iter())
        .copied().filter(|w| open.contains(w) && seen.insert(*w)).collect()
}

/// A letter for each window. The first window of an app gets a letter of its name, the others keys that are easy to reach.
/// A window keeps its letter until it closes, so that fingers can learn it.
#[derive(Default)]
pub struct Letters { pub of: HashMap<Id, char> }
/// Home row first, then the rows above and below, on a QWERTY keyboard
const EASY: &str = "fjdklaghsrueiwoqptyvmcnxbz";
/// The key of the switcher itself
const RESERVED: char = 's';

impl Letters {
    pub fn update(&mut self, windows: &[(Id, String)]) {
        self.of.retain(|id, _| windows.iter().any(|w| w.0 == *id));
        let mut free: HashSet<char> = EASY.chars().filter(|c| *c != RESERVED && !self.of.values().any(|v| v == c)).collect();
        let mut named: HashSet<&str> = windows.iter().filter(|w| self.of.contains_key(&w.0)).map(|w| w.1.as_str()).collect();
        let mut new: Vec<&(Id, String)> = windows.iter().filter(|w| !self.of.contains_key(&w.0)).collect();
        new.sort_by_key(|w| w.0);
        let mut rest = vec![];
        for (id, app) in new {
            let letter = if named.insert(app) { app.to_lowercase().chars().find(|c| free.contains(c)) } else { None };
            match letter { Some(c) => { free.remove(&c); self.of.insert(*id, c); } None => rest.push(*id) }
        }
        for id in rest {
            if let Some(c) = EASY.chars().find(|c| free.remove(c)) { self.of.insert(id, c); }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn away(ids: &[Id]) -> HashSet<Id> { ids.iter().copied().collect() }
    #[test] fn last_used() {
        assert_eq!(order(Some(1), &[4, 3, 2, 1, 9], &[1, 2, 3, 4, 5], &away(&[4])), [1, 2, 3, 5, 4]);
        assert_eq!(order(None, &[], &[7, 6], &away(&[])), [7, 6]);
    }
    #[test] fn letters() {
        let w = |l: &[(Id, &str)]| l.iter().map(|(i, a)| (*i, a.to_string())).collect::<Vec<_>>();
        let mut l = Letters::default();
        l.update(&w(&[(9, "Brave"), (3, "Rex"), (5, "Brave"), (7, "Safari")]));
        assert_eq!(l.of, HashMap::from([(3, 'r'), (5, 'b'), (7, 'a'), (9, 'f')]));
        l.update(&w(&[(9, "Brave"), (3, "Rex"), (12, "Brave"), (13, "Finder")]));
        assert_eq!((l.of[&9], l.of[&3], l.of[&13], l.of[&12]), ('f', 'r', 'i', 'j'), "a window keeps its letter");
        l.update(&(1..=40).map(|i| (i, "Zed".to_string())).collect::<Vec<_>>());
        assert_eq!(l.of.values().collect::<HashSet<_>>().len(), 25, "each letter once, and never the key of the switcher");
        assert_eq!(l.of.len(), 25);
    }
}
