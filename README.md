# NKNavIOS — 次世代 iOS 台灣三車種導航系統（原生直讀 `MAP` 圖資）

本專案採用 **Swift 6 + SwiftUI (iOS 26 Liquid Glass)** 搭配 **MapLibre Native (Metal Backend)** 與跨平台零拷貝 **C++20 原生圖資與路由引擎 (`NKMapCore`)**，無須電腦預先轉檔即可於 iPhone 本機沙盒直接掛載讀取 `MAP.zip` 解壓後之原始圖資目錄。全專案零付費專屬權限（不依賴 iCloud、CarPlay Maps、WeatherKit 或 Push 權限），100% 相容**免費個人 Apple ID Xcode 直簽**與 **SideStore / AltStore `.ipa` 自簽安裝**。

---

## 快速建置與安裝指南

### 方式 A：於 Mac 使用 Xcode 直接簽名安裝
1. 安裝 XcodeGen（`brew install xcodegen`）。
2. 於專案根目錄執行：
   ```bash
   xcodegen generate --spec project.yml
   open NKNavIOS.xcodeproj
   ```
3. 於 Xcode 選擇 `NKNavIOS` Scheme（若使用免費個人 Apple ID，建議僅編譯 `NKNavIOS` 單一主程式以節省每週 App ID 配額），在 `Signing & Capabilities` 選取您的個人 Team 即可編譯安裝至 iPhone。

### 方式 B：無 Mac 環境（Windows 透過 GitHub Actions 自動產出 SideStore `.ipa`）
1. 將本資料夾推送至您的私人 GitHub 儲存庫。
2. 內建工作流程 `.github/workflows/build-ios-ipa.yml` 會自動在雲端 `macos-15` 執行 `xcodegen` 與 `xcodebuild`，打包產出 `NKNavIOS-SideStore.ipa` Artifact。
3. 在 iPhone 下載該 `.ipa` 並以 **SideStore / AltStore** 安裝即可。

---

## 首次啟動匯入 `MAP.zip` 圖資
- **手機端直接匯入**：將 `MAP.zip` 放入 iPhone「檔案 (Files)」，開啟 App 點擊「從 iPhone『檔案』選擇 `MAP.zip` 匯入」（系統會以串流方式低記憶體解壓，並自動過濾剔除約 380 MB 非預設商業藝人語音檔，僅保留純淨預設語音 `SOUND.GSD` 與測速警示音）。
- **USB 高速直傳**：將電腦解壓後的 `MAP` 資料夾透過 Finder／iTunes 檔案共享直接拖入 `NKNav 導航` 文件目錄，點擊「掛載」即可秒開。

---

## 專案架構總覽

- `Packages/NKMapCore/` — **C++20 零拷貝核心引擎與 Swift 6 C++ Interop 套件**（1.37 秒掛載 151 萬路段／668 萬門牌／89.8 萬 POI／5,832 測速點，支援三車種路權、兩段式左轉、少紅綠燈、重機國道解鎖、測速虛擬門檻內插與 6.3ms 即時 MVT v2.1 3D 向量圖磚編碼）。
- `App/Sources/` — **iOS 26 SwiftUI 主程式（全 7 大子系統）**：
  - `Theme/`：`LiquidGlassTheme`（5 款精選主題＋玻璃折射色／通透度／路線光暈 3D 自由調色盤＋隨車種換色＋進隧道 0.6s 防眩光過渡＋強光高對比）與 `MapStyleGenerator`。
  - `Map/`：`NKMapTileURLProtocol`（零轉檔記憶體圖磚協定）與 `NKMapLibreView`（120Hz ProMotion 3D 建築與動態視角）。
  - `Navigation/`：`SensorFusionActor`（氣壓計高差＋陀螺儀俯仰＋隧道 EKF 慣性推算）、`NavSessionActor`（正式導航＋純巡航電子狗雙模）、`NavigationHUDView`（直橫向自適應、騎士手套大按鈕、智慧浮現『高架 ⇅ 平面』瞬切膠囊、`EntryImg800_480.uib` 實景放大圖彈窗）與 `NavLiveActivity`（靈動島）。
  - `Search/`：`DualSearchSheetView`（內嵌 Google Maps 探索選點 ⇄ 離線門牌／路口／POI 瞬切、多路線比較）與 `GoogleMapsLinkParser`（Google Maps / LINE 分享連結與智慧剪貼簿一鍵直導）。
  - `VoicePackKit/`：40 句標準導航／測速句型一對一提詞錄音室、`-16 LUFS` 自動裁切響度正規化、外部音檔匯入、`SOUND.GSD` 智慧回退、藍牙耳機 `0~500ms` 防吞字前導靜音與 `.nvpack` 打包分享。
  - `TripBlackBox/`：原生 SQLite3 WAL 雙模軌跡與測速桿通過瞬間時速紀錄器、速度漸層軌跡戰報與 `.gpx` 匯出。
  - `LiveServices/`：免金鑰 Open-Meteo 目的地預估抵達時間（ETA）天氣與騎士雨衣提醒、國道 1968 交流道即時 CCTV 串流。
  - `Storage/`：`MapDataManager` 與 `.nkbak` 單檔完整備份還原中心。
