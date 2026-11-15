# tools/build_themes.py

Generates the theme files in `themes/` from the source themes in `reference/`.

**Warning:** The script overwrites every file in `themes/`. Any hand edits to those files,
including color changes in `jpc-nord-syntax.json`, are lost. Commit or back up your edits first,
and run with `--dry-run` before a real run.

## When to use it

- A source theme has a new version and you want its colors.
- You want to start again from the original colors.

To change a few colors, do not use this script. Edit the files in `themes/` directly.

## Requirements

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

## Usage

From the repo root:

```bash
python tools/build_themes.py --dry-run   # show what would be written
python tools/build_themes.py             # write the files
python tools/build_themes.py --root /path/to/repo
```

## What it does

1. Merges the `dark_vs.json` and `dark_plus.json` token rules into `themes/jpc-nord-syntax.json`.
   The `dark_vs` rules come first and the Dark+ rules after them, so Dark+ wins.
   This is the same order VS Code uses when Dark+ includes `dark_vs`.
2. For each variant, it copies only the `colors` block (the UI colors) from the source theme.
   It drops the source theme's own syntax colors, because they would override Dark+.
3. Each variant file loads the syntax file with `"include": "./jpc-nord-syntax.json"`.
