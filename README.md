# SocialDownload for iOS App

A minimalist, standalone **SwiftUI** iOS media downloader inspired by BlackHole's single-tap circular interface — with built-in **iOS Share Extension** support and **zero PC or external server dependency**.

---

## Features

- **BlackHole-Style Minimal UI:** Tap the glowing center circle to detect the URL in your clipboard, confirm with a single tap, and save directly to your **iOS Photos** library.
- **iOS Share Extension (`SocialDownloadShare`):** Share any post or video from Instagram, TikTok, X (Twitter), YouTube, Reddit, or Safari and select **SocialDownload** from the iOS Share Sheet to download directly to Photos without opening the main app.
- **100% On-Device Standalone Extraction:** Runs natively on iOS using `URLSession` — no Mac/PC server, local port, or third-party shortcut required.
- **Supported Platforms:**
  - **TikTok** (no watermark HD/SD)
  - **Instagram** (Reels, Posts, Videos, Photos & `/share/` shortlinks)
  - **X / Twitter** (Videos & Photos, including `t.co` links)
  - **YouTube** (Direct MP4 stream via Android Innertube client)
  - **Reddit** (Direct MP4 via post JSON)
  - **General Web Pages** (`og:video`, `<video>`, and direct `.mp4` fallback)
- **Built-in Update Checker:** Tap the top-right refresh icon to check `version.json` on GitHub and receive instant feedback on whether a newer extractor release is available.

---

## Installation (IPA)

Pre-built unsigned `.ipa` artifacts are automatically generated on every push via **GitHub Actions** (`macos-latest` + XcodeGen + `xcodebuild`).

1. Go to the **Actions** tab → open the latest **Build iOS IPA** run.
2. Download the **`SocialDownload-unsigned-ipa`** artifact.
3. Sideload `SocialDownload-unsigned.ipa` onto your iPhone using **Sideloadly**, **AltStore**, or **SideStore**.
4. On iOS, trust your Apple ID profile under **Settings → General → VPN & Device Management**.

### Building Locally on macOS
```bash
brew install xcodegen
cd ios
xcodegen generate
open SocialDownload.xcodeproj
```
Select your Apple ID / Development Team under **Signing & Capabilities** for both `SocialDownload` and `SocialDownloadShare` targets, then run on your device (`⌘R`).

---

## Project Structure

```text
SocialDownload/
├── .github/workflows/
│   └── build-ipa.yml              # Automated unsigned IPA build on macOS
├── ios/
│   ├── project.yml                # XcodeGen project specification
│   ├── SocialDownload/            # Main SwiftUI app (BlackHole UI + Extractors)
│   │   ├── Assets.xcassets/       # 1024x1024 BlackHole AppIcon
│   │   ├── ContentView.swift
│   │   ├── DownloaderService.swift
│   │   ├── PhotoLibrarySaver.swift
│   │   └── SharedConfig.swift
│   └── SocialDownloadShare/       # iOS Share Sheet Extension
│       └── ShareViewController.swift
└── version.json                   # Remote version manifest for in-app update check
```
