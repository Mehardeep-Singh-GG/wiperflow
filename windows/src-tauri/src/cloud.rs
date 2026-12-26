use anyhow::{anyhow, Result};
use reqwest::multipart::{Form, Part};
use serde_json::{json, Value};
use std::path::Path;
use std::time::Instant;

pub async fn transcribe_openai_compat(
    endpoint: &str,
    api_key: &str,
    model: &str,
    wav_path: &Path,
    language: &str,
    prompt: &str,
    provider_label: &str,
) -> Result<(String, String, f64)> {
    let start = Instant::now();
    let bytes = tokio::fs::read(wav_path).await?;
    let part = Part::bytes(bytes)
        .file_name("audio.wav")
        .mime_str("audio/wav")?;
    let mut form = Form::new()
        .part("file", part)
        .text("model", model.to_string());
    if !language.is_empty() && language != "auto" {
        let lang = if language == "hinglish" || language.starts_with("en-") { "en" } else { language };
        form = form.text("language", lang.to_string());
    }
    if !prompt.trim().is_empty() {
        form = form.text("prompt", prompt.trim().to_string());
    }
    let client = reqwest::Client::new();
    let resp = client
        .post(endpoint)
        .bearer_auth(api_key)
        .multipart(form)
        .send()
        .await?;
    if !resp.status().is_success() {
        return Err(anyhow!("{provider_label} HTTP {}", resp.status()));
    }
    let v: Value = resp.json().await?;
    let text = v.get("text").and_then(|x| x.as_str()).unwrap_or("").trim().to_string();
    Ok((text, provider_label.to_string(), start.elapsed().as_secs_f64() * 1000.0))
}

pub async fn run_llm_transform(
    provider: &str,
    api_key: Option<&str>,
    ollama_url: &str,
    ollama_model: &str,
    input: &str,
    instruction: &str,
) -> Result<String> {
    let client = reqwest::Client::new();
    match provider {
        "ollama" => {
            let url = format!("{}/api/generate", ollama_url.trim_end_matches('/'));
            let resp = client
                .post(url)
                .json(&json!({
                    "model": ollama_model,
                    "prompt": format!("{instruction}\n\nText:\n{input}\n\nReturn ONLY the resulting text."),
                    "stream": false
                }))
                .send()
                .await?;
            let v: Value = resp.json().await?;
            Ok(v.get("response").and_then(|x| x.as_str()).unwrap_or(input).trim().to_string())
        }
        "groq" | "openai" => {
            let key = api_key.ok_or_else(|| anyhow!("API key missing for {provider}"))?;
            let (url, model) = if provider == "groq" {
                ("https://api.groq.com/openai/v1/chat/completions", "llama-3.3-70b-versatile")
            } else {
                ("https://api.openai.com/v1/chat/completions", "gpt-4o-mini")
            };
            let resp = client
                .post(url)
                .bearer_auth(key)
                .json(&json!({
                    "model": model,
                    "messages": [
                        {"role": "system", "content": instruction},
                        {"role": "user", "content": input}
                    ]
                }))
                .send()
                .await?;
            let v: Value = resp.json().await?;
            Ok(v["choices"][0]["message"]["content"]
                .as_str()
                .unwrap_or(input)
                .trim()
                .to_string())
        }
        _ => Ok(input.to_string()),
    }
}
