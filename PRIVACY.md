# myfi privacy policy

*Effective 22 December 2026. Applies to every version of myfi.*

myfi is a dual-pane file manager for Windows and Linux. This policy
explains what it does with information about you and your files.

## The short version

- **myfi collects nothing.** It has no accounts, no sign-in, no analytics,
  no advertising, no crash reporting and no update check. The author never
  receives, sees or stores any information about you or your files.
- **myfi never connects to the internet.** Everything it does happens on
  your own computer.
- **The few things it remembers stay on your computer**, in its own
  settings folder: your settings, the folders you had open, your bookmarks,
  and logs of the copies and clean-ups you ran.

## What myfi stores, and where

myfi keeps a small settings folder of its own:

- on Windows, `%LOCALAPPDATA%\myfi` (the Microsoft Store version keeps it
  in the private folder Windows gives the app);
- on Linux, `~/.config/myfi`.

It holds:

- **`settings.ini`**: your settings (fonts, zoom, columns, window size and
  similar), the folders open in each pane's tabs, and the 15 folders you
  opened most recently, so that myfi can open where you left off;
- **`bookmarks`**: the folders you have bookmarked;
- **`kinds.ini`** and **`actions.ini`**: file types and custom actions you
  have set up yourself;
- **`copy.log`**: one line for each file a copy or move job handled, with
  the date and time, the result (for example verified, or a mismatch), the
  size, the checksum and the source and destination paths. *Show copy log*
  in the main menu opens it;
- **`empty-folders.log`**: the folders you removed with the empty-folder
  clean-up.

These files can contain the names and locations of your files and
folders. They never leave your computer, and you can read, edit or delete
any of them at any time; myfi starts afresh without them. Undo history
is kept only while myfi is running.

myfi does not copy, upload or index the contents of your files. When it
reads a file's contents, it is because you asked it to: copying and
verifying it, working out its checksum, or searching inside files with
Find.

## What leaves your computer

myfi itself sends nothing anywhere. Some of its features hand a job to
another program on your computer, and that program's own privacy terms
apply to what it does:

- **Opening files** with their default program, *Open with*, *Open in
  Terminal*, and the custom actions and scripts you set up yourself;
- **Archives**: compressing and extracting use 7-Zip, if you have
  installed it. The link to 7-zip.org in myfi only opens that page in your
  web browser;
- **Recycle Bin and Trash**: *Delete* moves files to Windows' Recycle Bin
  or the Linux desktop's Trash, through the system's own service;
- **Clipboard and drag and drop**: files and text you copy or drag go to
  the program you paste or drop them into, as with any other program.

On Linux, the AppImage carries update information that the separate
AppImageUpdate tool can use, if you choose to run it, to download a newer
version from GitHub. myfi never checks for updates itself. Store
installations are updated by the Microsoft Store, under Microsoft's terms.

## Children

myfi is a general-purpose tool. It is not directed at children, and it
collects nothing from anyone, child or adult.

## No warranty

myfi is free software under the MIT License, provided **"as is", without
warranty of any kind**. Its verified copies check every file against its
original, but keep backups of anything important, as with any program that
moves and deletes files.

## Changes to this policy

If a future version of myfi changes what it stores or starts sending
anything over the internet, this policy will be updated before that
version is released, and the date at the top will change.
