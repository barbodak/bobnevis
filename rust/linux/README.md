# Bobnevis for Linux

This x86-64 preview targets Debian 12 and newer systems with a graphical desktop, X11 or Wayland, a working graphics driver and ALSA audio. Use a current Ubuntu 24.04 or Debian 12 installation for testing. The models are bundled.

```sh
chmod +x Bobnevis-x86_64.AppImage
./Bobnevis-x86_64.AppImage
```

If FUSE is unavailable, run `./Bobnevis-x86_64.AppImage --appimage-extract-and-run`. To transcribe a file without the desktop, run `./Bobnevis-x86_64.AppImage --cli /path/to/recording.wav`.

Use Ctrl+O to open a local audio file, Ctrl+R to start or stop recording from the default microphone and Ctrl+E to export. Dictate using the in-app button and paste the result with Ctrl+V. The default Alt+Shift+D shortcut may work under X11. Use the button on Wayland. Typing into other applications, system and per-app recording, and the Mac speaker service are unavailable in this Linux preview.

The library lives in `~/.local/share/bobnevis-rust` by default, or under `$XDG_DATA_HOME/bobnevis-rust` when configured. Keep your original imports. Quit the app before replacing the AppImage with a newer version and mark the new file executable. This preview has no automatic updater.

## Building

Use an x86-64 Debian 12 build host with Rust, Git, curl, Perl's shasum, file, squashfs-tools, pkg-config, ALSA, fontconfig, FreeType, XCB, xkbcommon and Wayland development packages. From rust/ run `./package-linux.sh`. Cross-builds can pass the paths to the desktop and CLI ELF binaries and set SYSROOT to a Debian x86-64 sysroot. The runtime checksum is pinned. Review changes to the upstream continuous build before updating it.
