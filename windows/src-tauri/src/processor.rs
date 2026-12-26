use crate::models::{AppContextSnapshot, DictionaryEntry, SnippetEntry, StyleProfile};
use chrono::Local;
use regex::Regex;
use std::collections::HashSet;

pub struct ProcessedText {
    pub text: String,
    pub fillers_removed: i64,
    pub dictionary_hits: i64,
    pub snippet_used: Option<String>,
}

pub fn resolve_style<'a>(ctx: &AppContextSnapshot, styles: &'a [StyleProfile]) -> Option<&'a StyleProfile> {
    let app_l = ctx.app_name.to_lowercase();
    let exe_l = ctx.app_exe.to_lowercase();
    styles
        .iter()
        .find(|s| {
            s.is_enabled
                && !s.is_default
                && s.match_app_keywords.iter().any(|k| {
                    let kl = k.to_lowercase();
                    !kl.is_empty() && (app_l.contains(&kl) || exe_l.contains(&kl))
                })
        })
        .or_else(|| styles.iter().find(|s| s.is_default))
}

pub fn build_whisper_prompt(dictionary: &[DictionaryEntry], ctx: &AppContextSnapshot, language: &str) -> String {
    let mut seen = HashSet::new();
    let mut terms: Vec<String> = Vec::new();
    let mut total = 0usize;

    let mut push_term = |raw: &str| {
        let t = raw.trim();
        let key = t.to_lowercase();
        if t.is_empty() || seen.contains(&key) {
            return;
        }
        let add = t.len() + if terms.is_empty() { 0 } else { 2 };
        if total + add > 155 {
            return;
        }
        seen.insert(key);
        terms.push(t.to_string());
        total += add;
    };

    if language == "hinglish" {
        for cue in ["Haanji", "bhai", "theek hai", "koi baat nahi", "Hinglish"] {
            push_term(cue);
        }
    }
    for e in dictionary {
        push_term(&e.replacement);
    }
    for default_term in ["Hinglish", "WiperFlow", "Wispr Flow", "latency", "accuracy", "Windows", "GitHub"] {
        push_term(default_term);
    }

    let mut out = terms.join(", ");
    let app = ctx.app_name.trim();
    if !app.is_empty() {
        let suffix = if out.is_empty() {
            format!("App: {app}.")
        } else {
            format!(". App: {app}.")
        };
        if out.len() + suffix.len() <= 195 {
            out.push_str(&suffix);
        }
    }
    out.chars().take(195).collect()
}

pub fn process_text(
    input: &str,
    dictionary: &[DictionaryEntry],
    snippets: &[SnippetEntry],
    ctx: &AppContextSnapshot,
    strip_fillers: bool,
    clipboard_text: &str,
) -> ProcessedText {
    let trimmed = input.trim();
    if trimmed.is_empty() {
        return ProcessedText {
            text: String::new(),
            fillers_removed: 0,
            dictionary_hits: 0,
            snippet_used: None,
        };
    }

    // 1. Snippet expansion
    let norm = trimmed.trim_matches(|c: char| ".!?,;".contains(c)).to_lowercase();
    for s in snippets.iter().filter(|s| s.is_enabled && !s.trigger.trim().is_empty()) {
        let tnorm = s.trigger.trim().to_lowercase();
        if norm == tnorm || norm == format!("insert {tnorm}") || norm == format!("snippet {tnorm}") {
            let now = Local::now();
            let expanded = s
                .expansion
                .replace("{date}", &now.format("%b %e, %Y").to_string())
                .replace("{time}", &now.format("%-I:%M %p").to_string())
                .replace("{clipboard}", clipboard_text)
                .replace("{app}", &ctx.app_name);
            return ProcessedText {
                text: expanded,
                fillers_removed: 0,
                dictionary_hits: 0,
                snippet_used: Some(s.trigger.clone()),
            };
        }
    }

    let mut working = trimmed.to_string();
    let mut fillers_removed = 0i64;
    let mut dictionary_hits = 0i64;

    // 2. Conversational fillers (including comma-less Hinglish "like you know")
    if strip_fillers {
        for pat in [
            r"(?i)\blike,\s*you\s+know\s*,?\s*",
            r"(?i)(?:^|\s)like\s+you\s+know(?:\s*,)?(?=\s|$)",
            r"(?i),\s*you\s+know\s*,\s*",
            r"(?i)\b(?:um+|uh+|erm+|hmm+|ah+)\b,?\s*",
        ] {
            if let Ok(re) = Regex::new(pat) {
                let hits = re.find_iter(&working).count() as i64;
                if hits > 0 {
                    working = re.replace_all(&working, " ").to_string();
                    fillers_removed += hits;
                }
            }
        }
    }

    // 3. Dictionary replacements (longest first)
    let mut sorted = dictionary.to_vec();
    sorted.sort_by(|a, b| b.phrase.len().cmp(&a.phrase.len()));
    for entry in sorted {
        let p = entry.phrase.trim();
        let r = entry.replacement.trim();
        if p.is_empty() || r.is_empty() {
            continue;
        }
        let pattern = format!(r"(?i)\b{}\b", regex::escape(p));
        if let Ok(re) = Regex::new(&pattern) {
            let count = re.find_iter(&working).count() as i64;
            if count > 0 {
                working = re.replace_all(&working, r).to_string();
                dictionary_hits += count;
            }
        }
    }

    // 4. Clean spacing
    if let Ok(re_sp) = Regex::new(r"[ \t]{2,}") {
        working = re_sp.replace_all(&working, " ").to_string();
    }
    if let Ok(re_punct) = Regex::new(r"\s+([,.!?;:])") {
        working = re_punct.replace_all(&working, "$1").to_string();
    }
    working = working.trim().to_string();

    // Capitalize first char cleanly
    if let Some(first) = working.chars().next() {
        let cap: String = first.to_uppercase().collect();
        working = cap + &working[first.len_utf8()..];
    }

    ProcessedText {
        text: working,
        fillers_removed,
        dictionary_hits,
        snippet_used: None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cleans_hinglish_fillers_and_dictionary() {
        let dict = vec![DictionaryEntry {
            id: "1".into(),
            phrase: "wisp flow".into(),
            replacement: "WiperFlow".into(),
            is_starred: true,
            is_auto_learned: false,
            frequency_used: 1,
            source: "seed".into(),
        }];
        let out = process_text(
            "um, like you know wisp flow is crazy fast, do you know where the file is?",
            &dict,
            &[],
            &AppContextSnapshot::default(),
            true,
            "",
        );
        assert!(out.text.contains("WiperFlow"));
        assert!(!out.text.to_lowercase().contains("like you know"));
        assert!(out.text.to_lowercase().contains("do you know"));
        assert!(out.fillers_removed >= 2);
        assert!(out.dictionary_hits >= 1);
    }
}
