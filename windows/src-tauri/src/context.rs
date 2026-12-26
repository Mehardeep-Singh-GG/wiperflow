use crate::models::AppContextSnapshot;

#[cfg(windows)]
pub fn capture_foreground_context() -> AppContextSnapshot {
    use windows::Win32::Foundation::CloseHandle;
    use windows::Win32::System::ProcessStatus::GetModuleBaseNameW;
    use windows::Win32::System::Threading::{OpenProcess, PROCESS_QUERY_INFORMATION, PROCESS_VM_READ};
    use windows::Win32::UI::WindowsAndMessaging::{
        GetForegroundWindow, GetWindowTextW, GetWindowThreadProcessId,
    };

    unsafe {
        let hwnd = GetForegroundWindow();
        if hwnd.0.is_null() {
            return AppContextSnapshot::default();
        }
        let mut title_buf = [0u16; 512];
        let tlen = GetWindowTextW(hwnd, &mut title_buf);
        let window_title = if tlen > 0 {
            String::from_utf16_lossy(&title_buf[..tlen as usize])
        } else {
            String::new()
        };

        let mut pid = 0u32;
        GetWindowThreadProcessId(hwnd, Some(&mut pid));
        let mut app_exe = String::new();
        if pid != 0 {
            if let Ok(proc_h) = OpenProcess(PROCESS_QUERY_INFORMATION | PROCESS_VM_READ, false, pid) {
                let mut name_buf = [0u16; 260];
                let nlen = GetModuleBaseNameW(proc_h, None, &mut name_buf);
                if nlen > 0 {
                    app_exe = String::from_utf16_lossy(&name_buf[..nlen as usize]);
                }
                let _ = CloseHandle(proc_h);
            }
        }
        let app_name = app_exe.trim_end_matches(".exe").trim_end_matches(".EXE").to_string();
        AppContextSnapshot { app_name, app_exe, window_title }
    }
}

#[cfg(not(windows))]
pub fn capture_foreground_context() -> AppContextSnapshot {
    AppContextSnapshot::default()
}
