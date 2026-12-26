use anyhow::Result;

pub fn get_clipboard_text() -> String {
    arboard::Clipboard::new()
        .and_then(|mut cb| cb.get_text())
        .unwrap_or_default()
}

pub fn copy_text(text: &str) -> Result<()> {
    let mut cb = arboard::Clipboard::new()?;
    cb.set_text(text.to_string())?;
    Ok(())
}

#[cfg(windows)]
pub async fn insert_at_cursor(text: &str, restore_clipboard: bool) -> bool {
    use windows::Win32::UI::Input::KeyboardAndMouse::{
        SendInput, INPUT, INPUT_0, INPUT_KEYBOARD, KEYBDINPUT, KEYEVENTF_KEYUP, VK_CONTROL, VK_V,
    };

    let prev = if restore_clipboard {
        arboard::Clipboard::new().and_then(|mut cb| cb.get_text()).ok()
    } else {
        None
    };

    if copy_text(text).is_err() {
        return false;
    }
    tokio::time::sleep(std::time::Duration::from_millis(45)).await;

    let make_key = |vk: u16, up: bool| INPUT {
        r#type: INPUT_KEYBOARD,
        Anonymous: INPUT_0 {
            ki: KEYBDINPUT {
                wVk: windows::Win32::UI::Input::KeyboardAndMouse::VIRTUAL_KEY(vk),
                wScan: 0,
                dwFlags: if up { KEYEVENTF_KEYUP } else { Default::default() },
                time: 0,
                dwExtraInfo: 0,
            },
        },
    };
    let inputs = [
        make_key(VK_CONTROL.0, false),
        make_key(VK_V.0, false),
        make_key(VK_V.0, true),
        make_key(VK_CONTROL.0, true),
    ];
    let sent = unsafe { SendInput(&inputs, std::mem::size_of::<INPUT>() as i32) };

    if restore_clipboard {
        if let Some(old_text) = prev {
            tokio::time::sleep(std::time::Duration::from_millis(180)).await;
            let _ = copy_text(&old_text);
        }
    }
    sent == inputs.len() as u32
}

#[cfg(not(windows))]
pub async fn insert_at_cursor(text: &str, _restore_clipboard: bool) -> bool {
    copy_text(text).is_ok()
}
