---
title: Projects
description: Save work in progress, keep track of it with tags, and delete projects you no longer need.
order: 7
---

CaptionFitter saves everything you work on as a project, so you don't have to finish in one go. The app opens with the list of your projects.

## Create a project

Drag a video or audio file into the window, or choose File › **Open Video or Audio…** (⌘O). If you drag several files into the list, each one becomes a project.

If you don't have the video yet, click **+** in the toolbar or choose File › **New Project** (⌘N), and start with the transcript. If you leave a new project without changing anything, no empty project is kept.

If you open a single file that already has a project, the app asks whether to open that project or create another one.

## Save and continue

Projects are saved automatically, including the transcript, settings, subtitles, translation, subtitle style, and playhead position. To save right away, press ⌘S. If a project can't be saved, the top of the window shows the reason and **Try Again**.

Click **Projects** at the top left to go back to the list. To continue where you left off, double-click a project, or select it and press Return.

- While the app is aligning, translating, exporting, or copying a file, cancel the work or wait until it's done before you leave the project. If you quit the app during that time, it asks first.
- After you leave a project, earlier changes can no longer be undone.

Projects are stored only on this Mac. They are never uploaded, and they can't be moved to another Mac directly. To use the subtitles elsewhere, export an SRT subtitle file.

## Find a project

The list shows the length of each video, the number of subtitle lines, the space used, the tags, and when the project was last edited. You can:

- Search by project name or file name.
- Click a tag above the list to see only the projects that have it.
- Use **Sort By** to order the list by **Last Edited**, **Name**, or **Size**.

A project is called what its video or audio file is called. To change the name, Control-click the project and choose **Rename**. If you leave the name empty, it goes back to the file name.

## Tags

Tags help you keep track of where each project stands. **Aligning**, **Reviewing**, **Translating**, **Ready to Export**, and **Exported** are built in, and a project can have several tags.

- In the editor, click **Tags** in the toolbar and choose the tags to add or remove.
- In the list, Control-click one or more selected projects and choose **Tags**.

After a successful export, the app adds **Exported** automatically. All other tags are up to you, and the app never removes a tag by itself.

To add, rename, recolor, or delete tags, choose **Edit Tags** at the bottom of the **Tags** menu. Deleting a tag doesn't delete any projects. **Restore Default Tags** brings back built-in tags you deleted. **Exported** is still added after you rename it, but not after you delete it.

## The video file

By default, a project only remembers where its video is and doesn't make a copy. It usually still finds the video after you move or rename it.

### When the file can't be found

If the file was deleted, or its disk isn't connected, the project shows **Missing File**. You can still edit the subtitles and export an SRT subtitle file, but not play, align, or export the video. Connect the disk and open the project again, or click **Locate File…** and choose the file.

### Use another file

Click **Change…** next to the file name to choose another file. The transcript and the subtitles stay. If you open another file while a project is open, the app asks whether to create a new project or replace the file of this one. If the new file isn't the same as before, check that the subtitles still fit.

### Keep a copy of the video

Turn on **Keep a Copy of the Video** to give the project a video of its own. You can then play, align, and export even when the original was moved or deleted, or its disk isn't connected. For audio files, the option is called **Keep a Copy of the Audio File**.

- If the original is on the same disk as your projects, this is usually done at once, and both share the same space. The copy only takes up space of its own after the original is deleted or changed.
- From another disk, the whole file is copied. Progress appears at the bottom of the left panel; click **Cancel** to stop.

Turning the option off deletes the copy and goes back to the original. If the original can't be found, the copy may be the only one, so the app asks before deleting it.

## Delete projects and free up space

Select projects in the list and press ⌫, or Control-click them and choose **Move to Trash**. This is CaptionFitter's own Trash, not the one in macOS.

Click **Trash** at the top right of the list to see the projects in it and how many days each has left:

- To get a project back, Control-click it and choose **Put Back**. If you double-click it, the app offers to **Put Back and Open** it.
- Projects are deleted automatically after 7 days. Nothing is deleted while the app isn't open; that happens the next time you use it.
- To free up space right away, Control-click a project and choose **Delete Immediately**, or click **Empty Trash**. You can't undo this. The diagnostic records of the project's alignments are deleted too.

Original videos are never deleted. A copy that a project keeps is deleted together with the project. If the original can't be found, the app warns you before the project is moved to the Trash or deleted immediately.

The bottom of the list shows how much space all projects use, including those in the Trash. Projects without a copy of their video are small, so deleting them frees little space. To free up more, sort by **Size** and start with the projects that keep a copy. A copy that shares space with the original or another copy only frees that space when nothing else uses it.
