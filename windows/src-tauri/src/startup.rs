use anyhow::Result;

#[cfg(windows)]
pub fn set_launch_at_login(enabled: bool) -> Result<()> {
    use winreg::enums::*;
    use winreg::RegKey;
    let hkcu = RegKey::predef(HKEY_CURRENT_USER);
    let (key, _) = hkcu.create_subkey(r"Software\Microsoft\Windows\CurrentVersion\Run")?;
    if enabled {
        let exe = std::env::current_exe()?;
        let quoted = format!("\"{}\"", exe.to_string_lossy());
        key.set_value("WiperFlow", &quoted)?;
    } else {
        let _ = key.delete_value("WiperFlow");
    }
    Ok(())
}

#[cfg(not(windows))]
pub fn set_launch_at_login(_enabled: bool) -> Result<()> {
    Ok(())
}
