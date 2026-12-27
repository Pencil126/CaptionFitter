# AGENTS.md

給在這個 repo 工作的 AI 開發助理。使用說明請看 [README.md](README.md)；這份文件只寫 README 沒有、但動手前需要知道的事。

## 專案是什麼

CaptionFitter 是原生 Swift／SwiftUI 的 macOS App：把使用者提供的逐字稿（講稿、歌詞等既有的文字）對齊到影片的人聲，產生字幕，輸出 SRT 或把字幕嵌入影片。一般人聲影片與歌曲都要能用，全部在本機處理。

## 不能違反的決定

這些是專案擁有者明確決定過的，不要自行更改：

- **原生 Swift**。App 不引入 Python、Electron 或網頁介面。`website/` 的介紹網站是唯一例外，只用來發佈到 Cloudflare Workers，不進入 App。
- **App 的第三方依賴只有 WhisperKit（語音辨識）與 Sparkle（自動更新）**。網站的 npm 套件列在 `website/package.json`。兩邊新增依賴前都要先徵求同意。
- **不用 XcodeGen、Tuist 等專案產生工具**，直接維護 `CaptionFitter.xcodeproj`。
- **介面用詞是「逐字稿」與「字幕」**，不要寫「文稿」。「歌詞」只出現在「搜尋歌詞」這個來源選項，其他地方不強調歌曲。
- **介面有英文與繁體中文，跟隨系統語言**。英文是原文（開發語言），繁體中文是翻譯；系統語言兩者都不是時顯示英文。不加 App 內的語言選單，使用者可在系統設定中為單一 App 指定語言。
- **使用者提供的逐字稿與貼上的翻譯不做簡轉繁**，照原樣使用。自動辨識出來的文字則在語系為繁體中文時轉成繁體。
- **專案（儲存的工作）的規則**：影片預設只記住位置，副本由使用者對個別專案勾選；App 只在輸出成功後自動加上「已輸出」，不自動移除任何標籤；刪除先進 App 裡的垃圾桶，7 天後才真的刪除；專案開著時開啟另一支影片，每次都詢問；原始影片永遠不刪除。
- **專案相關的按鈕與選單不加刪節號**：「立即刪除」「清空垃圾桶」「重新命名」「編輯標籤」。垃圾桶按鈕不顯示數量。
- **Repo 是公開的**。不要提交影音檔、字幕檔、歌詞、模型檔，也不要把個人路徑、帳號或金鑰寫進程式或文件。`.gitignore` 已排除常見的副檔名。

## 協作方式

- 一律用**繁體中文（台灣）**回覆。
- 需求不只一種做法時，**先列方案並等確認，再實作**。
- **只在被要求時提交**。提交前先把訊息給對方看過；對方只修改訊息而沒說要提交時，不算確認。
- 提交訊息用繁體中文，第一行加類型前綴，例如 `Feature: …`、`Chore: …`。內文只寫改了什麼，不寫驗證事項；驗證結果在回報中說明。
- 回報結果要誠實：沒重現的問題就說沒重現，沒驗證的介面就說沒驗證。

## 結構

```
App/                        SwiftUI 介面（Xcode 的資料夾同步群組）
  Models/                   AppDelegate（結束 App 前儲存）、AppModel（主視窗狀態與開著的專案）、ProjectLibrary（專案清單、標籤）、MediaAccess（影片的存取權與書籤）、ModelManager、Updater、FontCatalog、AlignmentLog、CoreMessages
  Views/                    ProjectsView（專案清單）、EditorView（編輯畫面）、TagViews、各面板、設定、輸出與翻譯視窗、字型清單、播放快捷鍵
  Localizable.xcstrings     字串目錄：英文原文與繁體中文翻譯
Packages/CaptionFitterCore/ 核心邏輯的 Swift Package，不依賴介面
  Sources/CaptionFitterCore/
  Sources/captionfitter-cli/ 命令列工具，用來不開 App 測試核心
  Tests/CaptionFitterCoreTests/ CoreTests、ProjectTests（專案的儲存、垃圾桶、標籤、影片副本）、TranslationTests（提示詞與配對）、OnDeviceTranslatorTests（用假的模型）
Config/Info.plist           Sparkle 的設定（更新來源、公鑰、預設偏好），與自動產生的 Info.plist 合併
CaptionFitter.xcodeproj
website/                    介紹網站（Nuxt + Tailwind CSS），部署到 Cloudflare Workers
  app/                      頁面、版面、元件（GlassButton 是所有按鈕共用的元件）
  content/<語系>/docs/      說明文件（Markdown），en 與 zh-TW 各一份
  i18n/locales/             網站介面字串
```

- `App/` 是資料夾同步群組：**新增或刪除檔案不需要改專案檔**，放進資料夾就會被編譯。
- 專案檔最初是手寫的。改 `project.pbxproj` 前請對方先在 Xcode 關閉專案，否則修改可能被蓋掉。
- 邏輯盡量放在核心套件並寫測試；`App/` 只放介面與狀態。

### 核心套件的重點檔案

| 檔案 | 內容 |
|---|---|
| `ForcedAligner.swift` | 強制對齊：限制解碼器只能依序輸出逐字稿的 token，用注意力時間戳取得每行時間；以 30 秒視窗推進 |
| `CrossCheck.swift` | 交叉檢查：用自由聽寫的結果找出「逐字稿以外的講話」，並判斷每段的起始行 |
| `Aligner.swift` | `WhisperRecognizer`（模型載入、自由聽寫）、`CaptionBuilder`、`Alignment` |
| `SequenceAligner.swift` | 先聽寫再比對文字的舊做法，自動轉錄仍在使用 |
| `SubtitleDocument.swift` | 字幕行模型（主字幕 `text`、副字幕 `secondaryText`，共用時間）、`LineConfidence`、編輯操作 |
| `SubtitleBurner.swift` | `SubtitleStyle`、`SecondarySubtitleStyle`、字幕繪製、影片輸出、`FontFaces` |
| `TranslationPrompt.swift` | `TranslationRequest`：要翻譯的行、給其他 AI 的提示詞、相同句子共用翻譯 |
| `TranslationParser.swift` | 把貼上的翻譯配對到字幕行；分不出來時回傳 `unplaced`，不猜測 |
| `BilingualPage.swift` | 原文與翻譯並列的頁面：把各列分成「幾行原文，接著同樣行數的翻譯」，取最合理的分法 |
| `OnDeviceTranslator.swift` | 用系統內建的模型（`FoundationModels`）翻譯 |
| `ModelStore.swift` | 模型清單、下載、刪除 |
| `Project.swift` | 專案存檔的型別：`ProjectContent`（逐字稿、設定、字幕、樣式）、`ProjectInfo`（名稱、標籤、日期、影片）、`ProjectTag`、`ProjectEntry` 與清單的篩選排序 |
| `ProjectStore.swift` | 唯一讀寫專案資料夾的地方：儲存、鎖、垃圾桶、標籤、影片副本 |
| `ProjectMedia.swift` | 影片檔的辨認（`MediaFile`）、副本（`MediaCopy`）、縮圖、佔用空間（`DiskUsage`） |

`LineConfidence` 的意思：`good` 對上、`partial` 待檢查、`interpolated` 聲音中找不到（沒有時間，不顯示也不輸出）、`transcribed` 自動辨識（不在逐字稿中）、`manual` 使用者改過或標記為已檢查。

## 建置與測試

```bash
cd Packages/CaptionFitterCore && swift test
```

```bash
xcodebuild -project CaptionFitter.xcodeproj -scheme CaptionFitter -configuration Debug -derivedDataPath .build/xcode build
```

改動後兩者都要通過。動到介面文字時，再跑一次翻譯檢查（CI 也會跑）：

```bash
.github/scripts/check-localizations.sh
```

改到 `website/` 時：

```bash
cd website && npm ci && npm run format && npm run check-locales && npm run generate
```

網站的格式由 Prettier（預設值加上 Tailwind 外掛）統一，改動後執行 `npm run format`。

網站由 Cloudflare 的 Workers Builds 在推送到 `main` 時建置並部署，建置設定在 Cloudflare 後台（見 `website/README.md`），Worker 的設定在 `website/wrangler.jsonc`；`test.yml` 會略過 `website/` 的改動。網站的網址寫在 `nuxt.config.ts` 的 `siteUrl`。

### 發版與自動更新

推送 `release-v<版本>` 分支會觸發 `.github/workflows/release.yml`，建置 DMG、用 Sparkle 的 EdDSA 私鑰（GitHub Secret `SPARKLE_PRIVATE_KEY`）簽署，產生只含這一版的 `appcast.xml`，一起附在草稿 release 上。App 讀 `releases/latest/download/appcast.xml`，草稿與 prerelease 不會被讀到，所以發佈 release 的那一刻才推送更新，不需要另外的伺服器。

- 發版前在分支中修改專案檔的 `MARKETING_VERSION`（要與分支名稱相同）與 `CURRENT_PROJECT_VERSION`（必須比已發佈的版本大，Sparkle 用它判斷新舊）。兩者不符時 workflow 會失敗。
- 目前是 ad-hoc 簽署。之後加入 Developer ID 簽署與公證時，要放在產生 DMG 之前，DMG 也要公證完再做 EdDSA 簽署；**EdDSA 金鑰不能更換**，否則已安裝的版本會拒絕更新。

專案擁有者通常從 Xcode 執行 App，所以你建置成功不代表對方看到的是新版，要請對方重新執行。

### 命令列工具

```bash
cd Packages/CaptionFitterCore && swift run -c release captionfitter-cli
```

不帶參數會印出用法。`translate` 可以不開 App 測試翻譯：預設用本機翻譯，`--print-prompt` 印出給其他 AI 的提示詞，`--answer <檔案>` 讀入它的回覆。常用的環境變數：

- `CAPTIONFITTER_MODELS`：模型資料夾。App 在沙盒中，模型存在它自己的容器 `~/Library/Containers/<bundle id>/Data/Library/Application Support/CaptionFitter/Models`，要讓命令列使用同一份模型就指到這裡。
- `CAPTIONFITTER_DEBUG=1`：印出自由聽寫的每一句、信心值與偵測到的區段。

對齊相關的改動請用真實影片透過命令列驗證，並且**多跑幾次**（原因見下一節）。測試用的影音與逐字稿放在 repo 之外。

## 動手前要知道的坑

- **模型輸出每次執行都不同**。即使設定完全相同，不同程序的自由聽寫結果也會有差異；同一個程序內重複執行則相同。任何依賴聽寫結果的判斷都要跑多次看成功率，不能跑一次就下結論。命令列的 `--repeat` 可在同一程序內重複對齊。
- **`CrossCheck` 的門檻是依單一支現場演唱影片調出來的**，偵測偶爾會漏抓或邊界偏移。調整門檻前先收集多次執行的紀錄再離線評估，不要憑感覺改數字。
- **自由聽寫不重試（`retries: 0`）是刻意的**。重試會用隨機取樣，使唱歌的誤聽也得到高信心值，造成誤判。
- **已知未解的問題**：專案擁有者回報「開啟 App 後第一次對齊常偵測不到講話」，目前無法重現。App 會把每次對齊寫成診斷紀錄，放在容器的 `Library/Logs/CaptionFitter/`（只留最近 30 筆，檔名結尾是專案的 id；專案永久刪除時，它的紀錄也一起刪除。內含逐字稿，只在本機讀取）。對方回報失效時先讀這些紀錄。
- **本機翻譯一次只請模型翻一行，不要改成一次輸出整份編號清單**。清單會把同一句話的幾行併在一起，之後的翻譯全部錯位。先用英文重述整段、再逐行翻譯，也是比較過幾種做法後的選擇，日文的差別最明顯。改提示詞時用命令列跑多種語言，歌曲與講話都要測，逐行看結果；自動測試用的是假的模型，通過不代表翻得好。
- **本機翻譯要用 `.permissiveContentTransformations`**。預設的防護機制會拒絕翻譯無害但悲傷或激烈的句子。
- **本機翻譯只在 macOS 27.3 上測過**。macOS 26 的模型不同，可處理的長度只有一半（4,096 個 token），錯誤型別也不同，`translationError(for:)` 兩種都要處理。
- **App 不連線到翻譯服務**。翻譯只有系統內建的模型，以及由使用者自己複製貼上兩種方式，README 與網站的隱私說明以此為前提。
- **新版 App 一定要讀得回舊的專案**。每個檔案都有 `formatVersion`；`ProjectContent` 等型別的新欄位要在解碼時給預設值，舊專案才讀得回來。只有舊版 App 讀了會弄壞資料時才提高版本號，較新版本的專案只列出、不開啟也不覆寫。
- **自動儲存靠觀察 `AppModel` 的 `content` 與 `info`**。要存進專案的新狀態必須加進 `content` 的讀與寫；播放時一直變動的值（例如 `currentTime`）不能放進去，否則播放時會不停存檔。
- **切換專案後，前一個專案的非同步結果不能生效**。`await` 之後要確認工作沒被取消，或 `projectID` 沒變，再改狀態。要離開時才送出的欄位（例如時間）用 `startTyping(in:finish:)` 登記，儲存前才不會漏掉。
- **影片副本可能是唯一的一份**。會刪除副本的新操作，要先用 `MediaAccess.original(of:)` 確認原始檔還在，不在就詢問；先存好專案，才刪舊副本。
- **同時只有一個 CaptionFitter 能使用專案資料夾**（`ProjectStore` 的 `flock`）。從 Xcode 執行前要先結束已安裝的版本。
- **換掉整份字幕時要帶過副字幕**。重新對齊會產生新的行，`carryOverSecondaryText(from:)` 依文字找回原本的副字幕；新增會取代 `document` 的功能時沿用這個做法。
- **介面無法自動驗證**。能編譯不等於畫面正確；排版、快捷鍵、浮動面板的行為都要請對方實際操作確認，並在回報中寫明沒驗證過。
- **播放快捷鍵不是選單快捷鍵**。方向鍵由 `PlaybackKeys` 攔截，編輯文字時必須放行，否則游標移動與選取會壞掉。新增不帶修飾鍵的快捷鍵時沿用這個做法。
- **`SubtitleStyle` 與 `SecondarySubtitleStyle` 會存進專案與使用者設定**（使用者設定是新專案的預設值）。新增欄位要在自訂的解碼中給預設值，否則舊設定與舊專案會讀不回來；改預設值不會影響已存在的設定。
- **預覽與輸出共用 `SubtitleRenderer`**，尺寸都是影片高度的比例。改字幕外觀時兩邊會一起變，這是刻意的。
- **影片輸出不放大也不補格**。輸出選項只列出低於原始影片的畫質與幀率。
- **App 在沙盒中**，只能讀寫使用者透過對話框或拖放選取的檔案；下次打開時靠專案裡的安全範圍書籤取回讀取權，書籤要在選取或拖放的當下建立。一次輸出多個檔案時每個都要各自詢問位置。
- **Sparkle 在沙盒中靠安裝服務更新 App**，需要 `Config/Info.plist` 的 `SUEnableInstallerLauncherService` 與 entitlements 中的兩個 mach-lookup 例外，不要移除。`Config/Info.plist` 不能搬進 `App/`：同步群組會把它當成資源複製，造成建置錯誤。
- **EdDSA 私鑰遺失就無法再推送更新**，已安裝的使用者只能手動重新下載。私鑰在專案擁有者的鑰匙圈與 GitHub Secret 中，要另外備份。

## 程式風格

- 程式碼、註解與介面原文都用英文；繁體中文寫在 `App/Localizable.xcstrings`。
- 註解寫「為什麼」，不要複述程式在做什麼。
- 核心套件的公開 API 變動時，同步更新命令列工具與 App 的呼叫處。

## 介面文字與翻譯

介面文字用 Xcode 的字串目錄（`App/Localizable.xcstrings`）。程式裡寫英文，Xcode 依英文找出對應的翻譯，所以**英文就是 key**。

### 寫法

| 情況 | 寫法 |
|---|---|
| SwiftUI 直接寫字面值（`Text`、`Button`、`Label`、`.help`、`.alert`…） | 直接寫英文，會自動翻譯 |
| 自訂元件或函式要收介面文字 | 參數用 `LocalizedStringKey`；用 `String` 不會被翻譯 |
| 先存成 `String` 再顯示（錯誤訊息、進度文字、存檔對話框標題） | `String(localized: "…")` |
| enum 的顯示名稱、復原動作名稱（`AppModel.edit(_:)`） | `LocalizedStringResource` |
| 三元運算選兩段文字 | 第一個分支寫成 `LocalizedStringKey("…")`，否則可能被當成 `String` 而不翻譯 |
| 不需翻譯的文字（時間、數字、快捷鍵符號） | `Text(verbatim:)` |

- 一句話寫成一個完整字串，用插值放數字，不要把片段串接起來，譯者才看得到整句。
- 會是 1 的數量（行數、秒數）要在目錄中設定英文的單複數（one／other）。
- 字意不明時加 `comment:`，例如同一個英文字可能是名詞也可能是按鈕。
- 全形標點（「」（）／）只出現在中文翻譯；英文原文用半形。
- **核心套件不寫介面句子**。要讓使用者看到的訊息，在核心回傳 enum（例如 `AlignmentReport.Warning`）或錯誤 case，由 `App/Models/CoreMessages.swift` 組成句子。核心錯誤的 `errorDescription` 是給命令列看的英文。
- 語言名稱（日本語、한국어…）用各語言自己的寫法，不翻譯。

### 新增或修改文字

1. **新增**：程式寫英文 → 在 Xcode 建置一次，Xcode 會把新字串加進字串目錄（標示 NEW）→ 在目錄中填繁體中文。用命令列建置**不會**更新目錄檔，這時要直接編輯 `.xcstrings`。
2. **只改中文**：只改字串目錄。
3. **改英文**：英文是 key，改了就是新字串。把中文搬到新 key，刪掉 Xcode 標示為 STALE 的舊項目。
4. 提交前跑 `.github/scripts/check-localizations.sh`，有缺少翻譯的字串會列出來並失敗。
5. 用 Xcode 的 Edit Scheme › Run › Options › App Language 切換 English／繁體中文檢查畫面；選「Double-Length Pseudolanguage」可找出文字被截斷的地方（英文通常比中文長）。

### 網站的文字

網站不用 `.xcstrings`：介面字串在 `website/i18n/locales/en.json` 與 `zh-TW.json`，說明文件在 `website/content/en/docs/` 與 `website/content/zh-TW/docs/`，兩種語言的 key、檔案與 `order` 要一一對應（`npm run check-locales` 會檢查）。用詞同樣依照下表；說明文件中的按鈕與選單名稱要跟 App 實際的文字一致。

### 用詞對照

沿用英文 README 的用詞：

| 中文 | 英文 |
|---|---|
| 逐字稿 | transcript |
| 字幕 | subtitles |
| 主字幕／副字幕 | main subtitles／secondary subtitles |
| 翻譯 | translate（動作）、translation（內容） |
| 本機翻譯 | on this Mac |
| 貼上翻譯 | paste a translation |
| 提示詞 | prompt |
| 對齊 | align |
| 語音模型 | speech model |
| 自動轉錄 | transcribe automatically |
| 搜尋歌詞 | search lyrics |
| 含字幕的影片 | video with subtitles |
| 待檢查 | needs review |
| 找不到（聲音中沒有這一行） | not found |
| 自動聽寫（不在逐字稿中） | transcribed |
| 逐字稿以外的講話 | speech that isn't in the transcript |
| 專案 | project |
| 標籤 | tag |
| 對齊中／校對中／翻譯中／等待輸出／已輸出 | Aligning／Reviewing／Translating／Ready to Export／Exported |
| 垃圾桶／丟到垃圾桶 | Trash／Move to Trash |
| 還原（從垃圾桶） | Put Back |
| 保留影片副本 | Keep a Copy of the Video |
| 檔案遺失／尋找檔案… | Missing File／Locate File… |

「標籤」只指專案的標籤；設定視窗的分頁寫「分頁」，模型旁的「建議」等寫「標示」。
