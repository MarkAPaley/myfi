myfi 0.14, with easier selecting in the panes, more to do in the Find window, and two fixes that prevent lost files.

- A file you click stays highlighted until you select something else, and the mouse wheel scrolls the list without moving the selection. So you can click a file, scroll down and Shift+click to select everything between. Before, a click only drew a thin frame, and the wheel moved it to other files. The wheel no longer moves the selection in the Find window either.
- Shift+Up / Down and Shift+Page Up / Page Down select from the file you started on to the one you reach, and going back shrinks the selection. Like Shift+click, they replace whatever was selected before.
- With several items selected, Touch on the right-click menu says how many it will touch, as Rename does.
- Find: results can be cut, copied, or moved to a folder (F6), and every column can be resized by dragging its border. After a move, or undoing one, the search is repeated if files landed in the folder you searched.
- Extract here (smart) then offers to move an extracted RAR and all its volumes (.r00, .r01 … or .part1.rar …) to the Trash.
- Fixed: when files of the same name were copied or moved together, "Overwrite all" could let one replace another. Both are now kept.
- Fixed: two archives extracted together that held the same top-level name could go to the same place, where the second one's files were skipped and the job still reported success. Each now gets its own place.
- Open in Terminal (F4) on a Pascal source file opens it read-only, on Linux: in Geany when it is installed, otherwise in less.
- On Linux, Properties says when a file's permissions cannot be read, as for a broken link. Before, it showed an owner and permissions that were made up.
- On Linux, when dragging files to another program fails, the status bar says why.
