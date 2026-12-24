myfi 0.13, an important fix for Rename. Updating is recommended.

- Rename (F2) could rename the wrong file or folder. This could happen when something else changed the folder while the Rename dialog was open, such as a download finishing: myfi read the folder again and lost track of the item you had picked. Rename now always acts on that item. Earlier versions, back to at least 0.5, have this problem.
- Batch Rename could go wrong in the same way, and in testing renamed nothing. It now renames the files you selected.
- Restore, in the Trash on Linux, could stop partway or crash if the Trash changed while myfi was asking what to do about a name already in use. It now carries on through the whole selection.
