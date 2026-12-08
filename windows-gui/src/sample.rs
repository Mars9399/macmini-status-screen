use local_ip_address::local_ip;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};
use sysinfo::{Disks, Networks, System};

#[cfg(windows)]
use std::os::windows::process::CommandExt;

#[derive(Debug, Clone, Default)]
pub struct Sample {
    pub host: String,
    pub model: String,
    pub cpu: f32,
    pub gpu: f32,
    pub memory: f32,
    pub disk: f32,
    pub net: f32,
    pub swap: f32,
    pub battery: f32,
    pub mem_text: String,
    pub net_text: String,
    pub load: String,
    pub ip: String,
    pub uptime: String,
    pub pressure: String,
    pub disk_io: String,
    pub cores: String,
    pub top: String,
    pub battery_text: String,
    pub hardware: String,
}

pub struct Sampler {
    sys: System,
    disks: Disks,
    nets: Networks,
    last_net: Instant,
    prev_recv: u64,
    prev_sent: u64,
    link_bps: u64,
    model: String,
    gpu_cached: f32,
    gpu_at: Instant,
    cpu_primed: bool,
}

impl Sampler {
    pub fn new() -> Self {
        let mut sys = System::new_all();
        sys.refresh_all();
        // Prime CPU counters so the first tick is an interval sample, not a
        // lifetime average (GetSystemTimes-from-zero ~12% floor on Mars-Laptop).
        sys.refresh_cpu_all();
        Self {
            sys,
            disks: Disks::new_with_refreshed_list(),
            nets: Networks::new_with_refreshed_list(),
            last_net: Instant::now(),
            prev_recv: 0,
            prev_sent: 0,
            link_bps: detect_link_bps(),
            model: read_model(),
            gpu_cached: 0.0,
            gpu_at: Instant::now()
                .checked_sub(Duration::from_secs(10))
                .unwrap_or_else(Instant::now),
            cpu_primed: false,
        }
    }

    pub fn tick(&mut self) -> Sample {
        self.sys.refresh_cpu_all();
        self.sys.refresh_memory();
        self.sys.refresh_processes(sysinfo::ProcessesToUpdate::All, true);
        self.disks.refresh();
        self.nets.refresh();

        let mut s = Sample::default();
        s.host = hostname();
        s.model = self.model.clone();

        if !self.cpu_primed {
            // First refresh after new() only establishes a baseline.
            self.cpu_primed = true;
            s.cpu = 0.0;
        } else {
            s.cpu = self.sys.global_cpu_usage().clamp(0.0, 100.0);
        }

        s.gpu = self.gpu_percent();
        let total = self.sys.total_memory().max(1) as f32;
        let used = self.sys.used_memory() as f32;
        s.memory = used / total * 100.0;
        s.mem_text = format!("{:.1}/{:.1}G", used / 1e9, total / 1e9);
        let st = self.sys.total_swap().max(1) as f32;
        let su = self.sys.used_swap() as f32;
        s.swap = if self.sys.total_swap() == 0 {
            0.0
        } else {
            su / st * 100.0
        };
        s.cores = format!("{}", self.sys.cpus().len());

        s.disk = 0.0;
        for d in self.disks.list() {
            let mount = d.mount_point().to_string_lossy().to_uppercase();
            if mount.starts_with("C:") {
                let tot = d.total_space().max(1) as f32;
                let avail = d.available_space() as f32;
                s.disk = (tot - avail) / tot * 100.0;
                break;
            }
        }

        let mut recv = 0u64;
        let mut sent = 0u64;
        for (name, data) in self.nets.list() {
            let lname = name.to_ascii_lowercase();
            if lname.contains("loopback")
                || lname.contains("vethernet")
                || lname.contains("wsl")
                || lname.contains("hyper-v")
                || lname.contains("bluetooth")
            {
                continue;
            }
            recv = recv.saturating_add(data.total_received());
            sent = sent.saturating_add(data.total_transmitted());
        }
        let now = Instant::now();
        let dt = now.duration_since(self.last_net).as_secs_f32().max(0.2);
        let down = if self.prev_recv == 0 {
            0.0
        } else {
            (recv.saturating_sub(self.prev_recv) as f32) * 8.0 / dt / 1e6
        };
        let up = if self.prev_sent == 0 {
            0.0
        } else {
            (sent.saturating_sub(self.prev_sent) as f32) * 8.0 / dt / 1e6
        };
        self.prev_recv = recv;
        self.prev_sent = sent;
        self.last_net = now;
        let link_mbps = (self.link_bps.max(1_000_000) as f32) / 1e6;
        s.net = ((down + up) / link_mbps * 100.0).clamp(0.0, 100.0);
        s.net_text = format!("↓{down:.1} ↑{up:.1}");
        s.disk_io = "0.0/0.0".into();

        s.load = format!("{:.2}", s.cpu / 100.0);
        s.uptime = uptime_text();
        s.pressure = if s.memory < 80.0 {
            "正常".into()
        } else if s.memory < 95.0 {
            "警告".into()
        } else {
            "临界".into()
        };
        s.ip = local_ip().map(|ip| ip.to_string()).unwrap_or_default();

        let mut best = ("".to_string(), 0.0f32);
        for (_pid, proc) in self.sys.processes() {
            let name = proc.name().to_string_lossy().to_string();
            let cpu = proc.cpu_usage();
            if name.eq_ignore_ascii_case("System Idle Process") || name.eq_ignore_ascii_case("Idle")
            {
                continue;
            }
            if cpu > best.1 {
                best = (name.chars().take(16).collect(), cpu);
            }
        }
        s.top = if best.0.is_empty() {
            String::new()
        } else {
            format!("{} {:.0}%", best.0, best.1)
        };

        s.battery = 0.0;
        s.battery_text = "无".into();
        s.hardware = format!(
            "{}  ·  {}核  ·  {}  ·  磁盘 {:.0}%",
            s.model,
            s.cores,
            s.mem_text,
            s.disk
        );
        s
    }

    fn gpu_percent(&mut self) -> f32 {
        if self.gpu_at.elapsed() < Duration::from_secs(2) {
            return self.gpu_cached;
        }
        self.gpu_at = Instant::now();
        self.gpu_cached = sample_gpu();
        self.gpu_cached
    }
}

fn sample_gpu() -> f32 {
    if let Some(v) = nvidia_gpu() {
        return v;
    }
    pdh_gpu_3d()
}

fn nvidia_gpu() -> Option<f32> {
    let mut cmd = std::process::Command::new("nvidia-smi");
    cmd.args([
        "--query-gpu=utilization.gpu",
        "--format=csv,noheader,nounits",
    ]);
    #[cfg(windows)]
    cmd.creation_flags(0x0800_0000);
    let out = cmd.output().ok()?;
    if !out.status.success() {
        return None;
    }
    let text = String::from_utf8_lossy(&out.stdout);
    let line = text.lines().next()?.trim();
    line.parse::<f32>().ok().map(|v| v.clamp(0.0, 100.0))
}

fn pdh_gpu_3d() -> f32 {
    let ps = "(Get-Counter '\\GPU Engine(*engtype_3D*)\\Utilization Percentage' -ErrorAction SilentlyContinue).CounterSamples | Measure-Object -Property CookedValue -Maximum | Select-Object -ExpandProperty Maximum";
    let mut cmd = std::process::Command::new("powershell");
    cmd.args(["-NoProfile", "-NonInteractive", "-Command", ps]);
    #[cfg(windows)]
    cmd.creation_flags(0x0800_0000);
    let Ok(out) = cmd.output() else {
        return 0.0;
    };
    let text = String::from_utf8_lossy(&out.stdout);
    text.trim()
        .parse::<f32>()
        .unwrap_or(0.0)
        .clamp(0.0, 100.0)
}

fn detect_link_bps() -> u64 {
    let ps = "(Get-NetAdapter | Where-Object { $_.Status -eq 'Up' -and $_.Name -notmatch 'vEthernet|WSL|Hyper-V|Loopback|Bluetooth' } | Sort-Object -Property LinkSpeed -Descending | Select-Object -First 1).Speed";
    let mut cmd = std::process::Command::new("powershell");
    cmd.args(["-NoProfile", "-NonInteractive", "-Command", ps]);
    #[cfg(windows)]
    cmd.creation_flags(0x0800_0000);
    if let Ok(out) = cmd.output() {
        if let Ok(v) = String::from_utf8_lossy(&out.stdout).trim().parse::<u64>() {
            if v > 0 {
                return v;
            }
        }
    }
    1_000_000_000
}

fn hostname() -> String {
    System::host_name()
        .map(|n| n.split('.').next().unwrap_or(&n).to_string())
        .unwrap_or_else(|| "Windows".into())
}

fn uptime_text() -> String {
    let boot = System::boot_time();
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs();
    let sec = now.saturating_sub(boot);
    let days = sec / 86400;
    let hours = (sec % 86400) / 3600;
    let mins = (sec % 3600) / 60;
    if days > 0 {
        format!("{days}天 {hours:02}:{mins:02}")
    } else {
        format!("{hours:02}:{mins:02}")
    }
}

fn read_model() -> String {
    let mut cmd = std::process::Command::new("wmic");
    cmd.args(["computersystem", "get", "model"]);
    #[cfg(windows)]
    cmd.creation_flags(0x0800_0000);
    let Ok(out) = cmd.output() else {
        return "PC".into();
    };
    let text = String::from_utf8_lossy(&out.stdout);
    for line in text.lines() {
        let line = line.trim();
        if line.is_empty() || line.eq_ignore_ascii_case("Model") {
            continue;
        }
        return line.to_string();
    }
    "PC".into()
}
