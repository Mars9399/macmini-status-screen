use crate::prefs::{EngineConfig, Prefs};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};

#[cfg(windows)]
use std::os::windows::process::CommandExt;

const CREATE_NO_WINDOW: u32 = 0x0800_0000;

pub struct Engine {
    child: Option<Child>,
    exe: PathBuf,
    config_path: PathBuf,
}

impl Engine {
    pub fn new(root: &Path) -> Self {
        let candidates = [
            root.join("dist/windows-build/usart-status.exe"),
            root.join("dist/windows/usart-status.exe"),
        ];
        let exe = candidates
            .into_iter()
            .find(|p| p.exists())
            .unwrap_or_else(|| root.join("dist/windows-build/usart-status.exe"));
        let config_path = root.join("dist/windows-build/gui-config.json");
        Self {
            child: None,
            exe,
            config_path,
        }
    }

    pub fn is_running(&mut self) -> bool {
        match self.child.as_mut() {
            Some(child) => match child.try_wait() {
                Ok(None) => true,
                Ok(Some(_)) | Err(_) => {
                    self.child = None;
                    false
                }
            },
            None => false,
        }
    }

    pub fn write_config(&self, prefs: &Prefs) {
        let (gauges, mut texts) = prefs.gauges_and_texts();
        texts.retain(|t| *t != "host");
        let cfg = EngineConfig {
            port: &prefs.port,
            wallpaper: prefs.wallpaper,
            wallpaper_auto: prefs.wallpaper_auto,
            wallpaper_random: prefs.wallpaper_random,
            wallpaper_seconds: prefs.wallpaper_seconds.max(5),
            gauges,
            texts,
            interval: 1000,
        };
        if let Some(parent) = self.config_path.parent() {
            let _ = std::fs::create_dir_all(parent);
        }
        if let Ok(raw) = serde_json::to_string_pretty(&cfg) {
            let _ = std::fs::write(&self.config_path, raw);
        }
    }

    pub fn start(&mut self, prefs: &Prefs) -> Result<(), String> {
        self.stop();
        if !self.exe.exists() {
            return Err(format!("引擎缺失: {}", self.exe.display()));
        }
        self.write_config(prefs);
        let mut cmd = Command::new(&self.exe);
        cmd.arg("-config")
            .arg(&self.config_path)
            .current_dir(self.exe.parent().unwrap_or_else(|| Path::new(".")))
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null());
        #[cfg(windows)]
        cmd.creation_flags(CREATE_NO_WINDOW);
        match cmd.spawn() {
            Ok(child) => {
                self.child = Some(child);
                Ok(())
            }
            Err(e) => Err(e.to_string()),
        }
    }

    pub fn stop(&mut self) {
        if let Some(mut child) = self.child.take() {
            let _ = child.kill();
            let _ = child.wait();
        }
    }

    pub fn restart_if_running(&mut self, prefs: &Prefs, want_on: bool) {
        if want_on {
            let _ = self.start(prefs);
        } else {
            self.stop();
        }
    }
}

impl Drop for Engine {
    fn drop(&mut self) {
        self.stop();
    }
}

#[cfg(windows)]
pub fn set_prevent_sleep(enabled: bool) {
    #[link(name = "kernel32")]
    extern "system" {
        fn SetThreadExecutionState(es_flags: u32) -> u32;
    }
    const ES_CONTINUOUS: u32 = 0x8000_0000;
    const ES_SYSTEM_REQUIRED: u32 = 0x0000_0001;
    const ES_DISPLAY_REQUIRED: u32 = 0x0000_0002;
    let mut flags = ES_CONTINUOUS;
    if enabled {
        flags |= ES_SYSTEM_REQUIRED | ES_DISPLAY_REQUIRED;
    }
    unsafe {
        let _ = SetThreadExecutionState(flags);
    }
}

#[cfg(not(windows))]
pub fn set_prevent_sleep(_enabled: bool) {}

pub fn list_ports() -> Vec<String> {
    let mut ports: Vec<String> = serialport::available_ports()
        .unwrap_or_default()
        .into_iter()
        .map(|p| p.port_name)
        .collect();
    ports.sort();
    if ports.is_empty() {
        ports = vec!["COM11".into(), "COM3".into()];
    }
    ports
}
