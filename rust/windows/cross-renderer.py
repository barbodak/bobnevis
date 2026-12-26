"""Stage GPUI 0.3.0 with runtime D3D shader compilation for non-Windows build hosts."""
from pathlib import Path
import shutil
import sys

source, dest = map(Path, sys.argv[1:])
assert source.name == 'gpui_renderer_d3d11-0.3.0'
shutil.copytree(source, dest, dirs_exist_ok=True)
manifest = dest / 'Cargo.toml'
manifest.write_text(manifest.read_text().replace(
    '"Win32_Graphics_Direct3D",',
    '"Win32_Graphics_Direct3D", "Win32_Graphics_Direct3D_Fxc",'))
# Native builds keep GPUI's fxc build script. In this staged copy the original
# HLSL travels inside the binary and D3DCompiler_47 compiles it on first use.
(dest / 'build.rs').write_text('fn main() {}\n')
renderer = dest / 'src/directx_renderer.rs'
code = renderer.read_text()
start = code.index('    macro_rules! compiled_shader')
end = code.index('    pub(crate) fn shader_bytes', start)
renderer.write_text(code[:start] + r'''
    fn compile(name: &str) -> Result<Vec<u8>> {
        use windows::{core::PCSTR, Win32::Graphics::Direct3D::Fxc::D3DCompile};
        let source = include_bytes!("shaders.hlsl");
        let (module, stage) = name.rsplit_once('_').unwrap();
        let kind = if stage == "vs" { "vertex" } else { "fragment" };
        let entry = std::ffi::CString::new(format!("{module}_{kind}"))?;
        let target = std::ffi::CString::new(format!("{stage}_4_1"))?;
        let mut shader = None;
        // The shader comes from the pinned GPUI source, with no external includes.
        unsafe {
            D3DCompile(source.as_ptr().cast(), source.len(), PCSTR::null(), None, None,
                PCSTR(entry.as_ptr().cast()), PCSTR(target.as_ptr().cast()),
                0, 0, &mut shader, None)?;
            let blob = shader.ok_or_else(||anyhow::anyhow!("No shader for {name}"))?;
            Ok(std::slice::from_raw_parts(blob.GetBufferPointer().cast::<u8>(), blob.GetBufferSize()).to_vec())
        }
    }

    macro_rules! compiled_shader {
        ($name:literal) => {{
            static BYTES: std::sync::OnceLock<Vec<u8>> = std::sync::OnceLock::new();
            if BYTES.get().is_none() {
                let _ = BYTES.set(compile($name)?);
            }
            BYTES.get().unwrap().as_slice()
        }};
    }

''' + code[end:])
