#Requires -Version 5.1
<#
.SYNOPSIS
    Builds, tags and publishes a versioned release of this VS Code theme.

.DESCRIPTION
    One command, nine steps, in this order: version, preflight, tests, build,
    stage, package, tag, publish, done. Every release.ps1 in every one of my
    repos runs those same nine steps - only the build seam differs.

    Nothing happens without -Apply. Run any command without it to see exactly
    what a release would do; add -Apply once the report looks right.

    package.json is the source of truth for the version. -Version writes it
    and rolls the CHANGELOG. Commit that, then -Publish reads it. vsce reads
    the same field, so there is only ever one number.

    The build is `npx @vscode/vsce package`, which writes one .vsix to
    release/<name>-<version>.vsix. A .vsix is already a zip, and it is the file
    VS Code installs, so $PackageMode is 'artifacts': the .vsix is uploaded as
    it stands, with a .sha256 sidecar beside it. Install it with:

        code --install-extension <name>-<version>.vsix

    This script publishes to GitHub releases only. It never runs
    `vsce publish`, so nothing reaches the Marketplace from here.

    vsce stops to ask y/N when LICENSE or the repository field is missing.
    A prompt in the middle of a release hangs it, so preflight checks both
    before the build starts.

.PARAMETER Version
    Prepare a release. Writes the version to package.json, rolls Unreleased in
    the CHANGELOG, prints the next commands and stops. Does not build. Cannot
    be combined with -Tag or -Publish.

.PARAMETER Tag
    After a successful build, create the annotated git tag v<version>. Requires
    a clean working tree. Does not push.

.PARAMETER Publish
    Build, tag, push the tag, create the GitHub release, and upload the .vsix
    with its checksum. Implies -Tag. Needs gh, authenticated.

.PARAMETER Apply
    Actually do the work. Without it the script writes, tags and publishes
    nothing.

.PARAMETER DryRun
    Accepted but redundant - a dry run is already the default.

.PARAMETER SkipTests
    Skip the test run. For iterating on this script, not for real releases.

.PARAMETER Force
    Replace a .vsix that already exists for this version.

.PARAMETER OutDir
    Directory the .vsix is written to. Defaults to release/. Must be inside
    the repo and gitignored.

.PARAMETER ReleaseBranch
    Branch releases are cut from. Defaults to the remote's default branch.

.EXAMPLE
    .\scripts\release.ps1
    Rehearse a build at the current package.json version.

.EXAMPLE
    .\scripts\release.ps1 -Apply
    Package the .vsix locally. Nothing is tagged or pushed.

.EXAMPLE
    .\scripts\release.ps1 -Version 1.2.0 -Apply
    Prepare 1.2.0: write the version and roll the CHANGELOG. Commit and push next.

.EXAMPLE
    .\scripts\release.ps1 -Publish
    Rehearse the full release and print every step it would take.

.EXAMPLE
    .\scripts\release.ps1 -Publish -Apply
    Release the version that is already committed.
#>

[CmdletBinding()]
param(
    # Prepare a release: write this version to the project's version file, roll
    # the CHANGELOG, then stop so the result can be committed. It never builds,
    # tags or publishes, and it cannot be combined with -Tag or -Publish.
    [ValidatePattern('^\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?$')]
    [string] $Version,

    # After a successful build, create the annotated git tag v<version>.
    [switch] $Tag,

    # Build, tag, push the tag, create the GitHub release, upload the assets.
    # Implies -Tag. Needs the gh CLI, authenticated.
    [switch] $Publish,

    # Actually do the work. Without it this is a rehearsal that writes nothing.
    [switch] $Apply,

    # Redundant: a dry run is already the default. Accepted so typing it still works.
    [switch] $DryRun,

    # Skip the test run. For iterating on this script, not for real releases.
    [switch] $SkipTests,

    # Allow overwriting an artifact that already exists for this version.
    [switch] $Force,

    # Directory the release zip is written to. Defaults to release/ at the repo
    # root - deliberately not dist/, which is where build output lives in most
    # ecosystems: an artifact directory that the build also wipes would delete
    # the previous release, and one the build fills would fold last release's
    # zip into this one.
    [string] $OutDir,

    # Branch releases are cut from. Defaults to the remote's default branch,
    # falling back to main. Only consulted with -Publish.
    [string] $ReleaseBranch
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Safe by default: this script only writes, tags or publishes with -Apply.
# $DryRun adds nothing, since its behaviour is already the default. Everything
# below branches on $isDryRun, never on the raw parameters.
$isDryRun = -not $Apply

# Resolved here rather than as a param default: $PSScriptRoot is not reliably
# populated while param defaults are being evaluated under `powershell -File`.
$here     = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoRoot = (Resolve-Path (Join-Path $here '..')).Path
if (-not $OutDir) { $OutDir = Join-Path $RepoRoot 'release' }

# Set before the config block rather than left to it: refresh.ps1 keeps a
# deployed repo's config verbatim, so a copy from before this setting existed
# would otherwise hit an undefined variable under strict mode. '' means off.
$ChangelogFile = ''

# ---- PROJECT CONFIG -------------------------------------------------------
# The only region you edit after copying this file into a new repo.

# The .vsix is named <ProjectName>-<version>.vsix. Usually the same as the
# "name" field in package.json.
$ProjectName = 'boreal'

# Where the version lives, repo-relative. vsce reads the same field.
$VersionFile = 'package.json'

# Where the release notes live, repo-relative. -Tag and -Publish stop unless
# its newest version section matches $VersionFile, and that section becomes the
# release notes. Set to '' to turn this off and let GitHub generate the notes.
$ChangelogFile = 'CHANGELOG.md'

# Extra arguments for `vsce package`. Examples:
#   '--no-dependencies'   the theme has no runtime dependencies; skips npm list
#   '--skip-license'      ship without a LICENSE file (preflight then allows it)
#   '--githubBranch', 'main'   base for relative links in README.md
# Empty for Boreal: it has no dependencies, so preflight adds
# --no-dependencies on its own. README.md links images by relative path; vsce
# rewrites them from the repository field to raw URLs on HEAD.
$VsceArgs = @()

# Ignored in artifacts mode: the .vsix is the only asset. Listed so the config
# block matches the other templates.
$ExtraPayload = @()

# The package manager to use when the theme has dependencies (a build step,
# or @vscode/vsce pinned as a devDependency). A theme with neither skips the
# install entirely. npm, pnpm and yarn all work; change both together.
# Boreal has neither today, so these are not used until vsce is pinned.
$PkgMgr        = 'npm'
$PkgInstallCmd = @('ci')

# vsce emits a finished .vsix, which is what VS Code installs, so it is
# uploaded as it stands rather than wrapped in a zip.
$PackageMode = 'artifacts'
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# Shared helpers. Identical in every release.ps1 template - if you fix a bug
# here, fix it in templates/_src/shared/30-helpers.part and re-assemble.
# ---------------------------------------------------------------------------

function Write-Step { param([string]$Message) Write-Host "==> $Message" -ForegroundColor Cyan }
function Write-Note { param([string]$Message) Write-Host "    $Message" -ForegroundColor DarkGray }
function Write-Warn { param([string]$Message) Write-Host "  ! $Message" -ForegroundColor Yellow }

function Get-RepoPath {
    <# Resolves a repo-relative path and fails loudly if it is missing. #>
    param([Parameter(Mandatory)][string]$RelativePath)

    $full = Join-Path $RepoRoot $RelativePath
    if (-not (Test-Path -LiteralPath $full)) {
        throw "Required path is missing: $RelativePath"
    }
    return $full
}

function Invoke-Native {
    <#
        Runs a native command and checks its exit code.

        $ErrorActionPreference = 'Stop' turns anything a native command writes
        to stderr into a terminating error, and git, gh, npm and dotnet all
        write ordinary progress there on success. So drop to Continue for the
        call itself and judge the result by exit code, which is the only
        reliable signal.
    #>
    param(
        [Parameter(Mandatory)][scriptblock]$Command,
        [Parameter(Mandatory)][string]$What,
        [switch]$AllowFailure
    )

    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        # Send whatever the command prints straight to the console. Letting it
        # fall into this function's output stream would concatenate it with the
        # exit code returned below, so a caller comparing the result to 0 would
        # be comparing an array - and a successful command would look failed.
        & $Command | Out-Host
    }
    finally { $ErrorActionPreference = $previous }

    $code = if ($null -eq $LASTEXITCODE) { 0 } else { [int]$LASTEXITCODE }

    if (-not $AllowFailure -and $code -ne 0) {
        throw "$What failed with exit code $code."
    }
    return $code
}

function Get-GitOutput {
    <#
        Runs git and returns its trimmed stdout, or $null if the command
        failed. Never throws.

        Needed because plenty of legitimate git queries fail by design - a ref
        that does not exist, a repo with no origin/HEAD - and under
        $ErrorActionPreference = 'Stop' their stderr becomes a terminating
        error even with 2>$null. Asking a question should not be fatal.
    #>
    param([Parameter(Mandatory)][string[]]$Arguments)

    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        # Merge stderr into the pipeline and drop it. "2>$null" alone still
        # surfaces a NativeCommandError in Windows PowerShell; folding stderr
        # into objects and filtering them out is what actually silences it.
        $out = & git -C $RepoRoot @Arguments 2>&1 |
               Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }

        if ($LASTEXITCODE -ne 0 -or $null -eq $out) { return $null }
        return ($out | Out-String).Trim()
    }
    finally { $ErrorActionPreference = $previous }
}

function Resolve-ReleaseBranch {
    <#
        Ask the remote what its default branch is rather than assuming 'main'.
        Many clones have no origin/HEAD, so fall back rather than fail.
    #>
    if ($script:ReleaseBranch) { return }

    $originHead = Get-GitOutput @('symbolic-ref', '--short', 'refs/remotes/origin/HEAD')
    $script:ReleaseBranch = if ($originHead) { $originHead -replace '^origin/', '' } else { 'main' }
}

function ConvertTo-RepoRelativePath {
    <# Strips the repo root off an absolute path. Anything else is returned as-is. #>
    param([Parameter(Mandatory)][string]$Path)

    if ([System.IO.Path]::IsPathRooted($Path) -and
        $Path.StartsWith($RepoRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $Path.Substring($RepoRoot.Length).TrimStart('\', '/')
    }
    return $Path
}

function Get-GhAssetArguments {
    <#
        Turns asset paths into arguments gh will actually accept.

        gh release create reads each asset as "path#label": everything after the
        first '#' is a display label for the upload, and there is no escape for
        a '#' that is part of the filename. So an artifact under a path like
        C:\Users\me\Source\C#\myapp is silently cut down to C:\Users\me\Source\C
        and gh reports it cannot find that file - after the tag is already
        pushed, which is the worst possible moment.

        gh runs with the repo root as its working directory, so passing
        repo-relative paths keeps any '#' in the parent directories out of the
        argument altogether.
    #>
    param([Parameter(Mandatory)][AllowEmptyCollection()][string[]]$Assets)

    $ghArgs = [System.Collections.Generic.List[string]]::new()

    foreach ($asset in $Assets) {
        $arg = ConvertTo-RepoRelativePath $asset

        if ($arg.Contains('#')) {
            throw ("Cannot upload $(Split-Path -Leaf $asset): the path gh would receive " +
                   "('$arg') contains a '#', which gh reads as the start of an asset " +
                   "display label rather than as part of the filename, and it has no " +
                   "escape for that. Put the artifact directory somewhere without a '#' " +
                   "in the name - -OutDir moves it.")
        }

        $ghArgs.Add($arg)
    }

    return $ghArgs.ToArray()
}

function Format-CommandArguments {
    <# Quotes arguments containing spaces, so a printed command is paste-able. #>
    param([Parameter(Mandatory)][AllowEmptyCollection()][string[]]$Arguments)

    return (($Arguments | ForEach-Object { if ($_ -match '\s') { "`"$_`"" } else { $_ } }) -join ' ')
}

function Assert-ArtifactDirIgnored {
    <#
        The directory artifacts are written to has to be gitignored, or the
        release dirties its own working tree: the zip lands there, git reports
        it as untracked, and the clean-tree check in the tagging step then
        refuses to tag - after the entire build has already run.

        Enforced only when a tag is actually being created, since that is the
        step it breaks. Otherwise it is a warning: building into a visible
        directory is untidy, not wrong.
    #>
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][string[]]$Paths,
        [Parameter(Mandatory)][bool]$Soft
    )

    # Not a repo, so there is no .gitignore for anything to be missing from.
    if (-not (Get-GitOutput @('rev-parse', '--git-dir'))) { return }

    foreach ($path in $Paths) {
        if (-not $path) { continue }

        # check-ignore wants a repo-relative path.
        $rel = ConvertTo-RepoRelativePath $path
        if (-not $rel) { continue }

        # Exit 0 and echoes the path when ignored; exit 1 and silent when not,
        # which Get-GitOutput reports as $null. The trailing slash matters: on
        # a first release the directory does not exist yet, git then treats a
        # bare 'dist' as a file, and the usual 'dist/' pattern does not match.
        if (Get-GitOutput @('check-ignore', "$rel/")) { continue }

        $msg = ("$rel is not gitignored. The release writes artifacts there, which makes " +
                "the working tree dirty, and -Tag then refuses to tag it - after the whole " +
                "build has run. Add it:`n" +
                "    Add-Content .gitignore '$rel/'")
        if ($Soft) { Write-Warn "would fail: $msg" } else { throw $msg }
    }
}

function Assert-ExtraPayload {
    <#
        Every entry in $ExtraPayload has to exist, checked before anything is
        built. A typo here would otherwise produce a quietly thinner zip that
        still looks like a successful release.
    #>
    foreach ($entry in $ExtraPayload) {
        $rel = $entry.TrimEnd('/', '\')
        if (-not $rel) { throw "Empty entry in the ExtraPayload list." }
        Get-RepoPath $rel | Out-Null
    }
    if (@($ExtraPayload).Count -gt 0) {
        Write-Note "$(@($ExtraPayload).Count) extra payload entries resolved"
    }
}

function Assert-PublishReady {
    <#
        Checked before anything is built, so a missing prerequisite fails in
        two seconds rather than after a tag has already been created.

        On a dry run these are reported as warnings instead of throwing: the
        point of a rehearsal is to see the whole plan, including the parts you
        are not set up for yet. Problems accumulate rather than stopping at the
        first, so one rehearsal surfaces everything.
    #>
    param(
        [Parameter(Mandatory)][bool]$Soft,
        [Parameter(Mandatory)][string]$ArtifactDir
    )

    Resolve-ReleaseBranch

    $problems = [System.Collections.Generic.List[string]]::new()

    # Checked here, before the build, because the alternative is finding out
    # after the tag has been pushed - see Get-GhAssetArguments.
    $relArtifact = ConvertTo-RepoRelativePath $ArtifactDir
    if ($relArtifact.Contains('#')) {
        $problems.Add("Artifacts land in '$relArtifact', and gh reads a '#' in an asset path as " +
                      "the start of a display label, with no way to escape it. Move the artifact " +
                      "directory, or pass -OutDir to put it somewhere without a '#'.")
    }

    if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
        $problems.Add("-Publish needs the GitHub CLI. Install it, then run: gh auth login")
    }
    else {
        $authed = Invoke-Native -What 'gh auth status' -AllowFailure -Command { gh auth status *> $null }
        if ($authed -ne 0) {
            $problems.Add("-Publish needs an authenticated gh. Run: gh auth login")
        }
    }

    # Refresh the remote-tracking refs first, or 'behind' is measured against
    # whatever this clone last happened to see.
    $fetched = Invoke-Native -What 'git fetch' -AllowFailure -Command {
        git -C $RepoRoot fetch --quiet origin $ReleaseBranch 2>$null
    }
    if ($fetched -ne 0) {
        Write-Warn "could not fetch origin - branch checks use possibly stale refs"
    }

    # The release is cut from whatever commit gets tagged, so pin down exactly
    # which commit that is: the right branch, and level with its remote.
    $branch = Get-GitOutput @('rev-parse', '--abbrev-ref', 'HEAD')

    if ($branch -eq 'HEAD') {
        $problems.Add("Detached HEAD. Check out $ReleaseBranch before releasing.")
    }
    elseif ($branch -ne $ReleaseBranch) {
        $problems.Add("On branch '$branch', but releases are cut from '$ReleaseBranch'.`n" +
                      "    git switch $ReleaseBranch    (or pass -ReleaseBranch $branch)")
    }

    # Compare HEAD against the remote tip rather than asking whether HEAD is
    # merely an ancestor of it - being behind would pass that weaker test and
    # quietly ship stale code.
    $remoteRef = "origin/$ReleaseBranch"
    $localSha  = Get-GitOutput @('rev-parse', 'HEAD')
    $remoteSha = Get-GitOutput @('rev-parse', $remoteRef)

    if (-not $remoteSha) {
        $problems.Add("No $remoteRef. Push the branch first: git push -u origin $ReleaseBranch")
    }
    elseif ($localSha -ne $remoteSha) {
        # Which way are we out of step? The fix differs.
        $ahead  = [int](Get-GitOutput @('rev-list', '--count', "$remoteRef..HEAD"))
        $behind = [int](Get-GitOutput @('rev-list', '--count', "HEAD..$remoteRef"))

        if ($ahead -gt 0 -and $behind -gt 0) {
            $problems.Add("HEAD and $remoteRef have diverged ($ahead ahead, $behind behind). Reconcile before releasing.")
        }
        elseif ($ahead -gt 0) {
            $problems.Add("$ahead commit(s) not pushed. The release is cut from the tagged commit:`n" +
                          "    git push origin $ReleaseBranch")
        }
        else {
            $problems.Add("$behind commit(s) behind $remoteRef. You would release stale code:`n" +
                          "    git pull")
        }
    }

    if ($problems.Count -eq 0) {
        Write-Note "gh authenticated, HEAD is on the remote"
        return
    }

    if (-not $Soft) { throw ($problems -join "`n") }

    foreach ($p in $problems) { Write-Warn "would fail: $p" }
}

function New-StagingTree {
    <#
        Builds the exact tree that becomes the zip: the build output at the
        root, plus every $ExtraPayload entry. Staging rather than zipping the
        build directory in place means the archive holds what was declared and
        nothing else - no stray .pdb, no leftover from a previous build.

        A trailing slash on an $ExtraPayload entry means "recurse this
        directory", and it lands in the zip under its own name.

        The caller is responsible for removing the returned directory.
    #>
    param([Parameter(Mandatory)][string]$BuildOutput)

    $staging = Join-Path ([System.IO.Path]::GetTempPath()) ("release-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $staging -Force | Out-Null

    try {
        if (-not (Test-Path -LiteralPath $BuildOutput)) {
            throw "The build reported success but produced nothing at $BuildOutput."
        }
        Copy-Item -Path (Join-Path $BuildOutput '*') -Destination $staging -Recurse -Force

        foreach ($entry in $ExtraPayload) {
            $isDir  = $entry -match '[/\\]$'
            $rel    = $entry.TrimEnd('/', '\')
            $source = Get-RepoPath $rel
            $dest   = Join-Path $staging (Split-Path -Leaf $rel)

            if ($isDir) {
                Copy-Item -LiteralPath $source -Destination $dest -Recurse -Force
            }
            else {
                Copy-Item -LiteralPath $source -Destination $dest -Force
            }
        }
    }
    catch {
        Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
        throw
    }

    return $staging
}

function New-ReleaseZip {
    <#
        Not Compress-Archive, for two reasons that each cost a release run to
        find. It opens each entry without FileShare.Read, so anything holding a
        file open - Dropbox indexing the folder, an antivirus scan, a
        just-tested process still tearing down - fails the archive. Worse, it
        reports that as a *non-terminating* error, which sails straight past
        $ErrorActionPreference = 'Stop' and leaves the script exiting 0 with no
        zip.

        Not ZipFile::CreateFromDirectory either, for a third reason: on .NET
        Framework it writes entry names with the platform separator, so a
        nested path is stored as "config\app.conf". Windows tools cope; unzip
        on macOS and Linux treats the backslash as part of the filename and
        drops the whole tree into one oddly named file. The zip spec says
        forward slashes, so the entries are added one at a time and named
        explicitly here.
    #>
    param(
        [Parameter(Mandatory)][string]$SourceDir,
        [Parameter(Mandatory)][string]$ZipPath
    )

    if (Test-Path -LiteralPath $ZipPath) { Remove-Item -LiteralPath $ZipPath -Force }

    # Both assemblies: ZipFile and ZipFileExtensions live in the FileSystem
    # one, ZipArchive and ZipArchiveMode in the other. Loading only the first
    # fails at the ZipArchiveMode reference with a TypeNotFound.
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $level  = [System.IO.Compression.CompressionLevel]::Optimal
    $prefix = (Resolve-Path -LiteralPath $SourceDir).Path.TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
    $files  = @(Get-ChildItem -LiteralPath $SourceDir -Recurse -File)

    if ($files.Count -eq 0) { throw "Nothing to package: $SourceDir is empty." }

    $attempt = 0
    while ($true) {
        $attempt++
        try {
            $archive = [System.IO.Compression.ZipFile]::Open(
                $ZipPath, [System.IO.Compression.ZipArchiveMode]::Create)
            try {
                foreach ($file in $files) {
                    $entryName = $file.FullName.Substring($prefix.Length).Replace('\', '/')
                    [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
                        $archive, $file.FullName, $entryName, $level) | Out-Null
                }
            }
            finally { $archive.Dispose() }
            break
        }
        catch [System.IO.IOException] {
            if (Test-Path -LiteralPath $ZipPath) { Remove-Item -LiteralPath $ZipPath -Force }
            if ($attempt -ge 5) { throw "Could not package after $attempt attempts: $($_.Exception.Message)" }
            Write-Warn "packaging attempt $attempt hit a locked file; retrying in 3s"
            Start-Sleep -Seconds 3
        }
    }

    # Belt and braces: the step above must not be able to report success
    # without producing a file.
    if (-not (Test-Path -LiteralPath $ZipPath)) {
        throw "Packaging reported success but $ZipPath does not exist."
    }
}

function Set-ManifestText {
    <#
        Writes a version-bumped manifest back to disk, preserving whether the
        file had a byte order mark.

        Not Set-Content -Encoding UTF8, which in Windows PowerShell 5.1 means
        UTF-8 *with* a BOM. That is not cosmetic: electron-builder's Go-based
        app-builder rejects a package.json starting with one outright -
        "readObjectStart: expect { or n" - and it upsets enough other non-.NET
        tooling that a version bump should never introduce one.

        Preserving rather than always stripping, because re-encoding a file the
        project deliberately saved with a BOM is not this script's decision to
        make.
    #>
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Text
    )

    $existing = [System.IO.File]::ReadAllBytes($Path)
    $hadBom   = $existing.Length -ge 3 -and
                $existing[0] -eq 0xEF -and $existing[1] -eq 0xBB -and $existing[2] -eq 0xBF

    if ($hadBom) {
        Write-Warn ("$(Split-Path -Leaf $Path) already has a byte order mark, which is kept. " +
                    "Some non-.NET tooling refuses to parse it - strip it if a build complains.")
    }

    [System.IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding($hadBom)))
}

function Read-ChangelogLines {
    <#
        Returns the changelog split into lines, or throws if it is missing.

        Read as UTF-8 explicitly: Get-Content in PS 5.1 decodes a BOM-less file
        as CP-1252, which would mangle any non-ASCII text in the release notes.
    #>
    $path = Join-Path $RepoRoot $ChangelogFile
    if (-not (Test-Path -LiteralPath $path)) {
        throw ("$ChangelogFile is missing. Create it with a '## Unreleased' section, or set " +
               "`$ChangelogFile = '' in the config block to turn this check off.")
    }
    return ,([System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8) -split '\r?\n')
}

function Get-ChangelogHeadings {
    <#
        Finds the '## ' headings in the changelog, newest first. Each has Line
        (0-based), Version ($null if none) and Unreleased.

        Accepts '## 1.2.0', '## [1.2.0]', '## v1.2.0', with anything after them,
        such as a date. Any heading with the word 'unreleased' is the pending
        section, including '## 1.2.0 (unreleased)'. Lines inside a code fence
        are skipped, because a shell comment there looks exactly like a heading.
    #>
    param([Parameter(Mandatory)][AllowEmptyString()][string[]]$Lines)

    $headings = [System.Collections.Generic.List[object]]::new()
    $inFence  = $false

    for ($i = 0; $i -lt $Lines.Count; $i++) {
        if ($Lines[$i] -match '^\s*(```|~~~)') { $inFence = -not $inFence; continue }
        if ($inFence -or $Lines[$i] -notmatch '^##\s') { continue }

        $unreleased = $Lines[$i] -match '\bunreleased\b'
        $found      = $null
        if (-not $unreleased -and
            $Lines[$i] -match '^##\s+\[?v?(\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?)\]?(?:\s|$)') {
            $found = $Matches[1]
        }

        $headings.Add([pscustomobject]@{ Line = $i; Version = $found; Unreleased = $unreleased })
    }

    return ,$headings.ToArray()
}

function Get-ChangelogSectionText {
    <# The trimmed text under one heading, up to the next heading or the end. #>
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string[]]$Lines,
        [Parameter(Mandatory)][object[]]$Headings,
        [Parameter(Mandatory)][object]$Heading
    )

    $next = @($Headings | Where-Object { $_.Line -gt $Heading.Line } | Select-Object -First 1)
    $last = if ($next.Count -gt 0) { $next[0].Line - 1 } else { $Lines.Count - 1 }
    if ($last -le $Heading.Line) { return '' }

    return ($Lines[($Heading.Line + 1)..$last] -join "`n").Trim()
}

function Get-ChangelogNotes {
    <#
        Resolves the manifest against the changelog, and returns the release
        notes. The manifest owns the number and the changelog owns the notes,
        so neither wins a disagreement: the script stops and names both files.

        Compared with the newest heading, not just any heading, which also
        catches a changelog that has moved on ahead of the manifest.

        Returns $null when the changelog is off, or with -Soft when a problem
        was reported as a warning.
    #>
    param(
        [Parameter(Mandatory)][string]$ReleaseVersion,
        [Parameter(Mandatory)][bool]$Soft
    )

    if (-not $ChangelogFile) {
        Write-Note "changelog check off - GitHub will generate the release notes"
        return $null
    }

    try {
        $lines    = Read-ChangelogLines
        $headings = Get-ChangelogHeadings -Lines $lines
        $versions = @($headings | Where-Object { $_.Version })
        $newest   = if ($versions.Count -gt 0) { $versions[0] } else { $null }

        if (-not $newest) {
            throw ("$ChangelogFile has no version section, but $VersionFile says $ReleaseVersion. " +
                   "Run: .\scripts\release.ps1 -Version $ReleaseVersion -Apply")
        }
        if ($newest.Version -ne $ReleaseVersion) {
            throw ("$ChangelogFile newest version is $($newest.Version), but $VersionFile says " +
                   "$ReleaseVersion. Update one so they match.")
        }

        $notes = Get-ChangelogSectionText -Lines $lines -Headings $headings -Heading $newest
        if (-not $notes) {
            throw "The $ReleaseVersion section in $ChangelogFile is empty. Add the release notes."
        }
    }
    catch {
        if (-not $Soft) { throw }
        Write-Warn "would fail: $($_.Exception.Message)"
        return $null
    }

    Write-Note "$ChangelogFile section for $ReleaseVersion found"
    return $notes
}

function Get-RolledChangelog {
    <#
        Works out the changelog for a new version and writes nothing, so that a
        problem stops -Version before any file has changed.

        Returns the new file text, or $null if there is nothing to write: the
        changelog is off, the version section already exists, or -Soft reported
        a problem as a warning.

        A fresh empty '## Unreleased' goes above the new section, so the next
        release has somewhere to collect notes without a hand edit.
    #>
    param(
        [Parameter(Mandatory)][string]$NewVersion,
        [Parameter(Mandatory)][bool]$Soft
    )

    if (-not $ChangelogFile) { return $null }

    try {
        $lines    = Read-ChangelogLines
        $headings = Get-ChangelogHeadings -Lines $lines
        $pending  = @($headings | Where-Object { $_.Unreleased } | Select-Object -First 1)
        $section  = @($headings | Where-Object { $_.Version -eq $NewVersion })

        if ($section.Count -gt 0) {
            Write-Note "$ChangelogFile already has a $NewVersion section - left as it is"
            if ($pending.Count -gt 0 -and
                (Get-ChangelogSectionText -Lines $lines -Headings $headings -Heading $pending[0])) {
                Write-Warn "$ChangelogFile has entries under Unreleased that will not ship in $NewVersion"
            }
            return $null
        }

        if ($pending.Count -eq 0) {
            throw ("$ChangelogFile has no '## Unreleased' section and no $NewVersion section. " +
                   "Add one of them with the release notes.")
        }
        if (-not (Get-ChangelogSectionText -Lines $lines -Headings $headings -Heading $pending[0])) {
            throw "The Unreleased section in $ChangelogFile is empty. Add the release notes."
        }
    }
    catch {
        if (-not $Soft) { throw }
        Write-Warn "would fail: $($_.Exception.Message)"
        return $null
    }

    $today = Get-Date -Format 'yyyy-MM-dd'
    $lines[$pending[0].Line] = "## Unreleased`n`n## $NewVersion ($today)"

    # Keep the file's own line endings, so the diff is only the changed lines.
    $raw = [System.IO.File]::ReadAllText((Join-Path $RepoRoot $ChangelogFile), [System.Text.Encoding]::UTF8)
    $eol = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
    return (($lines -join "`n") -replace "`n", $eol)
}

function Write-ReleaseNotesFile {
    <#
        Saves the notes for gh --notes-file and returns the path. Outside the
        repo so it cannot dirty the tree, and as UTF-8 with no BOM so the first
        line of the notes cannot pick up a stray character on GitHub.
    #>
    param(
        [Parameter(Mandatory)][string]$TagName,
        [Parameter(Mandatory)][string]$Notes
    )

    $path = Join-Path ([System.IO.Path]::GetTempPath()) "$ProjectName-$TagName-notes.md"
    [System.IO.File]::WriteAllText($path, $Notes, (New-Object System.Text.UTF8Encoding($false)))
    return $path
}

function New-ChecksumSidecar {
    <#
        Writes "<hash>  <filename>" beside the file, in the format sha256sum -c
        and CertUtil-adjacent tooling expect - two spaces, and the bare
        filename rather than a path, so verification works from whatever
        directory the file was downloaded into.
    #>
    param([Parameter(Mandatory)][string]$FilePath)

    $name = Split-Path -Leaf $FilePath
    $hash = (Get-FileHash -LiteralPath $FilePath -Algorithm SHA256).Hash.ToLowerInvariant()
    # LF, not Set-Content's CRLF: sha256sum -c reads the CR as part of the filename.
    # Full path because .NET resolves relative paths from the process directory.
    $sidecar = "$((Get-Item -LiteralPath $FilePath).FullName).sha256"
    [System.IO.File]::WriteAllText($sidecar, "$hash  $name`n", [System.Text.Encoding]::ASCII)

    $sizeMb = [math]::Round((Get-Item -LiteralPath $FilePath).Length / 1MB, 2)
    Write-Note "$name  ($sizeMb MB)"
    Write-Note "  sha256 $hash"

    return "$FilePath.sha256"
}

function New-ReleaseTag {
    param(
        [Parameter(Mandatory)][string]$TagName,
        [Parameter(Mandatory)][bool]$WhatIf
    )

    if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
        throw "-Tag was requested but git is not on PATH."
    }

    # As with the publish checks: a dry run reports these rather than stopping,
    # so one rehearsal surfaces everything standing between you and a release.
    $problems = [System.Collections.Generic.List[string]]::new()

    $status = Get-GitOutput @('status', '--porcelain')
    if ($status) {
        $problems.Add("-Tag requires a clean working tree. Commit or stash first:`n$status")
    }

    # Local and remote tags are separate things, and deleting a release on
    # GitHub leaves the local tag behind. Report which copy is in the way, so
    # the fix is not a guess.
    $localTag = [bool](Get-GitOutput @('tag', '--list', $TagName))

    $remoteTag = $false
    if (Get-GitOutput @('remote')) {
        # Distinguish "no such tag" from "could not ask": both come back empty,
        # but only one of them means the tag is free to use.
        $reachable = Get-GitOutput @('ls-remote', '--exit-code', '--tags', 'origin', $TagName)
        if ($reachable) {
            $remoteTag = $true
        }
        elseif ($null -eq (Get-GitOutput @('ls-remote', '--heads', 'origin'))) {
            $problems.Add("Could not reach the remote to check whether tag $TagName is free.")
        }
    }

    if ($localTag -and $remoteTag) {
        $problems.Add("Tag $TagName already exists locally and on the remote. Pick another version, or:`n" +
                      "    gh release delete $TagName --cleanup-tag --yes`n" +
                      "    git tag -d $TagName")
    }
    elseif ($localTag) {
        $problems.Add("Tag $TagName exists locally but not on the remote. If you deleted it on GitHub, " +
                      "remove the local copy too:`n    git tag -d $TagName")
    }
    elseif ($remoteTag) {
        $problems.Add("Tag $TagName already exists on the remote. Pick another version, or:`n" +
                      "    gh release delete $TagName --cleanup-tag --yes")
    }

    if ($problems.Count -gt 0) {
        if (-not $WhatIf) { throw ($problems -join "`n") }
        foreach ($p in $problems) { Write-Warn "would fail: $p" }
    }

    if ($WhatIf) {
        Write-Note "would create annotated tag $TagName"
        return
    }

    Invoke-Native -What "git tag $TagName" -Command {
        git -C $RepoRoot tag -a $TagName -m "Release $TagName"
    } | Out-Null
    Write-Note "created annotated tag $TagName"
}

function Publish-Release {
    param(
        [Parameter(Mandatory)][string]$TagName,

        # AllowEmptyCollection because a rehearsal in 'artifacts' mode has
        # nothing to list: the installers do not exist until something is
        # actually built. A mandatory [string[]] rejects an empty array before
        # the function body ever runs, which turned an ordinary dry run into a
        # parameter binding error.
        [Parameter(Mandatory)][AllowEmptyCollection()][string[]]$Assets,

        # The release notes. Empty means GitHub generates them.
        [string]$Notes,

        [Parameter(Mandatory)][bool]$WhatIf
    )

    if ($WhatIf) {
        Write-Note "would push $TagName and create the GitHub release"
        if ($Notes) { Write-Note "  notes: the $ChangelogFile section" }
        if ($Assets.Count -eq 0) {
            Write-Note "  assets: none yet - nothing is built, so this rehearsal cannot name them"
            Write-Note "  run with -Apply, or build first, to see the real list"
        }
        foreach ($a in $Assets) { Write-Note "  asset: $(Split-Path -Leaf $a)" }
        return
    }

    # A release with no downloads is worse than no release: it looks published.
    if ($Assets.Count -eq 0) {
        throw "Refusing to publish $TagName with no assets. The build produced nothing to upload."
    }

    Write-Note "pushing $TagName"
    $pushExit = Invoke-Native -What "git push origin $TagName" -AllowFailure -Command {
        git -C $RepoRoot push origin $TagName
    }
    if ($pushExit -ne 0) {
        throw ("Pushing the tag $TagName failed with exit code $pushExit. The tag exists " +
               "locally but not on the remote, and no release was created - so nothing is " +
               "half-published.`n" +
               "Common causes: the tag is already on the remote (a previous release was " +
               "deleted without --cleanup-tag), no push access, or a tag protection rule.`n" +
               "  git ls-remote --tags origin $TagName   # is it already there?`n" +
               "  git tag -d $TagName                    # drop the local tag and start over")
    }

    Write-Note "creating GitHub release"
    $releaseExists = $false

    # Repo-relative, so a '#' anywhere above the repo root cannot be mistaken
    # for gh's asset-label separator.
    $ghAssets = Get-GhAssetArguments -Assets $Assets

    $notesFile = $null
    $notesArgs = @('--generate-notes')
    if ($Notes) {
        $notesFile = Write-ReleaseNotesFile -TagName $TagName -Notes $Notes
        $notesArgs = @('--notes-file', $notesFile)
    }

    # gh resolves the repo from the git remote of its working directory, so run
    # it there. (--repo takes OWNER/REPO, never a filesystem path.) That working
    # directory is also what the relative asset paths above are resolved against.
    Push-Location $RepoRoot
    try {
        $exit = Invoke-Native -What 'gh release create' -AllowFailure -Command {
            gh release create $TagName @ghAssets --title $TagName @notesArgs
        }

        if ($exit -ne 0) {
            # Which recovery command to use depends on whether the release got
            # created before the failure, so find out rather than guess: a
            # release that exists cannot be created again, and telling someone
            # to retry a command that is guaranteed to fail wastes their time.
            $releaseExists = 0 -eq (Invoke-Native -What 'gh release view' -AllowFailure -Command {
                gh release view $TagName *> $null
            })
        }
    }
    finally { Pop-Location }

    # Kept on failure: the recovery command printed below still needs the file.
    if ($exit -eq 0 -and $notesFile) {
        Remove-Item -LiteralPath $notesFile -Force -ErrorAction SilentlyContinue
    }

    if ($exit -ne 0) {
        $assetList = Format-CommandArguments -Arguments $ghAssets
        $notesList = Format-CommandArguments -Arguments $notesArgs

        $lines = [System.Collections.Generic.List[string]]::new()
        $lines.Add("gh release create failed with exit code $exit.")
        $lines.Add("The tag $TagName is already pushed and the artifacts are built, so")
        $lines.Add('nothing needs redoing - only the upload has to be finished.')
        $lines.Add('')
        $lines.Add("Run from $RepoRoot")
        $lines.Add('')

        if ($releaseExists) {
            $lines.Add("The release $TagName EXISTS - it was created before the failure, so")
            $lines.Add('creating it again will fail. Finish the upload instead:')
            $lines.Add("    gh release upload $TagName $assetList --clobber")
        }
        else {
            $lines.Add('The release was not created. Retry it:')
            $lines.Add("    gh release create $TagName $assetList --title $TagName $notesList")
        }

        $lines.Add('')
        $lines.Add('Common causes: the gh token lost its workflow/repo scope (gh auth refresh),')
        $lines.Add('an asset larger than 2 GB, or a release someone created on the web already.')
        $lines.Add('')
        $lines.Add('To back the whole release out instead:')
        $lines.Add("    gh release delete $TagName --cleanup-tag --yes")
        $lines.Add("    git tag -d $TagName")

        throw ($lines -join "`n")
    }
}

# ---------------------------------------------------------------------------
# Ecosystem seam: VS Code theme (vsce).
#
# The same four functions as the other templates, plus Resolve-BuilderOutput
# and Get-ReleaseArtifacts, which 'artifacts' mode calls. Everything above and
# below is identical across all six.
# ---------------------------------------------------------------------------

function Get-PackageJson {
    $path = Get-RepoPath $VersionFile
    try {
        return Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
    }
    catch {
        throw "$VersionFile is not valid JSON: $($_.Exception.Message)"
    }
}

function Test-NpmScript {
    <# True if package.json declares the named script. #>
    param([Parameter(Mandatory)][string]$Name)

    $pkg = Get-PackageJson
    if (-not $pkg.PSObject.Properties['scripts']) { return $false }
    return [bool]$pkg.scripts.PSObject.Properties[$Name]
}

function Get-ProjectVersion {
    $pkg = Get-PackageJson
    if (-not $pkg.PSObject.Properties['version']) {
        throw "No version field in $VersionFile. Add one."
    }

    $value = "$($pkg.version)".Trim()
    if ($value -notmatch '^\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?$') {
        throw "version in $VersionFile is '$value', which is not x.y.z. Fix it."
    }
    return $value
}

function Set-ProjectVersion {
    <#
        Rewrites only the version line. A ConvertTo-Json round-trip would
        reorder the keys and reformat the whole file - including the
        contributes block - so patch the text in place instead.
    #>
    param(
        [Parameter(Mandatory)][string]$NewVersion,
        [Parameter(Mandatory)][bool]$WhatIf
    )

    $path    = Get-RepoPath $VersionFile
    $text    = Get-Content -LiteralPath $path -Raw
    $pattern = '(?m)^(\s*"version"\s*:\s*")[^"]*(")'

    if ($text -notmatch $pattern) {
        throw "Could not find a version field in $VersionFile to update."
    }

    if ($WhatIf) {
        Write-Note "would set $VersionFile version to $NewVersion"
        return
    }

    $updated = [regex]::Replace($text, $pattern, "`${1}$NewVersion`${2}", 1)
    Set-ManifestText -Path $path -Text $updated
    Write-Note "$VersionFile version set to $NewVersion"

    if (Test-Path -LiteralPath (Join-Path $RepoRoot 'package-lock.json')) {
        Write-Note "package-lock.json still holds the old version; it updates on the next install"
    }
}

function Test-HasDependencies {
    <#
        Most themes are a package.json and some JSON files, with nothing to
        install. Demanding a lockfile from those would fail a release over a
        file that has no reason to exist.

        -RuntimeOnly looks at "dependencies" alone: what vsce would bundle
        into the .vsix, as opposed to what the build needs.
    #>
    param([switch]$RuntimeOnly)

    $pkg    = Get-PackageJson
    $fields = if ($RuntimeOnly) { @('dependencies') } else { @('dependencies', 'devDependencies') }
    foreach ($field in $fields) {
        $prop = $pkg.PSObject.Properties[$field]
        if ($prop -and @($prop.Value.PSObject.Properties).Count -gt 0) { return $true }
    }
    return $false
}

$script:DepsInstalled = $false

function Install-ProjectDependencies {
    <#
        Only runs when package.json declares dependencies. Idempotent via
        $script:DepsInstalled, because `npm ci` deletes and rebuilds
        node_modules, and the test and build steps both call this.
    #>
    param([Parameter(Mandatory)][bool]$WhatIf)

    if ($script:DepsInstalled) { return }
    $script:DepsInstalled = $true

    if (-not (Test-HasDependencies)) {
        Write-Note "no dependencies in $VersionFile - skipping install"
        return
    }

    # npm ci without a lockfile fails with 40 lines of usage text that never
    # says what is actually wrong, so say it here.
    if ($PkgInstallCmd -contains 'ci' -and -not (Test-Path -LiteralPath (Join-Path $RepoRoot 'package-lock.json'))) {
        $msg = ("No package-lock.json, so a clean install is impossible and the build " +
                "would not be reproducible. Run npm install and commit the lockfile, " +
                "or change the install command in the config block above.")
        if ($WhatIf) { Write-Warn "would fail: $msg" } else { throw $msg }
    }

    if ($WhatIf) {
        Write-Note "would run $PkgMgr $($PkgInstallCmd -join ' ')"
        return
    }

    Push-Location $RepoRoot
    try {
        Invoke-Native -What "$PkgMgr $($PkgInstallCmd -join ' ')" -Command {
            & $PkgMgr @PkgInstallCmd
        } | Out-Null
    }
    finally { Pop-Location }
}

function Invoke-ProjectTests {
    param([Parameter(Mandatory)][bool]$WhatIf)

    if (-not (Test-NpmScript 'test')) {
        Write-Note "no 'test' script in $VersionFile - skipping"
        return
    }

    Install-ProjectDependencies -WhatIf:$WhatIf

    if ($WhatIf) { Write-Note "would run $PkgMgr test"; return }

    Push-Location $RepoRoot
    try {
        Invoke-Native -What "$PkgMgr test" -Command { & $PkgMgr test } | Out-Null
    }
    finally { Pop-Location }
}

function Resolve-BuilderOutput {
    <#
        Where the .vsix is written, repo-relative. The main body joins this to
        the repo root for the gitignore and publish checks, so a directory
        outside the repo would produce a path that does not exist.
    #>
    $rel = ConvertTo-RepoRelativePath $OutDir
    if ([System.IO.Path]::IsPathRooted($rel)) {
        throw "-OutDir '$OutDir' is outside the repo. The .vsix must be written inside it."
    }
    return $rel
}

function Get-VsixPath {
    param([Parameter(Mandatory)][string]$ReleaseVersion)
    return Join-Path $OutDir "$ProjectName-$ReleaseVersion.vsix"
}

function Assert-ExtensionManifest {
    <#
        vsce checks most of this itself, but late, and two of its checks are
        y/N prompts rather than errors. A prompt in the middle of a release
        waits for input that never comes. So check here, report every problem
        at once, and only reach vsce when it will not need to ask anything.

        Returns the extra vsce arguments the checks decided on.
    #>
    param([Parameter(Mandatory)][bool]$WhatIf)

    $pkg      = Get-PackageJson
    $problems = [System.Collections.Generic.List[string]]::new()
    $extra    = [System.Collections.Generic.List[string]]::new()

    if (-not $pkg.PSObject.Properties['publisher'] -or -not "$($pkg.publisher)".Trim()) {
        $problems.Add("No publisher in $VersionFile. vsce refuses to package without one.")
    }

    if (-not $pkg.PSObject.Properties['engines'] -or
        -not $pkg.engines.PSObject.Properties['vscode']) {
        $problems.Add("No engines.vscode in $VersionFile, e.g. `"^1.80.0`". vsce refuses to package without one.")
    }

    if ($pkg.PSObject.Properties['name'] -and "$($pkg.name)" -ne $ProjectName) {
        Write-Note "`$ProjectName is '$ProjectName' but $VersionFile name is '$($pkg.name)'; the .vsix uses `$ProjectName"
    }

    # Every theme file a contribution points at. A typo here packages fine and
    # fails only when someone selects the theme in VS Code.
    $themeCount = 0
    if ($pkg.PSObject.Properties['contributes']) {
        foreach ($kind in @('themes', 'iconThemes', 'productIconThemes')) {
            $prop = $pkg.contributes.PSObject.Properties[$kind]
            if (-not $prop) { continue }
            foreach ($entry in @($prop.Value)) {
                $themeCount++
                # Strict mode throws on a missing property, so look before reading.
                $label = if ($entry.PSObject.Properties['label']) { $entry.label }
                         elseif ($entry.PSObject.Properties['id']) { $entry.id }
                         else { "#$themeCount" }
                if (-not $entry.PSObject.Properties['path']) {
                    $problems.Add("contributes.$kind entry '$label' has no path.")
                    continue
                }
                if (-not (Test-Path -LiteralPath (Join-Path $RepoRoot $entry.path))) {
                    $problems.Add("contributes.$kind entry '$label' points at $($entry.path), which does not exist.")
                }
            }
        }
    }
    if ($themeCount -eq 0) {
        $problems.Add("No contributes.themes in $VersionFile, so the .vsix would contain no theme.")
    }

    # vsce asks y/N when there is no license file. It accepts LICENSE,
    # LICENSE.md or LICENSE.txt, or a "SEE LICENSE IN <file>" license field.
    if ($VsceArgs -notcontains '--skip-license') {
        $licenseFile = $null
        if ($pkg.PSObject.Properties['license'] -and "$($pkg.license)" -match '^SEE LICENSE IN (.+)$') {
            $licenseFile = $Matches[1].Trim()
        }
        $found = if ($licenseFile) {
            Test-Path -LiteralPath (Join-Path $RepoRoot $licenseFile)
        }
        else {
            [bool](Get-ChildItem -LiteralPath $RepoRoot -File |
                   Where-Object { $_.Name -match '^licen[sc]e(\.(md|txt))?$' })
        }
        if (-not $found) {
            $problems.Add(("No LICENSE file. vsce stops to ask y/N without one, which hangs " +
                           "the release. Add one, or put '--skip-license' in `$VsceArgs."))
        }
    }

    # Missing repository is also a y/N prompt. It is only a warning in vsce's
    # eyes, so it is only a warning here, and the flag answers it in advance.
    if (-not $pkg.PSObject.Properties['repository']) {
        Write-Warn "No repository in $VersionFile. Relative links in README.md will break on the Marketplace."
        if ($VsceArgs -notcontains '--allow-missing-repository') { $extra.Add('--allow-missing-repository') }
    }

    # vsce runs `npm list --production` to find runtime dependencies. With no
    # node_modules to list, that fails without an error and vsce then packs an
    # EMPTY extension - two manifest files, no package.json, no theme - and
    # reports success. A theme with no runtime dependencies has nothing for
    # that step to find, so turn it off.
    if (-not (Test-HasDependencies -RuntimeOnly) -and
        $VsceArgs -notcontains '--no-dependencies' -and $VsceArgs -notcontains '--dependencies') {
        $extra.Add('--no-dependencies')
    }

    # Without .vscodeignore, vsce packs everything not gitignored - scripts/,
    # CHANGELOG drafts, screenshots - into the .vsix.
    if (-not (Test-Path -LiteralPath (Join-Path $RepoRoot '.vscodeignore'))) {
        Write-Warn "No .vscodeignore. The .vsix will include every file in the repo, scripts/ too."
    }

    if ($problems.Count -gt 0) {
        $msg = "The extension manifest is not ready:`n      " + ($problems -join "`n      ")
        if ($WhatIf) { Write-Warn "would fail: $msg" } else { throw $msg }
    }

    return , $extra.ToArray()
}

function Invoke-ProjectBuild {
    <#
        Returns the directory the .vsix is written to. Always returns it, dry
        run or not, so the packaging step can report where it would have come
        from.
    #>
    param(
        [Parameter(Mandatory)][string]$ReleaseVersion,
        [Parameter(Mandatory)][bool]$WhatIf
    )

    $vsixPath = Get-VsixPath -ReleaseVersion $ReleaseVersion
    $vsixName = Split-Path -Leaf $vsixPath

    # A .vsix for this version has been built, and probably shipped. Rebuilding
    # it under the same number gives a second file with the same name and a
    # different hash.
    if ((Test-Path -LiteralPath $vsixPath) -and -not $Force) {
        $msg = "$vsixName already exists in $OutDir. Bump the version in $VersionFile, or re-run with -Force to replace it."
        if ($WhatIf) { Write-Warn "would fail: $msg" } else { throw $msg }
    }

    $extraArgs = Assert-ExtensionManifest -WhatIf:$WhatIf

    Install-ProjectDependencies -WhatIf:$WhatIf

    # --yes so npx never asks to download vsce. When @vscode/vsce is a
    # devDependency, npx uses that pinned copy; otherwise it fetches the latest.
    $vsceArgList = @('--yes', '@vscode/vsce', 'package', '--out', $vsixPath) + $extraArgs + $VsceArgs

    if ($WhatIf) {
        Write-Note "would run npx $(($vsceArgList | Select-Object -Skip 1) -join ' ')"
        Write-Note "would produce $vsixPath"
        return $OutDir
    }

    if (-not (Test-Path -LiteralPath $OutDir)) {
        New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
    }

    # Delete the old file and its sidecar first, so a failed build cannot
    # leave last run's .vsix in place to be uploaded under this version.
    foreach ($stale in @($vsixPath, "$vsixPath.sha256")) {
        if (Test-Path -LiteralPath $stale) { Remove-Item -LiteralPath $stale -Force }
    }

    Push-Location $RepoRoot
    try {
        # vsce runs the vscode:prepublish script on its own if there is one.
        Invoke-Native -What 'vsce package' -Command { & npx @vsceArgList } | Out-Null
    }
    finally { Pop-Location }

    if (-not (Test-Path -LiteralPath $vsixPath)) {
        throw "vsce reported success but wrote no $vsixName in $OutDir."
    }

    Assert-VsixContents -VsixPath $vsixPath

    return $OutDir
}

function Assert-VsixContents {
    <#
        vsce can report success and still write a .vsix with no extension in
        it (see the --no-dependencies note above). An empty .vsix installs
        without complaint and shows no theme, so open it and check that
        package.json and every contributed theme file are inside.
    #>
    param([Parameter(Mandatory)][string]$VsixPath)

    Add-Type -AssemblyName System.IO.Compression.FileSystem

    $zip = [System.IO.Compression.ZipFile]::OpenRead($VsixPath)
    try {
        $entries = @($zip.Entries | ForEach-Object { $_.FullName })
    }
    finally { $zip.Dispose() }

    $required = @('package.json')
    $pkg = Get-PackageJson
    if ($pkg.PSObject.Properties['contributes']) {
        foreach ($kind in @('themes', 'iconThemes', 'productIconThemes')) {
            $prop = $pkg.contributes.PSObject.Properties[$kind]
            if (-not $prop) { continue }
            foreach ($entry in @($prop.Value)) {
                if ($entry.PSObject.Properties['path']) {
                    $required += ($entry.path -replace '\\', '/' -replace '^\./', '')
                }
            }
        }
    }

    # vsce puts the extension under extension/ inside the archive.
    $missing = @($required | Where-Object { $entries -notcontains "extension/$_" })
    if ($missing.Count -gt 0) {
        throw ("$(Split-Path -Leaf $VsixPath) is missing files it must contain:`n      " +
               ($missing -join "`n      ") + "`n" +
               "Check .vscodeignore, and run 'npx @vscode/vsce ls' to see what vsce packs.")
    }

    Write-Note "$(Split-Path -Leaf $VsixPath) contains package.json and $($required.Count - 1) theme file(s)"
}

function Get-ReleaseArtifacts {
    <#
        Only 'artifacts' mode calls this. The build writes exactly one file
        under a name this script chose, so the asset is that file - nothing is
        swept up by pattern, and older .vsix files in the same directory stay
        where they are.
    #>
    param(
        [Parameter(Mandatory)][string]$BuildOutput,
        [Parameter(Mandatory)][string]$ReleaseVersion,
        [Parameter(Mandatory)][bool]$WhatIf
    )

    $vsixPath = Get-VsixPath -ReleaseVersion $ReleaseVersion

    if (-not $WhatIf -and -not (Test-Path -LiteralPath $vsixPath)) {
        throw "No $(Split-Path -Leaf $vsixPath) in $BuildOutput to upload."
    }

    return @($vsixPath)
}

# ---------------------------------------------------------------------------
# Main. Identical in every release.ps1 template. The nine steps below are the
# whole release, and they run in this order in every repo regardless of
# language - only the four seam functions above differ.
# ---------------------------------------------------------------------------

# -Publish is -Tag plus the remote half.
if ($Publish) { $Tag = $true }

# -Version writes and -Publish reads, and never in the same run. The bump has to
# be committed before the tag, and a script that wrote it and then tagged would
# dirty its own tree and only find out after the whole build.
if ($Version -and $Tag) {
    throw ("-Version cannot be combined with -Tag or -Publish. It writes files that have " +
           "to be committed first:`n" +
           "    .\scripts\release.ps1 -Version $Version -Apply`n" +
           "    git commit -am `"Release $Version.`"`n" +
           "    git push origin HEAD`n" +
           "    .\scripts\release.ps1 -Publish -Apply")
}

if ($isDryRun) {
    Write-Host ""
    Write-Warn "DRY RUN - nothing will be built, written, tagged or published."
    Write-Warn "Re-run the same command with -Apply to do it for real."
}

# --- prepare (-Version only) -----------------------------------------------

if ($Version) {
    Write-Step "Prepare $Version"

    # Worked out before anything is written, so a problem with the changelog
    # stops here and leaves the manifest as it was.
    $rolledChangelog = Get-RolledChangelog -NewVersion $Version -Soft:$isDryRun

    Set-ProjectVersion -NewVersion $Version -WhatIf:$isDryRun

    if ($rolledChangelog) {
        if ($isDryRun) {
            Write-Note "would roll Unreleased in $ChangelogFile into a $Version section"
        }
        else {
            Set-ManifestText -Path (Join-Path $RepoRoot $ChangelogFile) -Text $rolledChangelog
            Write-Note "$ChangelogFile rolled into a $Version section"
        }
    }

    Write-Host ""
    if ($isDryRun) {
        Write-Warn "Dry run complete. Nothing was changed."
        Write-Warn "Add -Apply to the same command to run it for real."
    }
    else {
        Write-Step "Next"
        Write-Note "git commit -am `"Release $Version.`""
        Write-Note "git push origin HEAD"
        Write-Note ".\scripts\release.ps1 -Publish          # rehearse"
        Write-Note ".\scripts\release.ps1 -Publish -Apply   # do it"
    }
    Write-Host ""
    return
}

# --- 1. version ------------------------------------------------------------

Write-Step "Version"
$releaseVersion = Get-ProjectVersion
Write-Note "$releaseVersion (from $VersionFile)"

$tagName = "v$releaseVersion"
$zipName = "$ProjectName-$releaseVersion.zip"
$zipPath = Join-Path $OutDir $zipName

if ($PackageMode -eq 'zip') {
    # A version already in the artifact directory has been built, and probably
    # shipped. Rebuilding it under the same number produces a second artifact
    # with the same name and a different hash, which is the one thing a release
    # number exists to prevent.
    if ((Test-Path -LiteralPath $zipPath) -and -not $Force) {
        $msg = "$zipName already exists in $OutDir. Bump the version in $VersionFile, or re-run with -Force to replace it."
        if ($isDryRun) { Write-Warn "would fail: $msg" } else { throw $msg }
    }
}
else {
    # In artifacts mode the build output directory is wiped and rebuilt every
    # run, so there is no stale-artifact check to make here. The tag check in
    # step 7 is what stops a version being released twice.
}

# --- 2. preflight ----------------------------------------------------------

Write-Step "Preflight"

# Checked here rather than at the packaging step, which is eight minutes and a
# full build later. A typo ('artifacts ', 'zips') would otherwise fall through
# to the else branch and fail on a function that does not exist, and setting
# 'artifacts' in a template that has no Get-ReleaseArtifacts fails the same
# cryptic way.
if ($PackageMode -notin @('zip', 'artifacts')) {
    throw "`$PackageMode is '$PackageMode'. It must be 'zip' or 'artifacts'."
}
if ($PackageMode -eq 'artifacts' -and -not (Get-Command Get-ReleaseArtifacts -ErrorAction SilentlyContinue)) {
    throw ("`$PackageMode is 'artifacts', but this template defines no Get-ReleaseArtifacts. " +
           "Either set it to 'zip', or copy that function from the electron template - " +
           "artifacts mode needs it to decide which of the build's files are release assets.")
}

# Where artifacts land differs by mode, but either way it must be ignored.
$artifactDir = if ($PackageMode -eq 'zip') { $OutDir } else { Join-Path $RepoRoot (Resolve-BuilderOutput) }
Assert-ArtifactDirIgnored -Paths @($artifactDir) -Soft:($isDryRun -or -not $Tag)

# Only a zip carries $ExtraPayload. In artifacts mode nothing in it ships, so
# requiring it to exist would only demand files the release never uses.
if ($PackageMode -eq 'zip') {
    Assert-ExtraPayload
}
elseif (@($ExtraPayload).Count -gt 0) {
    Write-Note "`$ExtraPayload ignored in artifacts mode ($(@($ExtraPayload).Count) entries)"
}

# Fatal only when a tag is being created. A plain local build names no release,
# so a changelog that is behind is worth a warning there and nothing more.
$releaseNotes = Get-ChangelogNotes -ReleaseVersion $releaseVersion -Soft:($isDryRun -or -not $Tag)

if ($Publish) {
    Assert-PublishReady -Soft:$isDryRun -ArtifactDir $artifactDir
}
else {
    Write-Note "remote checks skipped (no -Publish)"
}

# --- 3. tests --------------------------------------------------------------

Write-Step "Tests"
if ($SkipTests) {
    Write-Warn "skipped (-SkipTests). Do not do this for a real release."
}
else {
    Invoke-ProjectTests -WhatIf:$isDryRun
}

# --- 4. build --------------------------------------------------------------

Write-Step "Build"
$buildOutput = Invoke-ProjectBuild -ReleaseVersion $releaseVersion -WhatIf:$isDryRun

# --- 5/6. stage + package --------------------------------------------------

Write-Step "Packaging"

# Two shapes of release, chosen by $PackageMode in the config block.
#
#   'zip'       The build produced a directory of files. Stage it with
#               $ExtraPayload and compress the result into one archive.
#
#   'artifacts' The build already produced finished, individually shippable
#               files - an installer, say. Re-zipping those would only force
#               the user to unpack an installer before running it, so they are
#               uploaded as they are.
#
# Either way the step ends with $assets holding everything to attach to the
# release, each file paired with a .sha256 sidecar.

if ($PackageMode -eq 'zip') {
    if ($isDryRun) {
        Write-Note "would package $buildOutput"
        foreach ($e in $ExtraPayload) { Write-Note "  + $e" }
        Write-Note "would write $zipPath and $zipName.sha256"
    }
    else {
        if (-not (Test-Path -LiteralPath $OutDir)) {
            New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
        }

        $staging = New-StagingTree -BuildOutput $buildOutput
        try {
            New-ReleaseZip -SourceDir $staging -ZipPath $zipPath
        }
        finally {
            Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
        }

        New-ChecksumSidecar -FilePath $zipPath | Out-Null
    }

    $assets = @($zipPath, "$zipPath.sha256")
}
else {
    $artifacts = Get-ReleaseArtifacts -BuildOutput $buildOutput `
                                      -ReleaseVersion $releaseVersion -WhatIf:$isDryRun

    if ($isDryRun) {
        foreach ($a in $artifacts) { Write-Note "would upload $(Split-Path -Leaf $a) and its .sha256" }
        $assets = @($artifacts | ForEach-Object { $_; "$_.sha256" })
    }
    else {
        $assets = [System.Collections.Generic.List[string]]::new()
        foreach ($artifact in $artifacts) {
            New-ChecksumSidecar -FilePath $artifact | Out-Null
            $assets.Add($artifact)
            $assets.Add("$artifact.sha256")
        }
        $assets = $assets.ToArray()
    }
}

# --- 7. tag ----------------------------------------------------------------

if ($Tag) {
    Write-Step "Tagging"
    New-ReleaseTag -TagName $tagName -WhatIf:$isDryRun
}

# --- 8. publish ------------------------------------------------------------

if ($Publish) {
    Write-Step "Publishing"
    Publish-Release -TagName $tagName -Assets $assets -Notes $releaseNotes -WhatIf:$isDryRun
}

# --- 9. done ---------------------------------------------------------------

Write-Host ""
Write-Step "Done"

if ($isDryRun) {
    Write-Warn "Dry run complete. Nothing was changed."
    Write-Warn "Add -Apply to the same command to run it for real."
}
elseif ($Publish) {
    Write-Note "Release $tagName is live with the zip attached."
    Write-Note "  gh release view $tagName --web"
}
elseif ($Tag) {
    $quoted = ($assets | ForEach-Object { "`"$_`"" }) -join ' '
    $notesFlag = '--generate-notes'
    if ($releaseNotes) {
        $notesPath = Write-ReleaseNotesFile -TagName $tagName -Notes $releaseNotes
        $notesFlag = "--notes-file `"$notesPath`""
    }
    Write-Note "Tag created locally. Push and publish when ready:"
    Write-Note "  git push origin $tagName"
    Write-Note "  gh release create $tagName $quoted $notesFlag"
    Write-Note "Or re-run with -Publish next time to do both."
}
else {
    Write-Note "Artifact built. Add -Tag to tag it, or -Publish to release it."
}
Write-Host ""
