---
title: Secondary subtitles and translation
description: Give each line a second subtitle, such as a translation, and edit it line by line.
order: 4
---

Every line can have a secondary subtitle, such as its translation. It's shown together with the main subtitle and has the same start and end time.

## Show and type secondary subtitles

Click **Secondary Subtitles** above the subtitle list. Each line gets a second field; click it to type. The preview shows the secondary subtitles too. Click the button again to hide them; nothing is deleted.

- When the same words appear several times, edit one of the lines, then Control-click it and choose **Apply Secondary Subtitle to Identical Lines**.
- **Split** and **Merge** take care of the secondary subtitle as well.
- When you align again, lines with the same text keep their secondary subtitle.

## Translate the subtitles

After aligning, click **Translate…** and choose **On This Mac** or **Paste a Translation**. Both use these settings:

- **Translate Into**: the language of the translation. It starts as the language the app is shown in.
- **Background**: optional. The title, who is speaking to whom, or the mood help to get a more accurate translation. When the transcript comes from **Lyrics**, the title and artist are filled in.
- **Only fill in empty lines**: appears once there are secondary subtitles. While it's on (the default), lines that already have one stay as they are.

Lines with the same words get the same translation, and a translation that only repeats the original is left empty. The whole translation is a single step, so you can undo it with ⌘Z.

### On This Mac

Apple Intelligence, which is part of macOS, translates the subtitles. Everything is processed on your Mac, and nothing is uploaded.

After you click **Translate**, progress appears at the bottom of the left panel. Click **Cancel** to stop; the subtitles stay as they were.

The result is a first draft, so check every line. Sentences that only hint at something, or leave out who is doing it, are the most likely to be wrong.

Turn on Apple Intelligence in System Settings first. If it can't be used, the window tells you why, for example because macOS is still preparing the model or the video's language isn't supported. You can use **Paste a Translation** instead.

### Paste a Translation

This way another AI does the translating, which is usually more accurate and more natural than translating on this Mac.

1. Click **Copy Prompt**. The prompt contains instructions, your background, and all the subtitles.
2. Paste it into ChatGPT, Claude, Gemini, or another AI, and wait for the answer.
3. Copy the whole answer and paste it into the box on the left.
4. Check the translation next to each line on the right, then click **Apply**.

CaptionFitter never sends your subtitles to these services itself, but what you paste there is processed by that service.

You can also paste a translation you already have, as:

- Numbered lines
- The original with the translation below each line
- The translation alone, with as many rows as there are subtitles
- The contents of an SRT subtitle file, or text with LRC time tags

When there are no numbers and the number of rows is different, the app doesn't guess. It shows the rows next to the subtitles, so you can add or remove rows until each one is next to its line. The text you paste is used as it is, with no conversion between Traditional and Simplified Chinese.

If an answer is incomplete, apply the lines that matched, click **Translate…** again, leave **Only fill in empty lines** on, and copy the prompt again. It then asks for the remaining lines only.

## Style and export

How secondary subtitles look, and whether they go above or below the main ones, is set under **Subtitle Style**. When you export, you can choose both subtitles or just one of them. See the Subtitle style and Export pages.

Secondary subtitles are saved in the project together with the main ones. To take a translation to another project, export an SRT subtitle file with **Main and secondary**. After aligning the same transcript there, paste the contents of that file under **Paste a Translation**, and every line gets its translation.
