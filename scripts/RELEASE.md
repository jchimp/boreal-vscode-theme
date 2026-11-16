# Releasing

How to cut a Boreal release with `scripts/release.ps1`. A release is a GitHub
release that carries `boreal-<version>.vsix` and `boreal-<version>.vsix.sha256`.
Nothing goes to the VS Code Marketplace or Open VSX. For the build itself, see
`BUILD.md`.

## Once per machine

```powershell
gh auth login
```

## Cutting a release

```powershell
# As you work: add notes under "## Unreleased" in CHANGELOG.md.

.\scripts\release.ps1 -Version 1.2.0 -Apply     # 1. write the version, roll the CHANGELOG
git commit -am "Release 1.2.0."                     # 2. commit and push
git push origin HEAD
.\scripts\release.ps1 -Publish                   # 3. rehearse
.\scripts\release.ps1 -Publish -Apply            # 4. do it
```

`-Version` writes and `-Publish` reads, never in the same run. `-Version` prints
the next commands, so there is nothing to remember past step 1.

To use a release PR, run steps 1 and 2 on a branch, merge it, then run steps 3
and 4 on `main`. The script needs no change for this.

Step 3 is not optional theatre. It runs every check the real thing runs -
authentication, branch, remote sync, tag availability, the extension manifest -
and reports *all* the failures rather than stopping at the first, so one
rehearsal tells you everything standing between you and a release.

**Nothing is written, tagged or pushed without `-Apply`.** That is the whole
safety model: any command you can type is harmless until you add one switch.

## The nine steps

Every `release.ps1` runs these in this order. For Boreal:

| # | Step | What it does |
|---|------|--------------|
| 1 | Version | Reads `version` from `package.json` |
| 2 | Preflight | `gh` auth, correct branch, level with `origin`, tag free, `release/` gitignored, CHANGELOG matches the version |
| 3 | Tests | Skipped: `package.json` has no `test` script |
| 4 | Build | Checks the manifest, then `npx @vscode/vsce package` writes `release/boreal-<version>.vsix` and the script checks its contents |
| 5 | Stage | Not used. The `.vsix` is already a finished archive |
| 6 | Package | Writes the `.sha256` sidecar beside the `.vsix` |
| 7 | Tag | Annotated `v<version>`, clean tree required |
| 8 | Publish | `git push origin <tag>`, then `gh release create` with the `.vsix`, the `.sha256` and the CHANGELOG section as notes |
| 9 | Done | What to do next |

`-Version` is not one of the nine. It writes, prints the next commands and stops.

## Doing less than a full release

| Command | Stops after |
|---|---|
| `.\scripts\release.ps1 -Apply` | Step 6. A `.vsix` on disk, nothing touched remotely |
| `.\scripts\release.ps1 -Tag -Apply` | Step 7. Tagged locally, not pushed |
| `.\scripts\release.ps1 -Publish -Apply` | Step 8. Live on GitHub |

## When it refuses

| Message | Fix |
|---|---|
| `-Publish needs an authenticated gh` | `gh auth login` |
| `On branch 'x', but releases are cut from 'main'` | `git switch main`, or pass `-ReleaseBranch x` |
| `N commit(s) not pushed` | `git push origin main`. The release is cut from the tagged commit, not your working tree |
| `N commit(s) behind origin/main` | `git pull`. You would otherwise ship stale code |
| `HEAD and origin/main have diverged` | Reconcile before releasing. There is no safe automatic answer |
| `-Tag requires a clean working tree` | Commit or stash. A tag has to mean something |
| `Tag v1.2.0 already exists locally and on the remote` | Pick the next version, or delete both (see below) |
| `Tag v1.2.0 exists locally but not on the remote` | You deleted the release on GitHub. `git tag -d v1.2.0` |
| `boreal-1.2.0.vsix already exists in ...` | Bump the version. Two files with one name and different hashes is the exact thing a version number exists to prevent. `-Force` overrides |
| `The extension manifest is not ready` | The message lists every problem in `package.json`. See `BUILD.md` |
| `boreal-1.2.0.vsix is missing files it must contain` | vsce packed an empty or partial extension. See Troubleshooting in `BUILD.md` |
| `-Version cannot be combined with -Tag or -Publish` | Run `-Version` alone, commit and push, then `-Publish` |
| `CHANGELOG.md newest version is X, but package.json says Y` | Update one so they match |
| `CHANGELOG.md has no version section` | `.\scripts\release.ps1 -Version <version> -Apply` |
| `The 1.2.0 section in CHANGELOG.md is empty` | Add the release notes |
| `The Unreleased section in CHANGELOG.md is empty` | Add the release notes before `-Version` |
| `CHANGELOG.md is missing` | Create it with a `## Unreleased` section, or set `$ChangelogFile = ''` |

## Undoing a release

```powershell
gh release delete v1.2.0 --cleanup-tag --yes   # release and remote tag
git tag -d v1.2.0                              # local tag
```

Both halves matter. `--cleanup-tag` removes the remote tag but leaves your
local copy, which then blocks the next attempt at the same number.

## If it dies halfway

The one non-atomic moment is between pushing the tag and creating the release.
If `gh release create` fails there, the script prints the exact command to
finish by hand - the `.vsix` is already built and the tag is already pushed,
so nothing needs redoing:

```powershell
gh release create v1.2.0 release\boreal-1.2.0.vsix release\boreal-1.2.0.vsix.sha256 --title v1.2.0 --notes-file <path it prints>
```

The notes file stays in your temp directory until a publish succeeds.

## Verifying a published release

```powershell
gh release download v1.2.0 --dir .\verify
cd .\verify
(Get-FileHash boreal-1.2.0.vsix -Algorithm SHA256).Hash.ToLower()
Get-Content boreal-1.2.0.vsix.sha256
```

The two strings should match. Then install it:

```powershell
code --install-extension boreal-1.2.0.vsix
codium --install-extension boreal-1.2.0.vsix
```
