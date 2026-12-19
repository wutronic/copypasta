# CopyPasta

A small macOS menu bar app that does three things:

- **Clipboard history** – keeps your last 3 copies, in memory only.
- **Snippets** – text you paste often, each with its own global shortcut.
- **Voice to text** – hold a key, talk, release. Your words are typed where the cursor is. Runs fully on your Mac with the Canary 180M Flash speech model.

<img src="docs/screenshot.png" alt="CopyPasta shows recent copies, saved snippets, keyboard shortcuts, and voice controls." width="376">

No account, no telemetry. The app only connects to the internet for the speech model download you start from the popover.

[Get CopyPasta release notes by email](https://premiumshit.com/#updates) for new features and fixes.

## Requirements

- macOS 14 (Sonoma) or newer
- Apple Silicon Mac (Intel should work but is untested)
- Apple's command line tools: `xcode-select --install`
- About 600 MB free disk space during install

## Install

```bash
git clone https://github.com/wutronic/copypasta.git
```

```bash
cd copypasta
```

```bash
./install.sh
```

`install.sh` takes about 2 minutes. It:

1. Downloads the speech runtime (9 MB) from the official [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) releases and checks it against a pinned SHA-256 checksum.
2. Builds the app from the source in this repo.
3. Copies `CopyPasta.app` to `/Applications` and launches it.

Want to build without installing? Run `./install.sh --build-only`. The app lands in `dist/`.

## First run

1. Click the **clipboard icon** in the menu bar.
2. The popover shows a **Permissions** card until everything is allowed. Click **Open Settings** next to Accessibility and switch on **CopyPasta** (use **+** to add `/Applications/CopyPasta.app` if it is not listed). This lets the app paste for you and find your text cursor.
3. Click **Allow** next to Microphone. macOS shows its own one-time confirmation; no other dialogs appear. The card disappears once both are on.
4. Under **Voice to text**, click **Download 154 MB**. A progress bar shows inline; it takes under a minute on a fast connection. The model comes from the official sherpa-onnx release and is checked against a pinned SHA-256 checksum before it is unpacked. When it says **Ready**, voice works.
5. Turn on **Launch at login** if you want it always running.

## Use

| What | How |
| --- | --- |
| Re-copy a recent item | With CopyPasta open, click the item or press **⌘1**, **⌘2**, or **⌘3** by default. |
| Use history with the panel closed | Under **Recent copies → In other apps**, choose **Copy** to use ⌘V later, **Paste** to insert the text immediately, or **Off** to keep shortcuts inside the panel. Occupied rows take over those keys across apps, including browser tab shortcuts. |
| Customize history shortcuts | Click **Shortcuts** beside **Recent copies** to change a key, clear it with **×**, or choose **Reset to Defaults**. |
| Add a snippet | **+** → type the text → **Record** a shortcut → **Save** |
| Browse snippets | After six snippets, use the arrows next to **Snippets** to change pages. Shortcuts work on every page. |
| Paste a snippet | Press its shortcut in any app |
| Dictate | Hold **⌥ Space**, talk, release |
| Change the talk key | Click the shortcut next to **Hold to talk** and press new keys (or tap Right Control) |
| Change language | Picker next to the talk shortcut: English, Spanish, German, French |
| Get release notes | Click **Email updates** in the footer, sign up in your browser and confirm by email |

Notes:

- Snippet shortcuts need at least one of ⌘ ⌥ ⌃, or an F-key.
- After a snippet or dictation is pasted, your previous clipboard is put back.
- The model outputs the language you pick. If you speak German with the picker on English, you get an English translation.
- Long dictation works. Recordings are split at pauses behind the scenes. A single hold stops on its own after 5 minutes.

## Privacy and security

**What is stored, and where**

| Data | Where | On disk? |
| --- | --- | --- |
| Clipboard history (last 3) | App memory | No. Gone when you quit. |
| Voice recordings | App memory | No. Dropped right after transcription. |
| Snippets | `~/Library/Application Support/CopyPasta/snippets.json` | Yes, plain text, readable only by your user (`0600`) |
| Talk shortcut, language, history shortcuts and mode | macOS preferences (`local.copypasta`) | Yes |

**What the app does to protect you**

- Skips anything a password manager marks as concealed or temporary (the [nspasteboard.org](http://nspasteboard.org) convention, used by 1Password and others).
- Marks its own auto-paste clipboard writes as temporary, so other clipboard managers do not record your snippets or dictation.
- Connects to the network only when you click **Download** for the speech model (GitHub, pinned release, SHA-256 checked). Speech recognition runs locally.
- **Email updates** opens an optional signup page in your browser. Kit handles the email address you enter there. CopyPasta sends no clipboard content, snippets or audio to the page.
- Only listens while you hold the talk key.

**What you should know**

- Snippets are saved as plain text. Do not store passwords in them.
- Apps that copy secrets without marking them (a terminal, a text editor) will show up in the 3-item history until pushed out or cleared. Click the trash icon beside **Recent copies** or quit the app to wipe it.
- CopyPasta uses Accessibility to send ⌘V and find the text cursor. If you choose Right Control as your talk key, CopyPasta also uses Accessibility to detect when you press and release that key in other apps.
- The build is signed locally. If you have exactly one "Apple Development" certificate it is used, otherwise the app is ad-hoc signed. With ad-hoc signing, macOS forgets the Accessibility permission each time you rebuild (see Troubleshooting).

## Troubleshooting

**The popover says it needs Accessibility, but the toggle is already on.**
The toggle belongs to an older build. In System Settings → Accessibility, select CopyPasta, click **−**, then **+** and add `/Applications/CopyPasta.app` again.

**Holding the talk key just beeps.**
The model is still loading (wait 2 seconds after launch) or not downloaded. The popover shows the state next to **Voice to text**, with a **Download** button if the model is missing or damaged.

**The model download fails.**
The error shows in red under **Voice to text**; click **Try again**. A checksum error means the file was changed in transit and was thrown away. You can also download from Terminal: `/Applications/CopyPasta.app/Contents/MacOS/CopyPasta --download-model`.

**Nothing is typed after I talk.**
Check Accessibility (above). Without it the text is only placed on your clipboard. Also check the Permissions card in the popover.

**A shortcut does nothing.**
For history, check that the row has text. With the panel closed, **In other apps** must be set to **Copy** or **Paste**. **Copy** changes the clipboard, so press ⌘V to see the result. **Paste** needs Accessibility. If another app or macOS already owns that key combination, pick a different one.

**The waveform shows at the mouse, not the text cursor.**
Some apps (many Electron and browser apps) do not report the cursor position. The overlay falls back to the field edge, then to the mouse.

**`./install.sh` says "Checksum mismatch".**
The download was corrupted or changed. Nothing was installed. Run it again; if it keeps failing, open an issue rather than bypassing the check.

## Update

```bash
git pull && ./install.sh
```

## Uninstall

Quit CopyPasta from its popover, then:

```bash
rm -rf /Applications/CopyPasta.app
```

```bash
rm -rf ~/Library/Application\ Support/CopyPasta
```

```bash
defaults delete local.copypasta
```

```bash
tccutil reset All local.copypasta
```

The second command deletes your snippets and the speech model.

## How it is built

- Swift + SwiftUI, one Swift package, no third-party Swift dependencies.
- Global shortcuts use Carbon hot keys (no extra permission).
- Speech: [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) C API running NVIDIA Canary 180M Flash (int8).

| File | What it does |
| --- | --- |
| `Sources/CopyPasta/Store.swift` | Clipboard history, snippets, shortcuts, paste |
| `Sources/CopyPasta/Voice.swift` | Recording, hold-to-talk, waveform overlay |
| `Sources/CopyPasta/Transcriber.swift` | Speech model wrapper |
| `Sources/CopyPasta/ModelDownload.swift` | In-app model download, checksum check, unpack |
| `Sources/CopyPasta/App.swift`, `Settings.swift` | Menu bar popover UI |
| `Sources/CopyPasta/PanelStyle.swift` | Shared controls, colors and motion |
| `scripts/fetch-deps.sh` | Pinned, checksum-verified runtime download |
| `build.sh` | Builds and signs `dist/CopyPasta.app` |

Self-test the speech model with any audio file:

```bash
dist/CopyPasta.app/Contents/MacOS/CopyPasta --transcribe some-audio.wav
```

Regenerate the README screenshot (sample data only, your snippets are not read):

```bash
dist/CopyPasta.app/Contents/MacOS/CopyPasta --screenshot docs/screenshot.png
```

## License

MIT for the code in this repo. See [LICENSE](LICENSE). Third-party components have their own licenses, listed in [NOTICE.md](NOTICE.md).
