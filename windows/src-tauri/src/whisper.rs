use crate::audio::{find_quiet_split_offset, has_voice_activity, read_wav_samples, write_wav_file};
use crate::models::LocalModelInfo;
use anyhow::{anyhow, Result};
use futures_util::StreamExt;
use reqwest::multipart::{Form, Part};
use serde::Deserialize;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::Mutex;
use std::time::{Duration, Instant};
use tokio::io::AsyncWriteExt;

pub const CUDA_ZIP_URL: &str =
    "https://github.com/ggml-org/whisper.cpp/releases/download/b5907/whisper-bin-win-cuda-12.4.0-x64.zip";

pub struct WhisperServerManager {
    pub port: u16,
    child: Mutex<Option<Child>>,
    current_model: Mutex<Option<String>>,
    client: reqwest::Client,
    models_dir: PathBuf,
    whisper_dir: PathBuf,
    cuda_dir: PathBuf,
}

impl WhisperServerManager {
    pub fn new(port: u16, app_data_dir: &Path, resource_dir: Option<&Path>) -> Self {
        let models_dir = app_data_dir.join("models");
        let cuda_dir = app_data_dir.join("whisper-cuda");
        let bundled = resource_dir
            .map(|r| r.join("whisper"))
            .filter(|p| p.join("whisper-server.exe").exists());
        let whisper_dir = bundled.unwrap_or_else(|| app_data_dir.join("whisper"));
        let _ = std::fs::create_dir_all(&models_dir);
        Self {
            port,
            child: Mutex::new(None),
            current_model: Mutex::new(None),
            client: reqwest::Client::builder()
                .timeout(Duration::from_secs(90))
                .build()
                .unwrap_or_default(),
            models_dir,
            whisper_dir,
            cuda_dir,
        }
    }

    #[allow(dead_code)]
    pub fn models_dir(&self) -> &Path {
        &self.models_dir
    }

    pub fn cuda_installed(&self) -> bool {
        self.cuda_dir.join("whisper-server.exe").exists()
    }

    fn server_binary(&self) -> Option<PathBuf> {
        let cuda_bin = self.cuda_dir.join("whisper-server.exe");
        if cuda_bin.exists() {
            return Some(cuda_bin);
        }
        let local_bin = self.whisper_dir.join("whisper-server.exe");
        if local_bin.exists() {
            return Some(local_bin);
        }
        if let Some(exe_bin) = std::env::current_exe()
            .ok()
            .and_then(|e| e.parent().map(|p| p.join("whisper").join("whisper-server.exe")))
        {
            if exe_bin.exists() {
                return Some(exe_bin);
            }
        }
        let dev_bin = PathBuf::from("whisper-server.exe");
        if dev_bin.exists() {
            return Some(dev_bin);
        }
        None
    }

    pub fn vad_model_path(&self) -> Option<PathBuf> {
        let p = self.models_dir.join("ggml-silero-v5.1.2.bin");
        if p.exists() { Some(p) } else { None }
    }

    pub fn discover_models(&self) -> Vec<LocalModelInfo> {
        let catalog = [
            (
                "apex-hinglish-q5_0",
                "Whisper Hinglish Apex (Q5_0 · Recommended)",
                "ggml-apex-hinglish-q5_0.bin",
                574_041_195u64,
                "Hinglish + EN (Roman script) · Best accuracy",
                "https://huggingface.co/Marquestra/Whisper-Hindi2Hinglish-Apex-GGML/resolve/main/ggml-apex-hinglish-q5_0.bin",
                false,
            ),
            (
                "hinglish-swift-q5_1",
                "Whisper Hinglish Swift (Q5_1 · Ultra-Fast)",
                "ggml-hinglish-swift-q5_1.bin",
                59_700_000u64,
                "Hinglish (Roman script) · Lightweight 57 MB",
                "https://huggingface.co/rohitag13/whisper-hindi2hinglish-swift-GGUF/resolve/main/ggml-hinglish-swift-q5_1.bin",
                false,
            ),
            (
                "small-q5_1",
                "Whisper Small (Q5_1 · Fast EN)",
                "ggml-small-q5_1.bin",
                190_085_487u64,
                "99 languages · Fastest accurate pure EN",
                "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small-q5_1.bin",
                false,
            ),
            (
                "large-v3-turbo-q5_0",
                "Whisper Large-v3-Turbo (Q5_0)",
                "ggml-large-v3-turbo-q5_0.bin",
                574_041_195u64,
                "99 languages · Best multilingual / CUDA",
                "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin",
                false,
            ),
            (
                "base.en",
                "Whisper Base (English)",
                "ggml-base.en.bin",
                147_964_211u64,
                "English only · Ultra-fast lightweight CPU",
                "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.en.bin",
                false,
            ),
            (
                "silero-vad-v5.1.2",
                "Silero VAD (v5.1.2)",
                "ggml-silero-v5.1.2.bin",
                885_000u64,
                "Voice Activity Detection filter (recommended)",
                "https://huggingface.co/ggml-org/whisper-vad/resolve/main/ggml-silero-v5.1.2.bin",
                true,
            ),
        ];

        catalog
            .iter()
            .map(|(id, name, file, size, summary, url, is_vad)| {
                let path = self.models_dir.join(file);
                let installed = path.exists();
                let real_size = std::fs::metadata(&path).map(|m| m.len()).unwrap_or(*size);
                LocalModelInfo {
                    id: (*id).to_string(),
                    name: (*name).to_string(),
                    file_name: (*file).to_string(),
                    file_path: path.to_string_lossy().to_string(),
                    size_bytes: real_size,
                    language_summary: (*summary).to_string(),
                    download_url: Some((*url).to_string()),
                    is_installed: installed,
                    is_vad: *is_vad,
                }
            })
            .collect()
    }

    pub fn resolve_default_model(&self, preferred: &str) -> Option<String> {
        if !preferred.is_empty() && Path::new(preferred).exists() {
            return Some(preferred.to_string());
        }
        let models = self.discover_models();
        for id in ["apex-hinglish-q5_0", "small-q5_1", "hinglish-swift-q5_1", "large-v3-turbo-q5_0", "base.en"] {
            if let Some(m) = models.iter().find(|m| m.id == id && m.is_installed) {
                return Some(m.file_path.clone());
            }
        }
        None
    }

    pub async fn is_healthy(&self) -> bool {
        let url = format!("http://127.0.0.1:{}/health", self.port);
        match self.client.get(url).timeout(Duration::from_millis(1200)).send().await {
            Ok(resp) => resp.status().is_success(),
            Err(_) => false,
        }
    }

    pub async fn ensure_running(&self, model_path: &str) -> Result<()> {
        if !Path::new(model_path).exists() {
            return Err(anyhow!("Model not found at {model_path}"));
        }
        if self.is_healthy().await {
            let loaded = self.current_model.lock().unwrap().clone();
            if loaded.as_deref() == Some(model_path) {
                return Ok(());
            }
        }
        self.restart(model_path).await
    }

    pub async fn restart(&self, model_path: &str) -> Result<()> {
        self.shutdown();
        tokio::time::sleep(Duration::from_millis(150)).await;
        let bin = self
            .server_binary()
            .ok_or_else(|| anyhow!("whisper-server.exe not found"))?;
        if !Path::new(model_path).exists() {
            return Err(anyhow!("Model file missing: {model_path}"));
        }

        let threads = std::thread::available_parallelism()
            .map(|n| n.get().clamp(2, 8))
            .unwrap_or(4);

        let mut cmd = Command::new(&bin);
        if let Some(parent) = bin.parent() {
            cmd.current_dir(parent);
        }
        cmd.args([
            "-m", model_path,
            "--host", "127.0.0.1",
            "--port", &self.port.to_string(),
            "--inference-path", "/inference",
            "-fa", "-sns", "-nf",
            "-ac", "640",
            "-bo", "2",
            "-bs", "2",
            "-nt",
            "-t", &threads.to_string(),
        ]);
        if let Some(vad) = self.vad_model_path() {
            cmd.args([
                "--vad", "-vm", &vad.to_string_lossy(),
                "-vt", "0.30", "-vspd", "150", "-vsd", "500", "-vp", "180",
            ]);
        }
        cmd.stdout(Stdio::null()).stderr(Stdio::null());
        #[cfg(windows)]
        {
            use std::os::windows::process::CommandExt;
            cmd.creation_flags(0x08000000); // CREATE_NO_WINDOW
        }

        let child = cmd.spawn()?;
        *self.child.lock().unwrap() = Some(child);
        *self.current_model.lock().unwrap() = Some(model_path.to_string());

        let deadline = Instant::now() + Duration::from_secs(30);
        while Instant::now() < deadline {
            if self.is_healthy().await {
                return Ok(());
            }
            tokio::time::sleep(Duration::from_millis(180)).await;
        }
        Err(anyhow!("whisper-server failed to become healthy within 30s"))
    }

    pub async fn transcribe(
        &self,
        wav_path: &Path,
        language: &str,
        prompt: &str,
    ) -> Result<(String, String, f64)> {
        let start = Instant::now();
        if let Some((samples, sr)) = read_wav_samples(wav_path) {
            let max_single = (11.2 * sr as f64) as usize;
            if samples.len() > max_single {
                return self.transcribe_chunked(&samples, sr, language, prompt, start).await;
            }
        }
        let text = self.transcribe_single(wav_path, language, prompt).await?;
        let ms = start.elapsed().as_secs_f64() * 1000.0;
        Ok((text, self.engine_label(), ms))
    }

    async fn transcribe_chunked(
        &self,
        samples: &[f32],
        sr: u32,
        language: &str,
        base_prompt: &str,
        start: Instant,
    ) -> Result<(String, String, f64)> {
        let min_chunk = (6.5 * sr as f64) as usize;
        let hard_max = (10.5 * sr as f64) as usize;
        let max_single = (11.2 * sr as f64) as usize;
        let mut cursor = 0usize;
        let mut pieces: Vec<String> = Vec::new();

        while cursor < samples.len() {
            let remaining = samples.len() - cursor;
            let take = if remaining <= max_single {
                remaining
            } else {
                let end = (cursor + hard_max).min(samples.len());
                find_quiet_split_offset(&samples[cursor..end], min_chunk, hard_max, sr)
                    .unwrap_or(remaining.min(hard_max))
            };
            let chunk = &samples[cursor..cursor + take];
            cursor += take.max(1);
            if !has_voice_activity(chunk, sr) {
                continue;
            }
            let tmp = std::env::temp_dir().join(format!("wf_chunk_{}.wav", uuid::Uuid::new_v4()));
            write_wav_file(chunk, sr, &tmp)?;
            let tail = pieces
                .last()
                .map(|s| s.chars().rev().take(80).collect::<String>().chars().rev().collect::<String>())
                .unwrap_or_default();
            let merged_prompt = if tail.is_empty() {
                base_prompt.to_string()
            } else {
                let comb = format!("{base_prompt} {tail}");
                comb.chars().rev().take(195).collect::<String>().chars().rev().collect()
            };
            let res = self.transcribe_single(&tmp, language, &merged_prompt).await;
            let _ = std::fs::remove_file(&tmp);
            let txt = res?.trim().to_string();
            if !txt.is_empty() {
                pieces.push(txt);
            }
        }
        let ms = start.elapsed().as_secs_f64() * 1000.0;
        Ok((pieces.join(" "), self.engine_label(), ms))
    }

    async fn transcribe_single(&self, wav_path: &Path, language: &str, prompt: &str) -> Result<String> {
        let bytes = tokio::fs::read(wav_path).await?;
        let part = Part::bytes(bytes)
            .file_name("audio.wav")
            .mime_str("audio/wav")?;
        let effective_lang = if language == "hinglish" { "en" } else if language == "en-IN" || language == "en-US" { "en" } else { language };
        let mut form = Form::new()
            .part("file", part)
            .text("temperature", "0.0")
            .text("response_format", "json")
            .text("language", effective_lang.to_string());
        if !prompt.trim().is_empty() {
            form = form.text("prompt", prompt.trim().to_string());
        }
        let url = format!("http://127.0.0.1:{}/inference", self.port);
        let resp = self.client.post(url).multipart(form).send().await?;
        if !resp.status().is_success() {
            return Err(anyhow!("whisper-server HTTP {}", resp.status()));
        }
        #[derive(Deserialize)]
        struct WResp {
            text: Option<String>,
        }
        let parsed: WResp = resp.json().await?;
        Ok(parsed.text.unwrap_or_default().trim().to_string())
    }

    pub async fn download_model(&self, model: &LocalModelInfo) -> Result<PathBuf> {
        let url = model
            .download_url
            .as_deref()
            .ok_or_else(|| anyhow!("No download URL for {}", model.name))?;
        std::fs::create_dir_all(&self.models_dir)?;
        let dest = self.models_dir.join(&model.file_name);
        let part = self.models_dir.join(format!("{}.part", model.file_name));
        let resp = self.client.get(url).send().await?;
        if !resp.status().is_success() {
            return Err(anyhow!("Download HTTP {}", resp.status()));
        }
        let mut file = tokio::fs::File::create(&part).await?;
        let mut stream = resp.bytes_stream();
        while let Some(chunk) = stream.next().await {
            file.write_all(&chunk?).await?;
        }
        file.flush().await?;
        tokio::fs::rename(&part, &dest).await?;
        Ok(dest)
    }

    pub async fn install_cuda_pack(&self) -> Result<String> {
        let tmp_zip = std::env::temp_dir().join("wiperflow-whisper-cuda.zip");
        let resp = self.client.get(CUDA_ZIP_URL).send().await?;
        if !resp.status().is_success() {
            return Err(anyhow!("CUDA pack download HTTP {}", resp.status()));
        }
        let mut file = tokio::fs::File::create(&tmp_zip).await?;
        let mut stream = resp.bytes_stream();
        while let Some(chunk) = stream.next().await {
            file.write_all(&chunk?).await?;
        }
        file.flush().await?;
        drop(file);

        let target = self.cuda_dir.clone();
        std::fs::create_dir_all(&target)?;
        let zpath = tmp_zip.clone();
        tokio::task::spawn_blocking(move || -> Result<()> {
            let f = std::fs::File::open(&zpath)?;
            let mut archive = zip::ZipArchive::new(f)?;
            for i in 0..archive.len() {
                let mut entry = archive.by_index(i)?;
                let name = Path::new(entry.name())
                    .file_name()
                    .map(|n| n.to_string_lossy().to_string())
                    .unwrap_or_default();
                if name.is_empty() || entry.is_dir() {
                    continue;
                }
                let out_path = target.join(name);
                let mut out_file = std::fs::File::create(out_path)?;
                std::io::copy(&mut entry, &mut out_file)?;
            }
            let _ = std::fs::remove_file(&zpath);
            Ok(())
        })
        .await??;

        Ok("NVIDIA CUDA 12.4 pack installed! Restart whisper-server to enable GPU acceleration.".to_string())
    }

    pub fn shutdown(&self) {
        if let Some(mut c) = self.child.lock().unwrap().take() {
            let _ = c.kill();
            let _ = c.wait();
        }
    }

    fn engine_label(&self) -> String {
        let m = self
            .current_model
            .lock()
            .unwrap()
            .clone()
            .unwrap_or_default()
            .to_lowercase();
        let accel = if self.cuda_installed() { "CUDA" } else { "CPU" };
        if m.contains("apex-hinglish") {
            format!("Apex Hinglish ({accel})")
        } else if m.contains("small") {
            format!("Whisper Small ({accel})")
        } else if m.contains("turbo") {
            format!("Large-v3-Turbo ({accel})")
        } else {
            format!("Whisper Local ({accel})")
        }
    }
}

impl Drop for WhisperServerManager {
    fn drop(&mut self) {
        self.shutdown();
    }
}
