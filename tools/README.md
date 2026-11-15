# tools

- `theme-preview.html`: preview and edit a theme in the browser, then export it.
- `build_themes.py`: generate the theme files from the source themes in `reference/`.

## theme-preview.html

A mock VS Code window (title bar, activity bar, Explorer tree, tabs, editor, terminal, status bar)
with a side panel to edit every color.

### Use

1. Open `tools/theme-preview.html` in Edge or Chrome (double-click the file).
2. Click **Load theme files…** and select a variant file and `jpc-nord-syntax.json` together
   (Ctrl+click). You can also drag the files onto the page. Load all three variants to switch
   between them with **Variant**.
3. Edit colors on the **UI colors**, **Syntax**, and **Semantic** tabs. Click a tab or a file in
   the preview to change the sample language.
   To find the key for a part of the preview, click **Inspect** (or hold **Alt**) and hover it.
   A label shows the theme keys that color it. For code, it shows the TextMate scopes and the
   syntax rule that sets the color. Click to pin the label, then click a key to edit it.
4. Click **Export <file>** for each file you changed. Edge and Chrome open a Save dialog, so you
   can save over the file in `themes/` or save under a new name. Other browsers download the file.

A dot (●) marks an edit that is not exported yet. The page asks before you close it with
unexported edits.

### Requirements and limits

- **Internet on load.** Syntax highlighting uses [Shiki](https://shiki.style) 1.22.0 from esm.sh.
  Shiki uses the same TextMate grammars as VS Code, so token colors match closely. Without
  internet, the code shows as plain text and the rest of the page works.
- **Semantic colors do not show.** Language servers (Pylance, C#, TypeScript) apply them in
  VS Code. The page cannot run them. Edits are still exported.
- **Keys marked "default"** are not set in the theme. The page shows an approximate VS Code
  default for them, from memory of VS Code's color registry. VS Code is the source of truth.
  If you edit one, it is added to the UI file.
- **Markdown preview.** The **Preview README.md** tab shows how VS Code's Markdown preview
  looks. A theme reaches the preview only through `editor.background`, `editor.foreground`, and
  the `text*` keys (`textLink.*`, `textPreformat.*`, `textCodeBlock.background`,
  `textBlockQuote.*`, `textSeparator.foreground`). Headings use the editor text color. Syntax
  colors in code blocks are fixed by VS Code, not by `tokenColors`, so they cannot be edited.
- **Fonts are preview only.** A theme cannot set the font family or size, so the **Font** tab
  is not exported. Bold, italic, underline, and strikethrough per token are on the **Syntax** tab.
- **Renamed files.** If you save the syntax file under a new name, change `"include"` in the
  variant file to match.
- **Comments are lost.** The export writes plain JSON. Comments in a JSONC theme file are not
  kept. The repo files have no comments.

## build_themes.py

Generates the theme files in `themes/` from the source themes in `reference/`.

**Warning:** The script overwrites every file in `themes/`. Any hand edits to those files,
including color changes in `jpc-nord-syntax.json`, are lost. Commit or back up your edits first,
and run with `--dry-run` before a real run.

### When to use it

- A source theme has a new version and you want its colors.
- You want to start again from the original colors.

To change a few colors, do not use this script. Edit the files in `themes/` directly.

### Requirements

- Python 3.9 or later. Only the standard library is used.
- These files in `reference/`. The folder is in `.gitignore`, so a fresh clone does not have it.
  Copy the installed extensions there (on Windows they are in
  `%USERPROFILE%\.vscode\extensions`, and the VS Code defaults are in the VS Code install folder,
  under `resources\app\extensions\theme-defaults`):

  ```
  reference/
    avetis.nord-palette-0.1.0/themes/nord-aurora.json
    avetis.nord-palette-0.1.0/themes/nord-darker.json
    dnlytras.nord-wave-0.3.5/themes/Nord Wave-color-theme.json
    theme-defaults/themes/dark_vs.json
    theme-defaults/themes/dark_plus.json
  ```

  If the version in a folder name changes, update the path in `main()`.

### Usage

From the repo root:

```bash
python tools/build_themes.py --dry-run   # show what would be written
python tools/build_themes.py             # write the files
python tools/build_themes.py --root /path/to/repo
```

### What it does

1. Merges the `dark_vs.json` and `dark_plus.json` token rules into `themes/jpc-nord-syntax.json`.
   The `dark_vs` rules come first and the Dark+ rules after them, so Dark+ wins.
   This is the same order VS Code uses when Dark+ includes `dark_vs`.
2. For each variant, it copies only the `colors` block (the UI colors) from the source theme.
   It drops the source theme's own syntax colors, because they would override Dark+.
3. Each variant file loads the syntax file with `"include": "./jpc-nord-syntax.json"`.
