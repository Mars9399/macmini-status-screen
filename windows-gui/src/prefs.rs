use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::path::Path;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum ShowAs {
    Off,
    Gauge,
    Text,
}

impl ShowAs {
    pub fn label(self) -> &'static str {
        match self {
            Self::Off => "关",
            Self::Gauge => "仪表",
            Self::Text => "文字",
        }
    }

    pub fn from_label(s: &str) -> Self {
        match s {
            "仪表" => Self::Gauge,
            "文字" => Self::Text,
            _ => Self::Off,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub struct MetricDef {
    pub key: &'static str,
    pub title: &'static str,
    pub can_gauge: bool,
}

pub const METRICS: &[MetricDef] = &[
    MetricDef { key: "cpu", title: "CPU", can_gauge: true },
    MetricDef { key: "gpu", title: "GPU", can_gauge: true },
    MetricDef { key: "memory", title: "内存", can_gauge: true },
    MetricDef { key: "disk", title: "硬盘", can_gauge: true },
    MetricDef { key: "net", title: "网络", can_gauge: true },
    MetricDef { key: "swap", title: "交换", can_gauge: true },
    MetricDef { key: "battery", title: "外设电池", can_gauge: true },
    MetricDef { key: "host", title: "主机名", can_gauge: false },
    MetricDef { key: "model", title: "型号", can_gauge: false },
    MetricDef { key: "uptime", title: "运行时间", can_gauge: false },
    MetricDef { key: "pressure", title: "内存压力", can_gauge: false },
    MetricDef { key: "diskIO", title: "磁盘读写", can_gauge: false },
    MetricDef { key: "load", title: "负载", can_gauge: false },
    MetricDef { key: "ip", title: "地址", can_gauge: false },
    MetricDef { key: "top", title: "最高进程", can_gauge: false },
    MetricDef { key: "cores", title: "核数", can_gauge: false },
];

pub const WALLPAPERS: &[(u8, &str)] = &[
    (1, "索诺玛地平线"),
    (2, "索诺玛"),
    (3, "蓝色"),
    (4, "紫色"),
    (5, "橙色"),
    (6, "默认航拍"),
];

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Prefs {
    pub port: String,
    pub wallpaper: u8,
    pub prevent_sleep: bool,
    pub mode: BTreeMap<String, ShowAs>,
}

impl Default for Prefs {
    fn default() -> Self {
        let mut mode = BTreeMap::new();
        mode.insert("cpu".into(), ShowAs::Gauge);
        mode.insert("gpu".into(), ShowAs::Gauge);
        mode.insert("memory".into(), ShowAs::Gauge);
        mode.insert("disk".into(), ShowAs::Gauge);
        mode.insert("net".into(), ShowAs::Gauge);
        mode.insert("swap".into(), ShowAs::Text);
        mode.insert("battery".into(), ShowAs::Text);
        mode.insert("host".into(), ShowAs::Text);
        mode.insert("model".into(), ShowAs::Off);
        mode.insert("uptime".into(), ShowAs::Text);
        mode.insert("pressure".into(), ShowAs::Text);
        mode.insert("diskIO".into(), ShowAs::Off);
        mode.insert("load".into(), ShowAs::Text);
        mode.insert("ip".into(), ShowAs::Text);
        mode.insert("top".into(), ShowAs::Text);
        mode.insert("cores".into(), ShowAs::Off);
        Self {
            port: "COM11".into(),
            wallpaper: 1,
            prevent_sleep: true,
            mode,
        }
    }
}

impl Prefs {
    pub fn load(path: &Path) -> Self {
        let Ok(raw) = std::fs::read_to_string(path) else {
            return Self::default();
        };
        serde_json::from_str(&raw).unwrap_or_default()
    }

    pub fn save(&self, path: &Path) {
        if let Some(parent) = path.parent() {
            let _ = std::fs::create_dir_all(parent);
        }
        if let Ok(raw) = serde_json::to_string_pretty(self) {
            let _ = std::fs::write(path, raw);
        }
    }

    pub fn style(&self, key: &str) -> ShowAs {
        let def = METRICS.iter().find(|m| m.key == key);
        let style = self.mode.get(key).copied().unwrap_or(ShowAs::Off);
        if style == ShowAs::Gauge && def.map(|d| d.can_gauge) != Some(true) {
            ShowAs::Text
        } else {
            style
        }
    }

    pub fn gauges_and_texts(&self) -> (Vec<&'static str>, Vec<&'static str>) {
        let mut gauges = Vec::new();
        let mut texts = Vec::new();
        for m in METRICS {
            match self.style(m.key) {
                ShowAs::Gauge if m.can_gauge && gauges.len() < 5 => gauges.push(m.key),
                ShowAs::Gauge => texts.push(m.key),
                ShowAs::Text => texts.push(m.key),
                ShowAs::Off => {}
            }
        }
        if gauges.is_empty() {
            gauges = vec!["cpu", "gpu", "memory", "disk", "net"];
        }
        (gauges, texts)
    }
}

#[derive(Debug, Serialize)]
pub struct EngineConfig<'a> {
    pub port: &'a str,
    pub wallpaper: u8,
    pub gauges: Vec<&'a str>,
    pub texts: Vec<&'a str>,
    pub interval: u32,
}
