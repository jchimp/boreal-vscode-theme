# Changelog

## Unreleased

- README for a public repo, with screenshots of the three variants.
- `package.json` has a `repository` field, so vsce no longer asks about it.
- Repo renamed to `boreal-vscode-theme`. The extension ID stays `jchimp.boreal`.
- `release.ps1` writes the `.sha256` file with an LF line ending, so `sha256sum -c` works on Linux.

## 0.1.0 (2026-11-15)

- First release.
- Three variants: Boreal, Boreal Darker and Boreal Wave. Nord UI colors with
  VS Code Dark+ syntax highlighting.
- All variants share one syntax file, `themes/boreal-syntax.json`.
