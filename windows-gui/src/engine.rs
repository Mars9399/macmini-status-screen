use crate::paths::AppPaths;
use crate::prefs::{EngineConfig, Prefs};
use std::fs::File;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::thread;
use std::time::Duration;

#[cfg(windows)]
use std::os::windows::process::CommandExt;

const CREATE_NO_WINDOW: u32 = 0x0800_0000;
/// Go engine exits immediately when the serial port cannot open; wait briefly so we
/// can surface stderr instead of a silent checkbox bounce.
const START_GRACE: Duration = Duration::from_millis(400);

pub struct Engine {
    child: Option<Child>,
    exe: PathBuf,
    config_path: PathBuf,
    log_path: PathBuf,
}

impl Engine {
    pub fn new(paths: &AppPaths) -> Self {
        Self {
            child: None,
            exe: paths.engine_exe.clone(),
            config_path: paths.config_path(),
            log_path: paths.engine_log_path(),
        }
    }

    pub fn exe_path(&self) -> &Path {
        &self.exe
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
            protocol: "shmi",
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

    pub fn last_error_log(&self) -> Option<String> {
        let raw = std::fs::read_to_string(&self.log_path).ok()?;
        let trimmed = raw.trim();
        if trimmed.is_empty() {
            None
        } else {
            Some(trimmed.lines().last().unwrap_or(trimmed).to_string())
        }
    }

    pub fn start(&mut self, prefs: &Prefs) -> Result<(), String> {
        self.stop();
        if !self.exe.exists() {
            return Err(format!(
                "引擎缺失: {}\n请将 usart-status.exe 与 macstatus-windows.exe 放在同一目录（拷贝整个 dist\\windows-build）。",
                self.exe.display()
            ));
        }
        if prefs.port.trim().is_empty() {
            return Err("未选择串口。请先在设定里选择可用 COM 口。".into());
        }
        self.write_config(prefs);
        let _ = std::fs::remove_file(&self.log_path);
        let log_file = File::create(&self.log_path).map_err(|e| {
            format!(
                "无法写入引擎日志 {}: {e}",
                self.log_path.display()
            )
        })?;
        let mut cmd = Command::new(&self.exe);
        cmd.arg("-config")
            .arg(&self.config_path)
            .current_dir(self.exe.parent().unwrap_or_else(|| Path::new(".")))
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::from(log_file));
        #[cfg(windows)]
        cmd.creation_flags(CREATE_NO_WINDOW);
        let mut child = cmd
            .spawn()
            .map_err(|e| format!("无法启动引擎 {}: {e}", self.exe.display()))?;

        thread::sleep(START_GRACE);
        match child.try_wait() {
            Ok(Some(status)) => {
                self.child = None;
                let detail = self
                    .last_error_log()
                    .unwrap_or_else(|| format!("进程已退出 ({status})"));
                Err(format!(
                    "副屏引擎启动失败（串口 {}）: {detail}",
                    prefs.port
                ))
            }
            Ok(None) => {
                self.child = Some(child);
                Ok(())
            }
            Err(e) => {
                let _ = child.kill();
                let _ = child.wait();
                self.child = None;
                Err(format!("检查引擎状态失败: {e}"))
            }
        }
    }

    pub fn stop(&mut self) {
        if let Some(mut child) = self.child.take() {
            let _ = child.kill();
            let _ = child.wait();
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

/// Real COM ports only — never invent COM11/COM3 placeholders (breaks other PCs).
pub fn list_ports() -> Vec<String> {
    let mut ports: Vec<String> = serialport::available_ports()
        .unwrap_or_default()
        .into_iter()
        .map(|p| p.port_name)
        .collect();
    ports.sort();
    ports
}

/// Prefer a live port when the saved preference is missing on this machine.
pub fn resolve_port(preferred: &str, ports: &[String]) -> String {
    if ports.iter().any(|p| p == preferred) {
        return preferred.to_string();
    }
    ports.first().cloned().unwrap_or_default()
}
