//! PCL Trio: the original mods' own Chinese texts (by 金合欢酱 (acaciachan) and the mods' translators),
//! used while the game's language is Simplified Chinese. The port itself only has the English ones.
use std::sync::atomic::{AtomicBool, Ordering::Relaxed};

use crate::zh_table::{TEMPLATES, TEXTS};

static ON: AtomicBool = AtomicBool::new(false);

/// Once a tick: the language can be changed while the game runs.
pub fn follow(host: &dyn mod_api::ClientHost) {
    let language = host.client_session().client_language().unwrap_or_default();
    ON.store(language.eq_ignore_ascii_case("zh_cn"), Relaxed);
}

fn find(text: &str) -> Option<&'static str> {
    TEXTS.binary_search_by(|t| t.0.cmp(text)).ok().map(|i| TEXTS[i].1)
}

/// A whole text: an option's name or description, a button, a tab.
pub fn t(text: &str) -> &str {
    if ON.load(Relaxed) { find(text).unwrap_or(text) } else { text }
}

/// A text with values in it: a message or an info line.
pub fn message(text: String) -> String {
    if ON.load(Relaxed) { translate(&text).unwrap_or(text) } else { text }
}

fn translate(text: &str) -> Option<String> {
    if let Some(found) = find(text) {
        return Some(found.to_string());
    }
    // The templates with the most fixed text come first.
    TEMPLATES.iter().find_map(|(english, chinese)| Some(fill(chinese, &values(english, text)?)))
}

/// What stands in the gaps of `pieces` when they make up `text`.
fn values<'a>(pieces: &[&str], text: &'a str) -> Option<Vec<&'a str>> {
    let mut rest = text.strip_prefix(pieces[0])?;
    let mut out = Vec::with_capacity(pieces.len() - 1);
    for (i, piece) in pieces.iter().enumerate().skip(1) {
        let last = i + 1 == pieces.len();
        let at = if last {
            rest.len().checked_sub(piece.len()).filter(|_| rest.ends_with(piece))?
        } else if *piece == " " && pieces[i + 1..] == [""] {
            // "Toggled NAME STATE": only the name has spaces.
            rest.rfind(' ')?
        } else {
            rest.find(piece)?
        };
        out.push(&rest[..at]);
        rest = &rest[at + piece.len()..];
    }
    Some(out)
}

/// `{0}`, `{1}` ... with the values, which may be names themselves.
fn fill(chinese: &str, values: &[&str]) -> String {
    let mut out = chinese.to_string();
    for (i, value) in values.iter().enumerate() {
        let value = match *value {
            "\u{a7}aON\u{a7}r" => "\u{a7}a开启\u{a7}r",
            "\u{a7}cOFF\u{a7}r" => "\u{a7}c关闭\u{a7}r",
            other => find(other).unwrap_or(other),
        };
        out = out.replace(&format!("{{{i}}}"), value);
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_table_is_sorted_and_messages_are_found() {
        assert!(TEXTS.windows(2).all(|w| w[0].0 < w[1].0));
        assert_eq!(values(&["Set ", " to ", ""], "Set a to b"), Some(vec!["a", "b"]));
        assert_eq!(values(&["Toggled ", " ", ""], "Toggled Fake Sneaking ON"), Some(vec!["Fake Sneaking", "ON"]));
        assert_eq!(values(&["Ping: ", " ms"], "Ping: 12 m"), None);
        assert_eq!(fill("{1} / {0}", &["a", "b"]), "b / a");
    }
}