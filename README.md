# VolumeByApp

**English** · [한국어](README.ko.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md)

Control the volume of **individual apps and browser tabs** from the Mac menu bar. Turn down the music in one tab without touching the lecture playing in the next.

| Per-app volume | Per-tab volume in Chrome, Edge and Safari |
| :---: | :---: |
| <img src="docs/screenshots/en/apps.png" width="370" alt="Chrome at 80%, Music at 35%, QuickTime Player muted and Safari at the default 100%"> | <img src="docs/screenshots/en/tabs.png" width="370" alt="Two Chrome tabs with piano music at 30% and a Swift course at 100%"> |

The screenshots use example apps and tabs. **You only need the browser extension for per-tab controls.**

The app follows your macOS language, and the extension follows your browser language. Both support English, Korean, Simplified Chinese and Japanese, with English as the fallback.

## 1. Build and launch

You need **macOS 14.2 or later** and **Xcode 15.3 or later**. If you just installed Xcode, open it once to complete setup.

Run these commands in Terminal. The build script creates the app and browser extensions on your Mac.

```sh
git clone https://github.com/moohee-lee/VolumeByApp.git
cd VolumeByApp
./build.sh
open dist/VolumeByApp.app
```

Look for **three vertical sliders** in the menu bar at the top right of your screen. Next time, double-click `dist/VolumeByApp.app` in Finder.

## 2. Adjust an app’s volume

1. Play music or a video, then click **VolumeByApp** in the menu bar.
2. Drag the slider under the app’s name. If the app isn’t listed, turn on **All Apps** to see other running apps.
3. The first time you lower an app’s volume, allow **System Audio Recording** if macOS asks. VolumeByApp needs access to the selected app’s audio to adjust it.

| To… | Click… |
| --- | --- |
| Mute or unmute | The **speaker** to the left of the slider |
| Restore one app or tab | The **circular arrow** to the right of its slider |
| Restore every app and tab | **Reset All** at the top right |

**100% means no reduction, not maximum Mac volume.** The app follows your current system volume. Reset All also clears saved levels for apps that aren’t running. It leaves your Mac’s volume and browser connections intact.

## 3. Adjust individual browser tabs

### Install the extension

Click **Connect Browser** at the bottom left of VolumeByApp, then follow the steps for your browser.

**Chrome / Edge**

1. Click **Open Extension Folder** to locate the `Chromium` folder in Finder.
2. Enter `chrome://extensions` in Chrome or `edge://extensions` in Edge.
3. Turn on **Developer mode**, click **Load unpacked**, then select the `Chromium` folder itself. Don’t move or delete the folder after installation.

**Safari**

1. The Safari extension is bundled with the app. In **Safari → Settings → Advanced**, enable **Show features for web developers**.
2. Local builds don’t have an Apple developer signature. In **Settings → Developer**, enable **Allow unsigned extensions**. You may need to do this again after restarting Safari.
3. In **Settings → Extensions**, enable **VolumeByApp**.

### Pair the extension

| In the Mac app | In the browser extension |
| :---: | :---: |
| <img src="docs/screenshots/en/setup.png" width="388" alt="Browser setup panel with Open Extension Folder and Copy Pairing Code buttons"> | <img src="docs/screenshots/en/extension.png" width="320" alt="VolumeByApp popup with the pairing code field and Connect button"> |
| Click **Copy Pairing Code**. | Paste the code and click **Connect**. |

1. Click the **VolumeByApp** extension in your browser toolbar and pair it as shown above. Repeat for each browser you use.
2. Allow access to the sites you want to control. Reload any tabs that were already open.
3. Play audio or video, open VolumeByApp in the Mac menu bar, then expand **Media tabs** under the browser and adjust a slider.

Tab levels are **relative to the browser’s volume**. If Chrome is at 80%, a lecture tab at 100% keeps that 80% level. Lowering the piano tab to 30% affects only the music.

## FAQ

**How do I grant audio access if I denied it earlier?**

Open **System Settings → Privacy & Security → Screen & System Audio Recording**, allow VolumeByApp, then relaunch it.

**Why is a tab missing?**

Check that the extension says **Connected**. An embedded player may need permission for its own site. Per-tab control doesn’t cover games or calls that use only Web Audio, internal browser pages, or tabs in non-browser apps.

**How long do my settings last?**

App levels survive restarts. A tab’s level resets when you close it or the extension disconnects. To remove the pairing, click **Disconnect** in the extension popup.

**Does anything leave my Mac?**

VolumeByApp processes audio locally and never saves recordings. After pairing, the extension sends media tab IDs, titles and playback status to the app on this Mac at `127.0.0.1:47631`. Keep your pairing code private.

<details>
<summary>Audio compatibility and developer tests</summary>

App controls use the first output stream of the default macOS audio device. Apps routed to a different device, protected content and devices without 32-bit floating-point PCM may not work. Tab controls adjust standard HTML `<audio>` and `<video>` elements, so a player’s own volume indicator may change.

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
```

</details>
