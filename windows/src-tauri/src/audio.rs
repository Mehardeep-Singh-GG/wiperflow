use anyhow::{anyhow, Result};
use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
use cpal::{Device, SampleFormat, Stream, StreamConfig};
use std::path::Path;
use std::sync::{Arc, Mutex};

pub const TARGET_SAMPLE_RATE: u32 = 16_000;
pub const LEVEL_BANDS: usize = 24;

pub struct AudioCaptureState {
    pub is_recording: bool,
    pub samples: Vec<f32>,
    pub smoothed_levels: Vec<f32>,
    pub start_instant: Option<std::time::Instant>,
}

impl Default for AudioCaptureState {
    fn default() -> Self {
        Self {
            is_recording: false,
            samples: Vec::new(),
            smoothed_levels: vec![0.0; LEVEL_BANDS],
            start_instant: None,
        }
    }
}

pub struct AudioEngine {
    pub state: Arc<Mutex<AudioCaptureState>>,
    active_stream: Mutex<Option<Stream>>,
}

unsafe impl Send for AudioEngine {}
unsafe impl Sync for AudioEngine {}

impl AudioEngine {
    pub fn new() -> Self {
        Self {
            state: Arc::new(Mutex::new(AudioCaptureState::default())),
            active_stream: Mutex::new(None),
        }
    }

    pub fn available_microphones() -> Vec<String> {
        let host = cpal::default_host();
        host.input_devices()
            .ok()
            .map(|devs| devs.filter_map(|d| d.name().ok()).collect())
            .unwrap_or_default()
    }

    pub fn start_recording<F>(&self, preferred_name: &str, on_levels: F) -> Result<()>
    where
        F: Fn(Vec<f32>) + Send + Sync + 'static,
    {
        self.stop_stream_only();
        let host = cpal::default_host();
        let device: Device = if !preferred_name.is_empty() {
            host.input_devices()
                .ok()
                .and_then(|mut devs| devs.find(|d| d.name().ok().as_deref() == Some(preferred_name)))
                .or_else(|| host.default_input_device())
                .ok_or_else(|| anyhow!("No microphone found"))?
        } else {
            host.default_input_device()
                .ok_or_else(|| anyhow!("No default microphone found"))?
        };

        let supported = device.default_input_config()?;
        let sample_rate = supported.sample_rate().0;
        let channels = supported.channels() as usize;
        let config: StreamConfig = supported.clone().into();

        {
            let mut st = self.state.lock().unwrap();
            st.is_recording = true;
            st.samples.clear();
            st.smoothed_levels = vec![0.0; LEVEL_BANDS];
            st.start_instant = Some(std::time::Instant::now());
        }

        let state_arc = Arc::clone(&self.state);
        let cb = Arc::new(on_levels);
        let err_fn = |err| eprintln!("WiperFlow audio stream error: {err}");

        let stream = match supported.sample_format() {
            SampleFormat::F32 => {
                let s_arc = Arc::clone(&state_arc);
                let cb_c = Arc::clone(&cb);
                device.build_input_stream(
                    &config,
                    move |data: &[f32], _| {
                        push_interleaved_f32(data, channels, sample_rate, &s_arc, &*cb_c);
                    },
                    err_fn,
                    None,
                )?
            }
            SampleFormat::I16 => {
                let s_arc = Arc::clone(&state_arc);
                let cb_c = Arc::clone(&cb);
                device.build_input_stream(
                    &config,
                    move |data: &[i16], _| {
                        let floats: Vec<f32> = data.iter().map(|&x| x as f32 / 32768.0).collect();
                        push_interleaved_f32(&floats, channels, sample_rate, &s_arc, &*cb_c);
                    },
                    err_fn,
                    None,
                )?
            }
            SampleFormat::U16 => {
                let s_arc = Arc::clone(&state_arc);
                let cb_c = Arc::clone(&cb);
                device.build_input_stream(
                    &config,
                    move |data: &[u16], _| {
                        let floats: Vec<f32> = data.iter().map(|&x| (x as f32 - 32768.0) / 32768.0).collect();
                        push_interleaved_f32(&floats, channels, sample_rate, &s_arc, &*cb_c);
                    },
                    err_fn,
                    None,
                )?
            }
            other => return Err(anyhow!("Unsupported sample format: {other:?}")),
        };

        stream.play()?;
        *self.active_stream.lock().unwrap() = Some(stream);
        Ok(())
    }

    pub fn stop_recording(&self, wav_path: &Path) -> Result<(f64, Vec<f32>)> {
        self.stop_stream_only();
        let raw_samples = {
            let mut st = self.state.lock().unwrap();
            st.is_recording = false;
            st.start_instant = None;
            st.smoothed_levels = vec![0.0; LEVEL_BANDS];
            std::mem::take(&mut st.samples)
        };
        let dur_sec = raw_samples.len() as f64 / TARGET_SAMPLE_RATE as f64;
        let normalized = normalize_speech_samples(&raw_samples);
        write_wav_file(&normalized, TARGET_SAMPLE_RATE, wav_path)?;
        Ok((dur_sec, normalized))
    }

    pub fn cancel_recording(&self) {
        self.stop_stream_only();
        let mut st = self.state.lock().unwrap();
        st.is_recording = false;
        st.start_instant = None;
        st.samples.clear();
        st.smoothed_levels = vec![0.0; LEVEL_BANDS];
    }

    pub fn elapsed_sec(&self) -> f64 {
        let st = self.state.lock().unwrap();
        st.start_instant.map(|t| t.elapsed().as_secs_f64()).unwrap_or(0.0)
    }

    fn stop_stream_only(&self) {
        let mut guard = self.active_stream.lock().unwrap();
        *guard = None;
    }
}

fn push_interleaved_f32<F>(
    data: &[f32],
    channels: usize,
    src_rate: u32,
    state: &Arc<Mutex<AudioCaptureState>>,
    on_levels: &F,
) where
    F: Fn(Vec<f32>),
{
    let ch = channels.max(1);
    let frames = data.len() / ch;
    if frames == 0 {
        return;
    }
    let mut mono = Vec::with_capacity(frames);
    for i in 0..frames {
        let mut acc = 0.0f32;
        for c in 0..ch {
            acc += data[i * ch + c];
        }
        mono.push(acc / ch as f32);
    }
    let resampled = if src_rate != TARGET_SAMPLE_RATE && mono.len() > 1 {
        let out_len = ((mono.len() as f64) * (TARGET_SAMPLE_RATE as f64 / src_rate as f64)).round() as usize;
        let mut out = Vec::with_capacity(out_len);
        let ratio = (mono.len() - 1) as f64 / (out_len.saturating_sub(1).max(1) as f64);
        for i in 0..out_len {
            let pos = i as f64 * ratio;
            let idx = pos as usize;
            let frac = (pos - idx as f64) as f32;
            let a = mono[idx];
            let b = if idx + 1 < mono.len() { mono[idx + 1] } else { a };
            out.push(a + (b - a) * frac);
        }
        out
    } else {
        mono
    };

    let levels = {
        let mut st = state.lock().unwrap();
        if !st.is_recording {
            return;
        }
        st.samples.extend_from_slice(&resampled);
        let lvl = compute_24_band_levels(&resampled, &st.smoothed_levels);
        st.smoothed_levels = lvl.clone();
        lvl
    };
    on_levels(levels);
}

/// Boosts quiet laptop mics toward -19 dBFS (up to +18 dB gain) with a soft-knee limiter (0.94 ceiling).
pub fn normalize_speech_samples(samples: &[f32]) -> Vec<f32> {
    if samples.is_empty() {
        return vec![];
    }
    let mut sum_sq = 0.0f64;
    let mut peak = 0.0f32;
    for &s in samples {
        sum_sq += (s as f64) * (s as f64);
        let a = s.abs();
        if a > peak {
            peak = a;
        }
    }
    if peak < 0.002 {
        return samples.to_vec();
    }
    let rms = (sum_sq / samples.len() as f64).sqrt() as f32;
    let gain = (0.11 / rms.max(0.005)).clamp(1.0, 8.0);
    if gain <= 1.01 && peak <= 0.94 {
        return samples.to_vec();
    }
    let knee = 0.78f32;
    let headroom = 0.16f32;
    samples
        .iter()
        .map(|&s| {
            let scaled = s * gain;
            let a = scaled.abs();
            if a <= knee {
                scaled
            } else {
                let sign = if scaled >= 0.0 { 1.0 } else { -1.0 };
                sign * (knee + headroom * ((a - knee) / headroom).tanh())
            }
        })
        .collect()
}

pub fn has_voice_activity(samples: &[f32], sample_rate: u32) -> bool {
    if samples.is_empty() {
        return false;
    }
    let peak = samples.iter().fold(0.0f32, |m, &x| m.max(x.abs()));
    if peak < 0.008 {
        return false;
    }
    let frame_len = (sample_rate / 50).max(1) as usize;
    let frame_count = samples.len() / frame_len;
    if frame_count == 0 {
        return peak >= 0.015;
    }
    let mut active = 0usize;
    for f in 0..frame_count {
        let slice = &samples[f * frame_len..(f + 1) * frame_len];
        let sq: f64 = slice.iter().map(|&x| (x as f64) * (x as f64)).sum();
        let rms = (sq / frame_len as f64).sqrt();
        if rms > 0.006 {
            active += 1;
        }
    }
    (active as f64 / frame_count as f64) >= 0.02
}

pub fn find_quiet_split_offset(samples: &[f32], min_chunk: usize, hard_max: usize, sample_rate: u32) -> Option<usize> {
    let count = samples.len();
    if count < min_chunk {
        return None;
    }
    let pause_win = ((sample_rate as f64) * 0.35).max(1.0) as usize;
    let search_span = ((sample_rate as f64) * 2.5) as usize;
    let search_start = count.saturating_sub(search_span.min(count.saturating_sub(min_chunk / 2)));
    if count >= pause_win + search_start {
        let mut pos = count - pause_win;
        while pos >= search_start {
            let slice = &samples[pos..pos + pause_win];
            let sq: f64 = slice.iter().map(|&x| (x as f64) * (x as f64)).sum();
            let rms = (sq / pause_win as f64).sqrt();
            if rms < 0.014 {
                return Some(pos + pause_win / 2);
            }
            if pos < pause_win / 2 {
                break;
            }
            pos -= pause_win / 2;
        }
    }
    if count >= hard_max {
        let dip_win = ((sample_rate as f64) * 0.25).max(1.0) as usize;
        let dip_start = count.saturating_sub(((sample_rate as f64) * 2.5) as usize);
        let mut best_off = count.saturating_sub(dip_win / 2);
        let mut best_rms = f64::MAX;
        let mut pos = dip_start;
        while pos + dip_win <= count {
            let slice = &samples[pos..pos + dip_win];
            let sq: f64 = slice.iter().map(|&x| (x as f64) * (x as f64)).sum();
            let rms = (sq / dip_win as f64).sqrt();
            if rms < best_rms {
                best_rms = rms;
                best_off = pos + dip_win / 2;
            }
            pos += (dip_win / 2).max(1);
        }
        return Some(best_off);
    }
    None
}

pub fn compute_24_band_levels(samples: &[f32], previous: &[f32]) -> Vec<f32> {
    let mut prev = vec![0.0f32; LEVEL_BANDS];
    for (i, &v) in previous.iter().take(LEVEL_BANDS).enumerate() {
        prev[i] = v;
    }
    if samples.is_empty() {
        return prev.into_iter().map(|v| v * 0.62).collect();
    }
    let mut sq = 0.0f32;
    let mut peak = 0.0f32;
    for &s in samples {
        sq += s * s;
        peak = peak.max(s.abs());
    }
    let rms = (sq / samples.len() as f32).sqrt();
    let energy = (0.65 * rms + 0.35 * peak).max(1e-5);
    let db = 20.0 * energy.log10();
    let frame_energy = ((db + 52.0) / 38.0).clamp(0.0, 1.0).powf(0.78);

    let mut out = vec![0.0f32; LEVEL_BANDS];
    let cl = LEVEL_BANDS / 2 - 1;
    let cr = LEVEL_BANDS / 2;
    for i in 0..LEVEL_BANDS {
        let arch = 0.38 + 0.62 * (std::f32::consts::PI * (i as f32 + 0.5) / LEVEL_BANDS as f32).sin();
        let dist = (i as isize - cl as isize).abs().min((i as isize - cr as isize).abs());
        let target = if dist == 0 {
            frame_energy * arch
        } else {
            let src = if i < cl { i + 1 } else { i - 1 };
            let neighbor = if frame_energy < 0.05 { 0.0 } else { prev[src] };
            (neighbor * 0.80).max(frame_energy * arch * 0.55)
        };
        let old = prev[i];
        out[i] = if target >= old {
            (old + (target - old) * 0.84).min(1.0)
        } else {
            let d = old * 0.58 + target * 0.42;
            if d < 0.015 { 0.0 } else { d.clamp(0.0, 1.0) }
        };
    }
    out
}

pub fn write_wav_file(samples: &[f32], sample_rate: u32, path: &Path) -> Result<()> {
    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent)?;
    }
    let data_size = (samples.len() * 2) as u32;
    let mut bytes = Vec::with_capacity(44 + data_size as usize);
    bytes.extend_from_slice(b"RIFF");
    bytes.extend_from_slice(&(36u32.wrapping_add(data_size)).to_le_bytes());
    bytes.extend_from_slice(b"WAVE");
    bytes.extend_from_slice(b"fmt ");
    bytes.extend_from_slice(&16u32.to_le_bytes());
    bytes.extend_from_slice(&1u16.to_le_bytes());
    bytes.extend_from_slice(&1u16.to_le_bytes());
    bytes.extend_from_slice(&sample_rate.to_le_bytes());
    bytes.extend_from_slice(&(sample_rate * 2).to_le_bytes());
    bytes.extend_from_slice(&2u16.to_le_bytes());
    bytes.extend_from_slice(&16u16.to_le_bytes());
    bytes.extend_from_slice(b"data");
    bytes.extend_from_slice(&data_size.to_le_bytes());
    for &s in samples {
        let clamped = s.clamp(-1.0, 1.0);
        let pcm = (clamped * 32767.0).round() as i16;
        bytes.extend_from_slice(&pcm.to_le_bytes());
    }
    std::fs::write(path, bytes)?;
    Ok(())
}

pub fn read_wav_samples(path: &Path) -> Option<(Vec<f32>, u32)> {
    let bytes = std::fs::read(path).ok()?;
    if bytes.len() < 44 || &bytes[0..4] != b"RIFF" || &bytes[8..12] != b"WAVE" {
        return None;
    }
    let u16_at = |o: usize| u16::from_le_bytes([bytes[o], bytes[o + 1]]);
    let u32_at = |o: usize| u32::from_le_bytes([bytes[o], bytes[o + 1], bytes[o + 2], bytes[o + 3]]);

    let mut sample_rate = 16_000u32;
    let mut channels = 1usize;
    let mut bits = 16u16;
    let mut cursor = 12usize;
    while cursor + 8 <= bytes.len() {
        let id = &bytes[cursor..cursor + 4];
        let size = u32_at(cursor + 4) as usize;
        let payload = cursor + 8;
        if id == b"fmt " && size >= 16 && payload + 16 <= bytes.len() {
            channels = (u16_at(payload + 2) as usize).max(1);
            sample_rate = u32_at(payload + 4).max(1);
            bits = u16_at(payload + 14);
        } else if id == b"data" && bits == 16 && payload < bytes.len() {
            let end = (payload + size).min(bytes.len());
            let frames = (end - payload) / (2 * channels);
            let mut out = Vec::with_capacity(frames);
            for i in 0..frames {
                let mut acc = 0.0f32;
                for c in 0..channels {
                    let off = payload + (i * channels + c) * 2;
                    let raw = i16::from_le_bytes([bytes[off], bytes[off + 1]]);
                    acc += raw as f32 / 32768.0;
                }
                out.push(acc / channels as f32);
            }
            return Some((out, sample_rate));
        }
        cursor = payload + size + (size % 2);
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn voice_activity_and_normalization() {
        let sil = vec![0.0f32; 16_000];
        assert!(!has_voice_activity(&sil, 16_000));
        let quiet: Vec<f32> = (0..16_000).map(|i| 0.03 * (i as f32 * 0.086).sin()).collect();
        assert!(has_voice_activity(&quiet, 16_000));
        let norm = normalize_speech_samples(&quiet);
        let peak = norm.iter().fold(0.0f32, |m, &x| m.max(x.abs()));
        assert!(peak <= 0.95 && peak > 0.08);
    }
}
