# Building

Boreal is a color theme with no code. The build is `vsce package`, which puts
`package.json` and the files in `themes/` into one `.vsix`.

## Prerequisites

| | |
|---|---|
| Node | 20 or later (current vsce needs it). Check with `node --version`. Needed for `npx` |
| vsce | Fetched by `npx` on demand. Not pinned (see below) |
| VS Code or VSCodium | To try the theme. `code --version` or `codium --version` |
| gh | Only to publish. `gh --version` |
| Python 3.9+ | Only to regenerate the themes with `tools/build_themes.py`. Not part of a release |

## Dev loop

```powershell
# Start VS Code with the theme loaded from this folder, then pick it with
# Ctrl+K Ctrl+T. Reload the window (Developer: Reload Window) to see edits.
code --extensionDevelopmentPath="$PWD"
codium --extensionDevelopmentPath="$PWD"

npx @vscode/vsce ls --no-dependencies      # what would go in the .vsix
.\scripts\release.ps1 -Apply               # build release\boreal-<version>.vsix
code --install-extension release\boreal-<version>.vsix
```

To change colors without restarting VS Code, use `tools/theme-preview.html`.
See `tools/README.md`.

### The theme files are the source

`themes/*.json` are committed and edited by hand. The release packs them as
they are.

`tools/build_themes.py` can regenerate them from the source themes in
`reference/`, but it is deliberately not part of the build and not hooked to
`vscode:prepublish`:

- It overwrites every file in `themes/`, hand edits included.
- `reference/` is gitignored, so a clean clone cannot run it.

Run it by hand only when you want new colors from a source theme. Commit the
result, then release.

## Where the version lives

`package.json` `version`. **It is the source of truth.** vsce reads the same
field. Bump it and commit before releasing:

```powershell
.\scripts\release.ps1 -Version 1.2.0 -Apply
```

That rewrites `package.json`, rolls `CHANGELOG.md`, and stops, because the bump
has to be committed before the tag step will run.

`vsce package <version>` and `npm version` are deliberately not used: both
change the version on their own schedule, and `npm version` also makes its own
commit and tag.

## Releasing

See `RELEASE.md`. Short version:

```powershell
.\scripts\release.ps1 -Version 1.2.0 -Apply     # write the version, roll the CHANGELOG
git commit -am "Release 1.2.0."
git push origin HEAD
.\scripts\release.ps1 -Publish                   # rehearse
.\scripts\release.ps1 -Publish -Apply            # do it
```

The release page carries `boreal-<version>.vsix` and its `.sha256`. A `.vsix`
is already a zip, and it is the file VS Code installs, so it is not wrapped in
another one.

Before vsce runs, the script checks `package.json` and the repo:

| Check | Why |
|---|---|
| `publisher` and `engines.vscode` are set | vsce refuses to package without them |
| Every `contributes.themes[].path` exists | A typo packages fine and fails only when someone selects the theme |
| A `LICENSE` file exists | vsce stops to ask y/N without one. A prompt hangs the release |
| `repository` is set | Same y/N prompt. Only a warning; the script answers it with `--allow-missing-repository` |
| `.vscodeignore` exists | Only a warning. Without it the `.vsix` holds every file in the repo, `scripts/` too |

After vsce runs, the script opens the `.vsix` and checks that `package.json`
and all three variant files are inside. vsce can report success and write an
empty extension; see Troubleshooting.

The script does not check `themes/boreal-syntax.json`. The variants load it
with `"include"`, and `package.json` does not list it, so the check cannot see
it. `npx @vscode/vsce ls` shows whether it is packed. It must be.

### Pinning vsce

This repo does not pin vsce. `package.json` has no dependencies, so the release
skips `npm ci` and `npx` fetches the latest vsce each time. Two releases can be
packed by different vsce versions. For a theme with no code that is an
acceptable risk.

To pin it later:

```powershell
npm install --save-dev @vscode/vsce
git add package.json package-lock.json
```

The release then runs `npm ci` first, and `npx` uses the pinned copy.
`node_modules/` is already gitignored; add `node_modules/**` to
`.vscodeignore` too.

### .vscodeignore

The `.vsix` needs only `package.json`, `README.md`, `LICENSE`, `CHANGELOG.md`
and `themes/`. Everything else stays out:

```
.git/**
.github/**
.vscode/**
reference/**
release/**
scripts/**
tools/**
NAMES.md
.gitignore
.vscodeignore
**/*.vsix
```

## Deliberately absent

- **`vsce publish`** - this ships a `.vsix` on a GitHub release, not an entry
  on the Marketplace or Open VSX. If that changes, publish from CI with a
  scoped token rather than from a laptop with a personal access token.
- **Tests** - there is no code to test. The manifest and `.vsix` content checks
  in the release script are the checks.
- **`build_themes.py` in the build** - see "The theme files are the source".
- **A pinned vsce** - see "Pinning vsce".

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `.vsix ... is missing files it must contain` | vsce packed an empty extension. Most often its dependency scan found nothing to list | Leave `--no-dependencies` to the script (it adds it when there are no runtime `dependencies`). Then check `.vscodeignore` with `npx @vscode/vsce ls` |
| `The extension manifest is not ready` | One of the checks above failed | The message lists every problem at once. Fix `package.json` |
| `Make sure to edit the README.md file` | README.md is still the generator's template | Write a real README |
| `boreal-<version>.vsix already exists` | This version was built before | Bump the version, or re-run with `-Force` |
| `.vsix` is large | `.vscodeignore` misses a directory | `npx @vscode/vsce ls --no-dependencies`, then extend `.vscodeignore` |
| Theme installs but does not appear | `contributes.themes[].path` or `uiTheme` is wrong | Check them, then reload the window |
| Theme appears but syntax colors are plain | `themes/boreal-syntax.json` is not in the `.vsix`, or its name does not match `"include"` in the variant files | `npx @vscode/vsce ls`, then check `"include"` |
