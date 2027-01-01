# Bobnevis for Windows · x64 test build

Extract the entire ZIP into a writable folder and open **Bobnevis.exe**. No installer is needed. Leave the models folder next to both executables. This local build is unsigned. Target a 64-bit Windows 10 or 11 machine with Direct3D 11 graphics.

1. Drop a WAV or MP3 onto the window, or use Ctrl+O. Click a word to play it. Ctrl+E exports Markdown.
2. Use the arrow beside Record (Ctrl+Shift+R) to choose the microphone, all system output, or both. Ctrl+R starts and stops. Windows uses the default Windows audio devices. Use headphones with the combined mode.
3. Dictate using the microphone button. Alt+Shift+D is the default shortcut when available. In Insert mode, focus an empty caret in an editable field and use the shortcut. Edit and RichEdit controls support direct insertion. For supported Edge and Chrome fields Bobnevis copies the result, checks focus and requests Ctrl+V. Release the shortcut keys when you finish. If paste is unavailable, the text is on the clipboard. Password fields, selections and changes of focus prevent automatic paste. Finished dictation text goes to local history by default. Change this in Settings (Ctrl+comma) under Dictation. Turning it off leaves prior history intact.
4. The library and recordings are under `%LOCALAPPDATA%\Bobnevis Rust`. Keep your original audio. This build lacks the Mac app's native text editor, per-app capture, automatic recording cleanup and direct insertion into some custom editors.

Right-click a sheet and choose **Generate AI title** to apply a suggestion. Open the tag picker to see suggestions marked with a sparkle. Click a tag to add it. Suggestions run offline on the CPU.

## If graphics are too old

Open PowerShell in this folder and run the standalone transcription engine with your own audio path.

```powershell
.\Bobnevis-CLI.exe "C:\Recordings\lecture.wav"
```

Use **--json** before the file name for text, language, duration and word times. The CLI prints a transcript without starting the graphical interface or saving history.

Built with GPUI, Telegram Messenger TinyASR (Persian and English), SamModelLab Bina and IBM Plex Sans Arabic and Vazirmatn fonts. See LICENSE, Bina-LICENSE.txt, FONTS-LICENSES.md, Vazirmatn-OFL.txt and models.sha256. This is a preview build.
