use std::path::{Path, PathBuf};

/// Resolved layout for repo checkouts and portable `dist\windows-build` copies.
#[derive(Debug, Clone)]
pub struct AppPaths {
    /// Repo root when present; otherwise the portable package directory.
    #[allow(dead_code)]
    pub root: PathBuf,
    /// Directory that holds gui-prefs / gui-config / engine log (always writable beside data).
    pub data_dir: PathBuf,
    pub engine_exe: PathBuf,
    pub pic_dir: PathBuf,
}

impl AppPaths {
    pub fn prefs_path(&self) -> PathBuf {
        self.data_dir.join("gui-prefs.json")
    }

    pub fn config_path(&self) -> PathBuf {
        self.data_dir.join("gui-config.json")
    }

    pub fn engine_log_path(&self) -> PathBuf {
        self.data_dir.join("engine-stderr.log")
    }
}

/// Discover paths so a bare `dist\windows-build` folder works on any PC.
///
/// Priority:
/// 1. Portable: `usart-status.exe` next to `macstatus-windows.exe`
/// 2. Repo: walk up until `gpu/MacStatus/pic/1.jpg` exists
/// 3. Last resort: directory of the GUI exe (never a hard-coded machine path)
pub fn discover() -> AppPaths {
    let exe = std::env::current_exe().ok();
    let exe_dir = exe
        .as_ref()
        .and_then(|p| p.parent())
        .map(|p| p.to_path_buf());

    if let Some(dir) = exe_dir.as_ref() {
        let beside = dir.join("usart-status.exe");
        if beside.exists() {
            let root = find_repo_root(dir).unwrap_or_else(|| dir.clone());
            return AppPaths {
                pic_dir: resolve_pic_dir(&root, dir),
                engine_exe: beside,
                data_dir: dir.clone(),
                root,
            };
        }
    }

    if let Some(root) = find_repo_root_from_exe_or_cwd(exe.as_deref()) {
        let data = root.join("dist/windows-build");
        let engine = [
            data.join("usart-status.exe"),
            root.join("dist/windows/usart-status.exe"),
        ]
        .into_iter()
        .find(|p| p.exists())
        .unwrap_or_else(|| data.join("usart-status.exe"));
        return AppPaths {
            pic_dir: resolve_pic_dir(&root, &data),
            engine_exe: engine,
            data_dir: data,
            root,
        };
    }

    let dir = exe_dir.unwrap_or_else(|| {
        std::env::current_dir().unwrap_or_else(|_| PathBuf::from("."))
    });
    AppPaths {
        pic_dir: resolve_pic_dir(&dir, &dir),
        engine_exe: dir.join("usart-status.exe"),
        data_dir: dir.clone(),
        root: dir,
    }
}

fn find_repo_root_from_exe_or_cwd(exe: Option<&Path>) -> Option<PathBuf> {
    if let Some(exe) = exe {
        if let Some(root) = find_repo_root(exe) {
            return Some(root);
        }
    }
    if let Ok(cwd) = std::env::current_dir() {
        return find_repo_root(&cwd);
    }
    None
}

fn find_repo_root(start: &Path) -> Option<PathBuf> {
    start
        .ancestors()
        .find(|p| p.join("gpu/MacStatus/pic/1.jpg").exists())
        .map(|p| p.to_path_buf())
}

fn resolve_pic_dir(root: &Path, data_dir: &Path) -> PathBuf {
    let candidates = [
        root.join("gpu/MacStatus/pic"),
        data_dir.join("pic"),
        data_dir.join("gpu/MacStatus/pic"),
    ];
    candidates
        .into_iter()
        .find(|p| p.exists())
        .unwrap_or_else(|| root.join("gpu/MacStatus/pic"))
}
