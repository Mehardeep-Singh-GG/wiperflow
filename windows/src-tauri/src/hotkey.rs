use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

#[derive(Debug, Clone)]
pub enum HotkeyEvent {
    StartDictate,
    StopDictate,
    Cancel,
    LatchHandsFree,
    Debug(String),
}

pub struct HotkeyConfig {
    pub trigger: String,
    pub double_tap_enabled: bool,
}

#[derive(Default)]
struct StateMachine {
    trigger_down: bool,
    is_recording: bool,
    is_hands_free: bool,
    last_tap_up: Option<Instant>,
    down_at: Option<Instant>,
}

#[cfg(windows)]
static HOOK_CTX: Mutex<Option<(Arc<Mutex<HotkeyConfig>>, Arc<Mutex<StateMachine>>, Arc<dyn Fn(HotkeyEvent) + Send + Sync>)>> = Mutex::new(None);

pub fn start_hotkey_listener<F>(trigger: String, double_tap_enabled: bool, on_event: F) -> Arc<Mutex<HotkeyConfig>>
where
    F: Fn(HotkeyEvent) + Send + Sync + 'static,
{
    let cfg = Arc::new(Mutex::new(HotkeyConfig { trigger, double_tap_enabled }));
    let cfg_ret = Arc::clone(&cfg);

    #[cfg(windows)]
    {
        let sm = Arc::new(Mutex::new(StateMachine::default()));
        let cb: Arc<dyn Fn(HotkeyEvent) + Send + Sync> = Arc::new(on_event);
        *HOOK_CTX.lock().unwrap() = Some((cfg, sm, cb));

        std::thread::spawn(|| unsafe {
            use windows::Win32::UI::WindowsAndMessaging::{
                DispatchMessageW, GetMessageW, SetWindowsHookExW, TranslateMessage,
                WH_KEYBOARD_LL, MSG,
            };
            let hook = SetWindowsHookExW(WH_KEYBOARD_LL, Some(ll_keyboard_proc), None, 0);
            if hook.is_err() {
                return;
            }
            let mut msg = MSG::default();
            while GetMessageW(&mut msg, None, 0, 0).as_bool() {
                let _ = TranslateMessage(&msg);
                DispatchMessageW(&msg);
            }
        });
    }

    #[cfg(not(windows))]
    {
        let _ = on_event;
    }

    cfg_ret
}

#[cfg(windows)]
unsafe extern "system" fn ll_keyboard_proc(
    code: i32,
    wparam: windows::Win32::Foundation::WPARAM,
    lparam: windows::Win32::Foundation::LPARAM,
) -> windows::Win32::Foundation::LRESULT {
    use windows::Win32::UI::Input::KeyboardAndMouse::{GetAsyncKeyState, VK_CONTROL, VK_ESCAPE, VK_LWIN, VK_MENU, VK_RCONTROL, VK_RMENU, VK_RWIN, VK_SPACE};
    use windows::Win32::UI::WindowsAndMessaging::{
        CallNextHookEx, KBDLLHOOKSTRUCT, WM_KEYDOWN, WM_KEYUP, WM_SYSKEYDOWN, WM_SYSKEYUP,
    };

    if code >= 0 {
        let kb = *(lparam.0 as *const KBDLLHOOKSTRUCT);
        let vk = kb.vkCode as u16;
        let msg = wparam.0 as u32;
        let is_down = msg == WM_KEYDOWN || msg == WM_SYSKEYDOWN;
        let is_up = msg == WM_KEYUP || msg == WM_SYSKEYUP;

        let snapshot = HOOK_CTX.lock().ok().and_then(|g| g.clone());
        if let Some((cfg_arc, sm_arc, cb)) = snapshot {
            let (trigger, double_tap) = {
                let c = cfg_arc.lock().unwrap();
                (c.trigger.clone(), c.double_tap_enabled)
            };

            if is_down && vk == VK_ESCAPE.0 {
                let mut sm = sm_arc.lock().unwrap();
                if sm.is_recording {
                    sm.is_recording = false;
                    sm.is_hands_free = false;
                    cb(HotkeyEvent::Cancel);
                }
            }

            let matched = match trigger.as_str() {
                "RightCtrl" => vk == VK_RCONTROL.0,
                "CtrlWin" => {
                    let ctrl = (GetAsyncKeyState(VK_CONTROL.0 as i32) as u16 & 0x8000) != 0;
                    let win = ((GetAsyncKeyState(VK_LWIN.0 as i32) as u16 | GetAsyncKeyState(VK_RWIN.0 as i32) as u16) & 0x8000) != 0;
                    (vk == VK_LWIN.0 || vk == VK_RWIN.0 || vk == VK_CONTROL.0) && (if is_down { ctrl && win } else { true })
                }
                "AltSpace" => {
                    let alt = (GetAsyncKeyState(VK_MENU.0 as i32) as u16 & 0x8000) != 0;
                    vk == VK_SPACE.0 && (if is_down { alt } else { true })
                }
                _ => vk == VK_RMENU.0, // Right Alt default
            };

            if matched && (is_down || is_up) {
                let now = Instant::now();
                let mut events = Vec::new();
                {
                    let mut sm = sm_arc.lock().unwrap();
                    if is_down && !sm.trigger_down {
                        sm.trigger_down = true;
                        sm.down_at = Some(now);
                        if sm.is_recording && sm.is_hands_free {
                            sm.is_recording = false;
                            sm.is_hands_free = false;
                            events.push(HotkeyEvent::StopDictate);
                        } else if double_tap
                            && sm
                                .last_tap_up
                                .map(|t| now.duration_since(t) <= Duration::from_millis(420))
                                .unwrap_or(false)
                        {
                            sm.last_tap_up = None;
                            sm.is_recording = true;
                            sm.is_hands_free = true;
                            events.push(HotkeyEvent::StartDictate);
                            events.push(HotkeyEvent::LatchHandsFree);
                        } else if !sm.is_recording {
                            sm.is_recording = true;
                            sm.is_hands_free = false;
                            events.push(HotkeyEvent::StartDictate);
                        }
                    } else if is_up && sm.trigger_down {
                        sm.trigger_down = false;
                        let held = sm.down_at.map(|d| now.duration_since(d)).unwrap_or_default();
                        if sm.is_recording && !sm.is_hands_free {
                            if held < Duration::from_millis(280) && double_tap {
                                // Short tap: cancel silently & remember tap for possible double-tap lock
                                sm.is_recording = false;
                                sm.last_tap_up = Some(now);
                                events.push(HotkeyEvent::Cancel);
                            } else {
                                sm.is_recording = false;
                                sm.last_tap_up = None;
                                events.push(HotkeyEvent::StopDictate);
                            }
                        }
                    }
                }
                for ev in events {
                    cb(ev);
                }
                cb(HotkeyEvent::Debug(format!("vk={vk} down={is_down}")));
            }
        }
    }
    CallNextHookEx(None, code, wparam, lparam)
}
