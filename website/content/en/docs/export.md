---
title: Export
description: Save an SRT subtitle file, a video with subtitles, or both.
order: 6
---

When you have reviewed the subtitles, click **Export** in the toolbar, or choose File › **Export…** (⌘E).

## Choose what to export

Under **Content**, choose:

- **SRT subtitle file**: a plain-text subtitle file in UTF-8. The video itself isn't changed, and most players and video platforms can read it.
- **Video with subtitles**: a new video with the subtitles drawn onto the picture, using your subtitle style.
- **Both**

For an audio file, only an SRT subtitle file can be exported. The same goes for a video that can't be found; see the Projects page.

When there are secondary subtitles, **Subtitles** lets you choose which ones to export, for the SRT file and the video alike:

- **Main and secondary**: each subtitle in the SRT file has two rows of text, in the order set under **Subtitle Style**.
- **Main only**
- **Secondary only**: in a video, the secondary subtitles take the style and position of the main ones.

## Video format and quality

The exported video keeps the original's format wherever macOS can write it: the same codec (H.264, HEVC or ProRes), bit depth, HDR (HLG, HDR10, Dolby Vision) and color, at a data rate slightly above the original's, so re-encoding loses as little as possible. The audio is copied without re-encoding. The **Video** section shows the original's **Format**, for example `HEVC · 10-bit · HLG · 18.2 Mbps`.

A codec macOS can't write, such as AV1 or MPEG-2, is exported as HEVC when the video is 10-bit or HDR, and as H.264 otherwise; a note under the section says so.

The **Video** section also offers:

- **Resolution**: **Original**, 1080p, 720p, or 480p
- **Frame Rate**: **Original**, 60 fps, or 30 fps
- **Dynamic Range** (HDR videos only): **Original** keeps HDR; **SDR** converts it for screens and sites that show HDR badly

Only options lower than the original video are listed. Export never upscales the picture or interpolates frames. The app remembers your choices.

## Save the files

Click **Export…**. A save dialog opens for each file: **Save SRT Subtitle File**, then **Save Video with Subtitles**. The first dialog opens in the original file's folder. The SRT file is named after the original, and the video gets `-subtitled` added to the name. When you export only the secondary subtitles, both get `-secondary` instead. The video is saved as `.mov` when the original is a `.mov` file or ProRes, and as `.mp4` otherwise. If you cancel a dialog, nothing is written. The exported video can't replace the original.

The progress of a video export appears at the bottom of the left panel; click **Cancel** to stop it. When the export finishes, the file is shown in Finder, and the project gets the **Exported** tag.

Subtitles in an exported video are part of the picture and can't be turned off or edited afterward. To change them, edit them in CaptionFitter and export again.

## Lines that are skipped

These lines are left out of both the SRT file and the video:

- Lines marked **Not found** (red dot) that still have no time
- Lines with no text, or without a secondary subtitle when you export only those

To include a not-found line, give it a start and end time in the editor first.
