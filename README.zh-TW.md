<p align="center">
    <img src="App/AppIcon.icon/Assets/CaptionFitter.png" width="128" alt="CaptionFitter App 圖示">
</p>

<h1 align="center">CaptionFitter</h1>

<div align="center">

[English](README.md) | **繁體中文**

</div>

把逐字稿對齊到影片的人聲，產生字幕的 macOS App。一般人聲影片與歌曲都適用，全部在本機進行處理，不會上傳影片。

## 功能

- **逐字稿來源**：貼上逐字稿、自動轉錄（沒有逐字稿時由模型聽寫）、搜尋歌詞（LRCLIB）
- **語系可選**，提升辨識準確度
- **預覽與字幕編輯器**：修改文字、調整時間、分割／合併、整體平移，支援復原
- **輸出**：SRT 字幕檔、把字幕嵌入影片另存為新影片，或兩者一起輸出
- **模型管理**：下載、刪除本機語音模型，選擇使用的模型
- **英文與繁體中文介面**：跟隨 Mac 的系統語言，其他語言顯示英文。若只想讓這個 App 用某種語言，可在「系統設定 › 一般 › 語言與地區 › App」中指定

## 快捷鍵

| 按鍵 | 動作 |
|---|---|
| 空白鍵 | 播放／暫停 |
| ⇧← ／ ⇧→ | 倒退／快進（預設 5 秒，可在設定中改為 1–15 秒） |
| ← ／ → | 前一格／後一格 |
| ⌘E | 輸出 |
| ⌘, | 設定 |

正在輸入字幕文字時，方向鍵用來移動游標與選取文字，不會移動播放位置。

## 需求

- macOS 26 以上、Apple Silicon
- Xcode 26 以上

## 建置

用 Xcode 開啟 `CaptionFitter.xcodeproj` 後執行，或：

```bash
xcodebuild -project CaptionFitter.xcodeproj -scheme CaptionFitter -configuration Debug -derivedDataPath .build/xcode build
```

第一次使用請先到設定（⌘,）下載一個語音模型。

## 專案結構

- `App/`：SwiftUI 介面
- `Packages/CaptionFitterCore/`：核心邏輯（對齊、逐字稿斷行、歌詞搜尋、模型管理、SRT、燒入輸出），唯一的第三方依賴是 [WhisperKit](https://github.com/argmaxinc/WhisperKit)

## 測試

```bash
cd Packages/CaptionFitterCore && swift test
```

核心套件附一個命令列工具，可不開 App 測試：

```bash
cd Packages/CaptionFitterCore && swift run captionfitter-cli
```

## 輸出

對齊並檢查字幕後，按工具列的「輸出」（⌘E），選擇要輸出 SRT 字幕檔、含字幕的影片，或兩者都要。標示為「在聲音中找不到」的行（紅點）和沒有文字的行不會輸出。

### SRT 字幕檔

純文字的字幕檔，使用 UTF-8 編碼。影片本身不會被修改，多數播放器與影音平台都能讀取。

每一段字幕由序號、起訖時間（`時:分:秒,毫秒`）和文字組成，段落之間空一行：

```
1
00:00:11,700 --> 00:00:14,250
第一行字幕

2
00:00:14,250 --> 00:00:17,800
第二行字幕
```

### 嵌入字幕的影片

把字幕直接畫在畫面上，另存成新的影片檔，預設檔名為「原檔名-字幕.mp4」（英文介面為「原檔名-subtitled.mp4」）；原始影片是 `.mov` 或 ProRes 時存成 `.mov`。

只要 macOS 能輸出，影片就沿用原始影片的格式：相同的編碼（H.264、HEVC 或 ProRes）、位元深度、HDR（HLG、HDR10、Dolby Vision）與色彩，位元率略高於原始影片；音訊直接複製，不重新編碼。macOS 無法輸出的編碼（例如 AV1、MPEG-2），10-bit 或 HDR 的影片輸出成 HEVC，其他輸出成 H.264。

輸出時可以選擇畫質（原始、1080p、720p、480p）與幀率（原始、60、30 格／秒）。只會列出比原始影片低的選項，輸出不會放大畫面，也不會補格。HDR 影片也可以轉成 SDR。

字幕的字型、大小、文字與描邊顏色、陰影、高度可以在「字幕樣式」中設定，預覽畫面顯示的樣子即為輸出結果。嵌入後輸出的字幕無法關閉或再修改，需要調整時請回到 App 重新輸出。只有音訊的檔案不支援使用此選項。
