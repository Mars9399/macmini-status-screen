fn main() {
    if std::env::var("CARGO_CFG_TARGET_OS").ok().as_deref() != Some("windows") {
        return;
    }
    println!("cargo:rerun-if-changed=app.manifest");
    let mut res = winresource::WindowsResource::new();
    res.set_manifest_file("app.manifest");
    // Keep the PE product name aligned with the window title / tray tooltip.
    res.set("ProductName", "MacStatus");
    res.set("FileDescription", "MacStatus Windows host");
    if let Err(err) = res.compile() {
        // Fail the build: without the manifest Windows may bitmap-scale the HWND
        // and the main UI looks low-resolution / blurry on HiDPI displays.
        panic!("failed to embed Windows application manifest: {err}");
    }
}
