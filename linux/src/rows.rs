//! The windows in rows, as the user arranged them, and the letters of the switcher. Knows nothing about Sway, so it can be tested.
//! The same rules as in `Sources/WindowStack.swift` and `Sources/Switcher.swift`.
use std::collections::{HashMap, HashSet};

pub type Id = i64;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Direction { Left, Down, Up, Right }
impl Direction {
    pub fn named(s: &str) -> Option<Self> {
        Some(match s { "left" => Self::Left, "down" => Self::Down, "up" => Self::Up, "right" => Self::Right, _ => return None })
    }
    fn sideways(self) -> bool { matches!(self, Self::Left | Self::Right) }
    fn forward(self) -> bool { matches!(self, Self::Right | Self::Down) }
}

#[derive(Clone, Default, PartialEq, Debug)]
pub struct Rows(pub Vec<Vec<Id>>);

impl Rows {
    fn find(&self, id: Id) -> Option<(usize, usize)> {
        self.0.iter().enumerate().find_map(|(y, r)| r.iter().position(|w| *w == id).map(|x| (y, x)))
    }
    pub fn all(&self) -> Vec<Id> { self.0.concat() }

    /// New windows go to the end of the row in use, in the order they were opened. Sway counts its numbers up.
    pub fn update(&mut self, open: &[Id], near: Option<Id>) {
        let row = near.and_then(|n| self.find(n)).map_or(self.0.len().saturating_sub(1), |(y, _)| y);
        let known: HashSet<Id> = self.all().into_iter().collect();
        let mut new: Vec<Id> = open.iter().copied().filter(|w| !known.contains(w)).collect();
        new.sort();
        for r in &mut self.0 { r.retain(|w| open.contains(w)); }
        if !new.is_empty() {
            if self.0.is_empty() { self.0.push(vec![]); }
            self.0[row].extend(new);
        }
        self.0.retain(|r| !r.is_empty());
    }

    /// Goes around at the ends. Up and down keep the column as far as the row has it; with a single row they are back and on.
    /// Windows that are `away`, in the scratchpad, are passed over.
    pub fn next(&self, d: Direction, from: Option<Id>, away: &HashSet<Id>) -> Option<Id> {
        let here = |w: &Id| !away.contains(w);
        let all: Vec<Id> = self.all().into_iter().filter(here).collect();
        let Some((y, x)) = from.and_then(|f| self.find(f)) else {
            return if d.forward() { all.first() } else { all.last() }.copied();
        };
        let filled: Vec<usize> = (0..self.0.len()).filter(|r| self.0[*r].iter().any(here)).collect();
        let around = |i: usize, by: usize, n: usize| if d.forward() { (i + by) % n } else { (i + n - by) % n };
        if d.sideways() || filled.len() == 1 {
            let n = self.0[y].len();
            return (1..=n).map(|by| self.0[y][around(x, by, n)]).find(here);
        }
        let Some(i) = filled.iter().position(|r| *r == y) else { return all.first().copied() };
        let to = &self.0[filled[around(i, 1, filled.len())]];
        (0..to.len()).filter(|c| here(&to[*c])).min_by_key(|c| c.abs_diff(x)).map(|c| to[c])
    }

    /// Changes places within the row, or goes to the row above or below, which can be a new one. False if there is nowhere to go.
    pub fn shift(&mut self, id: Id, d: Direction) -> bool {
        let Some((y, x)) = self.find(id) else { return false };
        if d.sideways() {
            let to = if d.forward() { x + 1 } else { x.wrapping_sub(1) };
            if to >= self.0[y].len() { return false }
            self.0[y].swap(x, to);
            return true;
        }
        let to = if d.forward() { y + 1 } else { y.wrapping_sub(1) };
        if to < self.0.len() {
            self.0[y].remove(x);
            let at = x.min(self.0[to].len());
            self.0[to].insert(at, id);
        } else {
            if self.0[y].len() == 1 { return false }        // alone in the outer row
            self.0[y].remove(x);
            self.0.insert(if d.forward() { y + 1 } else { y }, vec![id]);
        }
        self.0.retain(|r| !r.is_empty());
        true
    }
}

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
    use super::{Direction::*, *};
    fn away(ids: &[Id]) -> HashSet<Id> { ids.iter().copied().collect() }
    fn rows(r: &[&[Id]]) -> Rows { Rows(r.iter().map(|r| r.to_vec()).collect()) }

    #[test] fn one_row() {
        let mut r = Rows::default();
        r.update(&[3, 1, 2, 4], None);
        assert_eq!(r, rows(&[&[1, 2, 3, 4]]), "in the order they were opened");
        let none = away(&[]);
        assert_eq!([(Right, 4), (Left, 1), (Down, 1), (Up, 2)].map(|(d, f)| r.next(d, Some(f), &none)), [Some(1), Some(4), Some(2), Some(1)]);
        assert_eq!((r.next(Right, Some(9), &none), r.next(Up, None, &none), Rows::default().next(Up, None, &none)), (Some(1), Some(4), None));
    }
    #[test] fn moving() {
        let mut r = rows(&[&[1, 2, 3, 4]]);
        assert!(r.shift(4, Down) && r == rows(&[&[1, 2, 3], &[4]]) && !r.shift(4, Down), "a new row, but not for one that is alone");
        assert!(r.shift(2, Down) && r == rows(&[&[1, 3], &[4, 2]]) && r.shift(4, Right) && r == rows(&[&[1, 3], &[2, 4]]));
        assert!(!r.shift(4, Right) && !r.shift(1, Left) && !r.shift(9, Up), "not past the end");
        let none = away(&[]);
        assert_eq!([(Down, 3), (Down, 4), (Right, 3)].map(|(d, f)| r.next(d, Some(f), &none)), [Some(4), Some(3), Some(1)], "down keeps the column");
        assert!(r.shift(3, Up) && r == rows(&[&[3], &[1], &[2, 4]]));
    }
    #[test] fn opening_and_closing() {
        let mut r = rows(&[&[1, 3], &[2, 4]]);
        r.update(&[1, 2, 3, 4, 5], Some(3));
        assert_eq!(r, rows(&[&[1, 3, 5], &[2, 4]]), "joins the row in use");
        r.update(&[1, 3, 5, 6], Some(4));
        assert_eq!(r, rows(&[&[1, 3, 5], &[6]]), "also when the window in use just closed");
        r.update(&[], None);
        assert_eq!(r, Rows::default());
    }
    #[test] fn scratchpad() {
        let r = rows(&[&[1, 3, 5], &[4]]);
        assert_eq!((r.next(Right, Some(1), &away(&[3])), r.next(Down, Some(1), &away(&[4])), r.next(Right, Some(1), &away(&[1, 3, 4, 5]))), (Some(5), Some(3), None));
    }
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
