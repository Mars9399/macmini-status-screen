use local_ip_address::local_ip;
use std::sync::{Arc, Mutex};
use std::thread;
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

/// What the UI actually needs this tick — skip expensive work when unused.
#[derive(Debug, Clone, Copy, Default)]
pub struct SampleNeed {
    pub top: bool,
    pub gpu: bool,
}

pub struct Sampler {
    sys: System,
    disks: Disks,
    nets: Networks,
    last_net: Instant,
    prev_recv: u64,
    prev_sent: u64,
    link_bps: Arc<Mutex<u64>>,
    model: Arc<Mutex<String>>,
    host: String,
    cpu_primed: bool,
    disk_cached: f32,
    disk_at: Instant,
    gpu: Arc<Mutex<f32>>,
    top_cached: String,
    top_at: Instant,
}

impl Sampler {
    pub fn new() -> Self {
        let mut sys = System::new();
        // Lightweight prime — avoid System::new_all() enumerating every process at startup.
        sys.refresh_cpu_all();
        sys.refresh_memory();
        // Establish CPU baseline so the first tick is an interval sample.
        sys.refresh_cpu_all();

        let gpu = Arc::new(Mutex::new(0.0_f32));
        {
            let gpu = Arc::clone(&gpu);
            let _ = thread::Builder::new()
                .name("gpu-sample".into())
                .spawn(move || gpu_refresh_loop(gpu));
        }

        let model = Arc::new(Mutex::new("PC".to_string()));
        {
            let model = Arc::clone(&model);
            let _ = thread::Builder::new()
                .name("model-detect".into())
                .spawn(move || {
                    let m = read_model();
                    if let Ok(mut g) = model.lock() {
                        *g = m;
                    }
                });
        }

        let link_bps = Arc::new(Mutex::new(1_000_000_000u64));
        {
            let link_bps = Arc::clone(&link_bps);
            let _ = thread::Builder::new()
                .name("link-detect".into())
                .spawn(move || {
                    let bps = detect_link_bps();
                    if let Ok(mut g) = link_bps.lock() {
                        *g = bps;
                    }
                });
        }

        let disks = Disks::new_with_refreshed_list();
        let disk_cached = disk_c_percent(&disks);

        Self {
            sys,
            disks,
            nets: Networks::new_with_refreshed_list(),
            last_net: Instant::now(),
            prev_recv: 0,
            prev_sent: 0,
            link_bps,
            model,
            host: hostname(),
            cpu_primed: false,
            disk_cached,
            disk_at: Instant::now(),
            gpu,
            top_cached: String::new(),
            top_at: Instant::now()
                .checked_sub(Duration::from_secs(10))
                .unwrap_or_else(Instant::now),
        }
    }

    pub fn tick(&mut self, need: SampleNeed) -> Sample {
        self.sys.refresh_cpu_all();
        self.sys.refresh_memory();
        self.nets.refresh();

        // Disk capacity barely moves — refresh rarely (Explorer semantics).
        if self.disk_at.elapsed() >= Duration::from_secs(30) {
            self.disks.refresh();
            self.disk_cached = disk_c_percent(&self.disks);
            self.disk_at = Instant::now();
        }

        let model = self
            .model
            .lock()
            .map(|g| g.clone())
            .unwrap_or_else(|_| "PC".into());
        let link_bps = self
            .link_bps
            .lock()
            .map(|g| *g)
            .unwrap_or(1_000_000_000)
            .max(1_000_000);

        let mut s = Sample::default();
        s.host = self.host.clone();
        s.model = model;

        if !self.cpu_primed {
            // First refresh after new() only establishes a baseline.
            self.cpu_primed = true;
            s.cpu = 0.0;
        } else {
            s.cpu = self.sys.global_cpu_usage().clamp(0.0, 100.0);
        }

        s.gpu = if need.gpu {
            self.gpu
                .lock()
                .map(|g| *g)
                .unwrap_or(0.0)
                .clamp(0.0, 100.0)
        } else {
            0.0
        };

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
        s.disk = self.disk_cached;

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
        let link_mbps = (link_bps as f32) / 1e6;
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

        if need.top {
            // Full process walk is expensive — at most every 2s, and only when shown.
            if self.top_at.elapsed() >= Duration::from_secs(2) {
                self.sys
                    .refresh_processes(sysinfo::ProcessesToUpdate::All, true);
                self.top_cached = pick_top_process(&self.sys);
                self.top_at = Instant::now();
            }
            s.top = self.top_cached.clone();
        } else {
            s.top.clear();
        }

        let (bat_pct, bat_text) = system_battery();
        s.battery = bat_pct;
        s.battery_text = bat_text;
        s.hardware = format!(
            "{}  ·  {}核  ·  {}  ·  磁盘 {:.0}%",
            s.model,
            s.cores,
            s.mem_text,
            s.disk
        );
        s
    }
}

/// Laptop/UPS charge via GetSystemPowerStatus. No pack → 0% / "无".
#[cfg(windows)]
fn system_battery() -> (f32, String) {
    #[repr(C)]
    struct SystemPowerStatus {
        ac_line_status: u8,
        battery_flag: u8,
        battery_life_percent: u8,
        system_status_flag: u8,
        battery_life_time: u32,
        battery_full_life_time: u32,
    }

    #[link(name = "kernel32")]
    extern "system" {
        fn GetSystemPowerStatus(status: *mut SystemPowerStatus) -> i32;
    }

    let mut st = SystemPowerStatus {
        ac_line_status: 0,
        battery_flag: 0,
        battery_life_percent: 255,
        system_status_flag: 0,
        battery_life_time: 0,
        battery_full_life_time: 0,
    };
    unsafe {
        if GetSystemPowerStatus(&mut st) == 0 {
            return (0.0, "无".into());
        }
    }
    // Bit 7: no system battery (typical desktop).
    if st.battery_flag & 0x80 != 0 {
        return (0.0, "无".into());
    }
    let mut pct = st.battery_life_percent as f32;
    if st.battery_life_percent == 255 {
        pct = 0.0;
    }
    pct = pct.clamp(0.0, 100.0);
    let plug = match st.ac_line_status {
        1 => "充电",
        _ => "电池",
    };
    (pct, format!("{plug} {pct:.0}%"))
}

#[cfg(not(windows))]
fn system_battery() -> (f32, String) {
    (0.0, "无".into())
}

fn disk_c_percent(disks: &Disks) -> f32 {
    for d in disks.list() {
        let mount = d.mount_point().to_string_lossy().to_uppercase();
        if mount.starts_with("C:") {
            let tot = d.total_space().max(1) as f32;
            let avail = d.available_space() as f32;
            return (tot - avail) / tot * 100.0;
        }
    }
    0.0
}

fn pick_top_process(sys: &System) -> String {
    let mut best = ("".to_string(), 0.0f32);
    for (_pid, proc) in sys.processes() {
        let name = proc.name().to_string_lossy().to_string();
        let cpu = proc.cpu_usage();
        if name.eq_ignore_ascii_case("System Idle Process") || name.eq_ignore_ascii_case("Idle") {
            continue;
        }
        if cpu > best.1 {
            best = (name.chars().take(16).collect(), cpu);
        }
    }
    if best.0.is_empty() {
        String::new()
    } else {
        format!("{} {:.0}%", best.0, best.1)
    }
}

fn gpu_refresh_loop(slot: Arc<Mutex<f32>>) {
    // Probe once whether nvidia-smi exists so we do not spawn it every cycle on miss.
    let has_nvidia = nvidia_gpu().is_some();
    #[cfg(windows)]
    let mut pdh = NativeGpuPdh::open();
    loop {
        let pct = if has_nvidia {
            nvidia_gpu().unwrap_or(0.0)
        } else {
            #[cfg(windows)]
            {
                pdh.as_mut().map(|p| p.sample()).unwrap_or(0.0)
            }
            #[cfg(not(windows))]
            {
                0.0
            }
        };
        if let Ok(mut g) = slot.lock() {
            *g = pct;
        }
        // Status rings do not need sub-2s GPU churn; keep the sampler near-idle.
        thread::sleep(Duration::from_secs(3));
    }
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

/// In-process PDH for Task Manager-style 3D GPU util — never spawn PowerShell.
#[cfg(windows)]
struct NativeGpuPdh {
    query: isize,
    counter: isize,
    primed: bool,
}

#[cfg(windows)]
impl NativeGpuPdh {
    fn open() -> Option<Self> {
        unsafe {
            let mut query: isize = 0;
            if PdhOpenQueryW(std::ptr::null(), 0, &mut query) != 0 || query == 0 {
                return None;
            }
            let path: Vec<u16> = "\\GPU Engine(*engtype_3D*)\\Utilization Percentage\0"
                .encode_utf16()
                .collect();
            let mut counter: isize = 0;
            if PdhAddEnglishCounterW(query, path.as_ptr(), 0, &mut counter) != 0 || counter == 0 {
                let _ = PdhCloseQuery(query);
                return None;
            }
            Some(Self {
                query,
                counter,
                primed: false,
            })
        }
    }

    fn sample(&mut self) -> f32 {
        unsafe {
            let mut status = PdhCollectQueryData(self.query);
            if !self.primed {
                self.primed = true;
                thread::sleep(Duration::from_millis(200));
                status = PdhCollectQueryData(self.query);
            }
            let _ = status;

            let mut buf_size: u32 = 0;
            let mut item_count: u32 = 0;
            let mut r = PdhGetFormattedCounterArrayW(
                self.counter,
                PDH_FMT_DOUBLE,
                &mut buf_size,
                &mut item_count,
                std::ptr::null_mut(),
            );
            if r != PDH_MORE_DATA && r != 0 {
                return 0.0;
            }
            if buf_size == 0 || item_count == 0 {
                return 0.0;
            }
            let mut buf = vec![0u8; buf_size as usize];
            r = PdhGetFormattedCounterArrayW(
                self.counter,
                PDH_FMT_DOUBLE,
                &mut buf_size,
                &mut item_count,
                buf.as_mut_ptr(),
            );
            if r != 0 || item_count == 0 {
                return 0.0;
            }
            let mut max = 0.0_f64;
            let item_size = std::mem::size_of::<PdhFmtCounterValueItem>().max(1);
            // Bound by buffer — a garbage item_count must never spin forever.
            let n = (item_count as usize)
                .min(buf_size as usize / item_size)
                .min(4096);
            for i in 0..n {
                let item =
                    &*(buf.as_ptr().add(i * item_size) as *const PdhFmtCounterValueItem);
                if item.c_status != 0 {
                    continue;
                }
                if item.double_value.is_finite() && item.double_value > max {
                    max = item.double_value;
                }
            }
            max.clamp(0.0, 100.0) as f32
        }
    }
}

#[cfg(windows)]
impl Drop for NativeGpuPdh {
    fn drop(&mut self) {
        unsafe {
            if self.query != 0 {
                let _ = PdhCloseQuery(self.query);
            }
        }
    }
}

#[cfg(windows)]
#[repr(C)]
struct PdhFmtCounterValueItem {
    sz_name: *const u16,
    c_status: u32,
    _pad: u32,
    double_value: f64,
}

#[cfg(windows)]
const PDH_FMT_DOUBLE: u32 = 0x0000_0200;
#[cfg(windows)]
const PDH_MORE_DATA: u32 = 0x8000_07D2;

#[cfg(windows)]
#[link(name = "pdh")]
extern "system" {
    fn PdhOpenQueryW(data_source: *const u16, user_data: usize, query: *mut isize) -> u32;
    fn PdhAddEnglishCounterW(
        query: isize,
        counter_path: *const u16,
        user_data: usize,
        counter: *mut isize,
    ) -> u32;
    fn PdhCollectQueryData(query: isize) -> u32;
    fn PdhGetFormattedCounterArrayW(
        counter: isize,
        format: u32,
        buffer_size: *mut u32,
        item_count: *mut u32,
        item_buffer: *mut u8,
    ) -> u32;
    fn PdhCloseQuery(query: isize) -> u32;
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
