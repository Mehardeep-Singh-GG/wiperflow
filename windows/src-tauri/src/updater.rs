use crate::models::UpdateReleaseInfo;
use anyhow::{anyhow, Result};
use futures_util::StreamExt;
use serde::Deserialize;
use sha2::{Digest, Sha256};
use tokio::io::AsyncWriteExt;

pub const REPO_SLUG: &str = "Mehardeep-Singh-GG/wiperflow";
pub const CURRENT_VERSION: &str = env!("CARGO_PKG_VERSION");

pub fn normalize_version(raw: &str) -> String {
    let s = raw.trim().trim_start_matches(['v', 'V']);
    s.split('-').next().unwrap_or(s).to_string()
}

pub fn is_version_newer(candidate: &str, current: &str) -> bool {
    let a: Vec<u32> = normalize_version(candidate)
        .split('.')
        .map(|p| p.parse().unwrap_or(0))
        .collect();
    let b: Vec<u32> = normalize_version(current)
        .split('.')
        .map(|p| p.parse().unwrap_or(0))
        .collect();
    for i in 0..a.len().max(b.len()) {
        let av = *a.get(i).unwrap_or(&0);
        let bv = *b.get(i).unwrap_or(&0);
        if av != bv {
            return av > bv;
        }
    }
    false
}

pub fn parse_checksum(file_name: &str, checksums_text: &str) -> Option<String> {
    let target = file_name.trim().to_lowercase();
    for line in checksums_text.lines() {
        let parts: Vec<&str> = line.split_whitespace().collect();
        if parts.len() < 2 {
            continue;
        }
        let hash = parts[0].to_lowercase();
        if hash.len() != 64 || !hash.chars().all(|c| c.is_ascii_hexdigit()) {
            continue;
        }
        let name = parts[1].trim_start_matches('*').to_lowercase();
        let base = std::path::Path::new(&name)
            .file_name()
            .map(|n| n.to_string_lossy().to_lowercase())
            .unwrap_or_default();
        if name == target || base == target {
            return Some(hash);
        }
    }
    None
}

pub async fn check_latest_release() -> Result<Option<UpdateReleaseInfo>> {
    let url = format!("https://api.github.com/repos/{REPO_SLUG}/releases/latest");
    let client = reqwest::Client::new();
    let resp = client
        .get(url)
        .header("Accept", "application/vnd.github+json")
        .header("User-Agent", format!("WiperFlow-Updater/{CURRENT_VERSION}"))
        .send()
        .await?;
    if resp.status().as_u16() == 404 {
        return Ok(None);
    }
    if !resp.status().is_success() {
        return Err(anyhow!("GitHub API HTTP {}", resp.status()));
    }

    #[derive(Deserialize)]
    struct GHAsset {
        name: String,
        size: u64,
        browser_download_url: String,
    }
    #[derive(Deserialize)]
    struct GHRelease {
        tag_name: String,
        body: Option<String>,
        published_at: Option<String>,
        html_url: String,
        draft: Option<bool>,
        prerelease: Option<bool>,
        assets: Vec<GHAsset>,
    }

    let rel: GHRelease = resp.json().await?;
    if rel.draft.unwrap_or(false) || rel.prerelease.unwrap_or(false) {
        return Ok(None);
    }
    let version = normalize_version(&rel.tag_name);
    if !is_version_newer(&version, CURRENT_VERSION) {
        return Ok(None);
    }
    let installer = rel
        .assets
        .iter()
        .find(|a| a.name.to_lowercase().ends_with("-x64.exe"))
        .or_else(|| rel.assets.iter().find(|a| a.name.to_lowercase().ends_with(".exe")));
    let checksums = rel
        .assets
        .iter()
        .find(|a| a.name.to_lowercase().contains("checksum"));

    Ok(Some(UpdateReleaseInfo {
        tag_name: rel.tag_name,
        version,
        release_notes: rel.body.unwrap_or_default(),
        published_at: rel.published_at.unwrap_or_default(),
        html_url: rel.html_url,
        installer_url: installer.map(|a| a.browser_download_url.clone()),
        installer_name: installer.map(|a| a.name.clone()),
        installer_size_bytes: installer.map(|a| a.size).unwrap_or(0),
        checksums_url: checksums.map(|a| a.browser_download_url.clone()),
    }))
}

pub async fn download_and_install(release: &UpdateReleaseInfo) -> Result<()> {
    let url = release
        .installer_url
        .as_deref()
        .ok_or_else(|| anyhow!("No Windows installer attached to this release"))?;
    let name = release
        .installer_name
        .as_deref()
        .unwrap_or("WiperFlow-Setup.exe");

    let dest = std::env::temp_dir().join(name);
    let client = reqwest::Client::new();
    let resp = client
        .get(url)
        .header("User-Agent", format!("WiperFlow-Updater/{CURRENT_VERSION}"))
        .send()
        .await?;
    if !resp.status().is_success() {
        return Err(anyhow!("Installer download HTTP {}", resp.status()));
    }

    let mut file = tokio::fs::File::create(&dest).await?;
    let mut hasher = Sha256::new();
    let mut stream = resp.bytes_stream();
    while let Some(chunk) = stream.next().await {
        let bytes = chunk?;
        hasher.update(&bytes);
        file.write_all(&bytes).await?;
    }
    file.flush().await?;
    drop(file);
    let actual_hex = hex::encode(hasher.finalize());

    if let Some(cs_url) = release.checksums_url.as_deref() {
        if let Ok(cs_resp) = client.get(cs_url).send().await {
            if cs_resp.status().is_success() {
                if let Ok(cs_text) = cs_resp.text().await {
                    if let Some(expected) = parse_checksum(name, &cs_text) {
                        if actual_hex.to_lowercase() != expected.to_lowercase() {
                            let _ = std::fs::remove_file(&dest);
                            return Err(anyhow!("SHA-256 verification failed for {name}"));
                        }
                    }
                }
            }
        }
    }

    #[cfg(windows)]
    {
        use std::process::Command;
        Command::new(&dest).arg("/S").spawn()?;
        std::process::exit(0);
    }

    #[cfg(not(windows))]
    {
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn semver_and_checksum_checks() {
        assert!(is_version_newer("v1.2.0", "1.1.0"));
        assert!(is_version_newer("1.10.0", "1.9.9"));
        assert!(!is_version_newer("v1.1.0", "1.1.0"));
        assert!(!is_version_newer("1.0.5", "1.1.0"));
        let cs = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa  WiperFlow-Setup-v1.1.0-x64.exe\n";
        assert_eq!(
            parse_checksum("WiperFlow-Setup-v1.1.0-x64.exe", cs).as_deref(),
            Some("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa")
        );
    }
}
