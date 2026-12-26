use std::{env, path::PathBuf, process::Command};
fn main() {
    if env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("windows") {
        windows_icon();
        return;
    }
    if env::var("CARGO_CFG_TARGET_OS").as_deref() != Ok("macos") {
        return;
    }
    println!("cargo:rerun-if-changed=src/Mac.swift");
    let out = PathBuf::from(env::var_os("OUT_DIR").unwrap());
    let arch = match env::var("CARGO_CFG_TARGET_ARCH").unwrap().as_str() {
        "aarch64" => "arm64",
        _ => "x86_64",
    };
    let result = Command::new("xcrun")
        .args([
            "swiftc",
            "-target",
            &format!("{arch}-apple-macosx14.0"),
            "-O",
            "-swift-version",
            "5",
            "-parse-as-library",
            "-emit-library",
            "-static",
            "-module-name",
            "NativeAudio",
            "src/Mac.swift",
            "-o",
        ])
        .arg(out.join("libNativeAudio.a"))
        .status()
        .unwrap();
    assert!(result.success(), "macOS audio adapter failed to build");
    let compiler = Command::new("xcrun")
        .args(["--find", "swiftc"])
        .output()
        .unwrap();
    let path = PathBuf::from(String::from_utf8(compiler.stdout).unwrap().trim());
    println!("cargo:rustc-link-search=native={}", out.display());
    println!(
        "cargo:rustc-link-search=native={}",
        path.parent().unwrap().join("../lib/swift/macosx").display()
    );
    println!("cargo:rustc-link-search=native=/usr/lib/swift");
    println!("cargo:rustc-link-lib=static=NativeAudio");
    println!("cargo:rustc-link-arg=-Wl,-rpath,/usr/lib/swift");
}

// Windows accepts PNGs in RT_ICON resources. Keep the original Swift artwork
// byte-for-byte, including the hand-sized 16 and 32 pixel representations.
fn windows_icon() {
    fn resource(out: &mut Vec<u8>, kind: u16, id: u16, bytes: &[u8]) {
        out.extend((bytes.len() as u32).to_le_bytes());
        out.extend(32_u32.to_le_bytes());
        for v in [0xffff, kind, 0xffff, id, 0, 0, 0x1030, 1033, 0, 0, 0, 0] {
            out.extend(v.to_le_bytes());
        }
        out.extend(bytes);
        out.resize(out.len().next_multiple_of(4), 0);
    }
    let dir = PathBuf::from("../../App/Resources/Assets.xcassets/AppIcon.appiconset");
    let mut res = vec![0; 32];
    res[4] = 32;
    res[8..10].fill(0xff);
    res[12..14].fill(0xff);
    let mut group = vec![0, 0, 1, 0, 5, 0];
    for (i, (size, name)) in [
        (16, "16x16"),
        (32, "32x32"),
        (64, "32x32@2x"),
        (128, "128x128"),
        (256, "256x256"),
    ]
    .into_iter()
    .enumerate()
    {
        let path = dir.join(format!("icon_{name}.png"));
        println!("cargo:rerun-if-changed={}", path.display());
        let png = std::fs::read(path).unwrap();
        let id = (i + 1) as u16;
        resource(&mut res, 3, id, &png);
        group.extend([size as u8, size as u8, 0, 0, 1, 0, 32, 0]);
        group.extend((png.len() as u32).to_le_bytes());
        group.extend(id.to_le_bytes());
    }
    resource(&mut res, 14, 1, &group);
    let path = PathBuf::from(env::var_os("OUT_DIR").unwrap()).join("penguin.res");
    std::fs::write(&path, res).unwrap();
    println!("cargo:rustc-link-arg-bin=bobnevis={}", path.display());
}
