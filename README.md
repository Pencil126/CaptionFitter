<p align="center">
    <img src="App/AppIcon.icon/Assets/CaptionFitter.png" width="128" alt="CaptionFitter app icon">
</p>

<h1 align="center">CaptionFitter</h1>

<div align="center">

**English** | [繁體中文](README.zh-TW.md)

</div>

A macOS app that aligns a transcript to the voice in a video and turns it into subtitles. It works for both spoken-word videos and songs. Everything is processed on your Mac; your video is never uploaded.

## Features

- **Projects**: work in progress is saved automatically, so you can continue at any time; tag projects to keep track of them, and move the ones you no longer need to the Trash, where they are deleted after 7 days
- **Transcript sources**: paste a transcript, transcribe automatically (the model listens when you have no transcript), or search for lyrics (LRCLIB)
- **Selectable language** to improve recognition accuracy
- **Preview and subtitle editor**: edit text, adjust timing, split and merge lines, shift everything at once, with undo support
- **Secondary subtitles and translation**: give each line a translation and edit it line by line; translate on your Mac, or paste a translation from another AI
- **Export**: an SRT subtitle file, a new video with the subtitles burned in, or both
- **Model management**: download and delete on-device speech models, and choose which one to use
- **English and Traditional Chinese interface**: follows your Mac's language; any other language shows English. To pick one for this app only, go to System Settings › General › Language & Region › Applications

## Keyboard shortcuts

| Key | Action |
|---|---|
| ⌘N | New project |
| ⌘O | Open a video or audio file |
| ⌘S | Save (projects are also saved automatically) |
| Space | Play / pause |
| ⇧← / ⇧→ | Skip backward / forward (5 seconds by default; adjustable from 1 to 15 seconds in Settings) |
| ← / → | Previous frame / next frame |
| ⌘E | Export |
| ⌘, | Settings |

In the list of projects, Return opens the selected project and ⌫ moves the selected ones to the Trash.

While you are typing subtitle text, the arrow keys move the cursor and select text instead of moving the playhead.

## Requirements

- macOS 26 or later, Apple Silicon
- Xcode 26 or later

## Building

Open `CaptionFitter.xcodeproj` in Xcode and run it, or:

```bash
xcodebuild -project CaptionFitter.xcodeproj -scheme CaptionFitter -configuration Debug -derivedDataPath .build/xcode build
```

Before first use, open Settings (⌘,) and download a speech model.

## Code structure

- `App/`: the SwiftUI interface
- `Packages/CaptionFitterCore/`: the core logic (alignment, transcript line breaking, lyrics search, translation, saving projects, model management, SRT, burn-in export). Its only third-party dependency is [WhisperKit](https://github.com/argmaxinc/WhisperKit)

## Testing

```bash
cd Packages/CaptionFitterCore && swift test
```

The core package includes a command-line tool for testing without opening the app:

```bash
cd Packages/CaptionFitterCore && swift run captionfitter-cli
```

## Projects

The app opens with your list of projects. Drag a video or audio file into the window to create one. The transcript, settings, subtitles, translation and subtitle style are saved automatically. Click Projects at the top left to go back to the list, and double-click a project to continue with it.

- **Tags**: Aligning, Reviewing, Translating, Ready to Export and Exported are built in. You can rename, recolor, delete and add tags, and filter the list by them. Exported is added automatically after a successful export; all other tags are up to you.
- **Video file**: by default, a project only remembers where its video is, and usually still finds it after it was moved or renamed. Without it you can still edit the subtitles and export an SRT file, or click Locate File… to choose it again. With Keep a Copy of the Video turned on, the project plays and exports even without the original.
- **Deleting**: projects go to a Trash inside the app first, and can be put back for 7 days. Original videos are never deleted.
- **Used space**: the list shows the size of each project. Projects without a copy of their video are small, so deleting them frees little space. A copy on the same disk as the original shares its space, so deleting that project frees little as long as the original is there.

Projects are stored only on this Mac.

## Secondary subtitles and translation

Click Secondary Subtitles above the subtitle list to give every line a second text, shown together with the main subtitle. You can type and edit it right in the list.

Translate… translates all subtitles at once, in one of two ways:

- **On This Mac**: Apple Intelligence, which is part of macOS, translates on your Mac, and nothing is uploaded. The result is a first draft, so check every line. Turn on Apple Intelligence in System Settings first.
- **Paste a Translation**: paste the prompt the app prepares into ChatGPT, Claude, Gemini or another AI, then paste its answer back. This is usually more accurate and more natural than translating on your Mac. You can also paste a translation you already have, such as text with the original and the translation side by side, or the contents of an SRT file.

With Paste a Translation, the app never sends your subtitles to any service itself, but what you paste there is processed by that service.

## Export

After aligning and reviewing the subtitles, click Export (⌘E) in the toolbar and choose an SRT subtitle file, a video with subtitles, or both. When there are secondary subtitles, you can export both subtitles or just one of them. Lines marked as not found in the audio (red dot) and lines with no text are not exported.

### SRT subtitle file

A plain-text subtitle file in UTF-8. The video itself is not modified, and most players and video platforms can read the file.

Each subtitle consists of a sequence number, start and end times (`hours:minutes:seconds,milliseconds`), and the text, with a blank line between subtitles:

```
1
00:00:11,700 --> 00:00:14,250
First subtitle line

2
00:00:14,250 --> 00:00:17,800
Second subtitle line
```

With both main and secondary subtitles, each subtitle has two rows of text. Such a file can also take a translation to another project: after aligning the same transcript there, paste its contents under Paste a Translation.

### Video with burned-in subtitles

The subtitles are drawn directly onto the picture and saved as a new video file. The default file name is `<original name>-subtitled.mp4` (`<original name>-字幕.mp4` in the Chinese interface); a `.mov` original, or a ProRes one, is saved as `.mov`.

The video keeps the original's format wherever macOS can write it: the same codec (H.264, HEVC or ProRes), bit depth, HDR (HLG, HDR10, Dolby Vision) and color, at a data rate slightly above the original's. The audio is copied without re-encoding. A codec macOS can't write (such as AV1 or MPEG-2) is exported as HEVC when the video is 10-bit or HDR, and as H.264 otherwise.

When exporting, you can choose the quality (original, 1080p, 720p, 480p) and frame rate (original, 60, 30 fps). Only options lower than the original video are listed; export never upscales the picture or interpolates frames. An HDR video can also be converted to SDR.

The subtitle font, size, text and outline colors, shadow, and vertical position can be set under Subtitle Style. Secondary subtitles have a style of their own and go above or below the main ones. What the preview shows is what gets exported. Burned-in subtitles cannot be turned off or edited afterward; to change them, go back to the app and export again. This option is not available for audio-only files.
