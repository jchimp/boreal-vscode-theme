# Boreal

A dark theme for VS Code and VSCodium. The UI uses cool Nord blue-greys. The code uses the  
familiar Dark+ syntax colors: green comments, yellow functions, teal types. 

You can find a matching theme for **Orca** ([jchimp/boreal-orca-theme](https://github.com/jchimp/boreal-orca-theme))

![Boreal theme in VS Code](images/boreal.png)

## Variants

Three variants share the same syntax colors. Only the UI colors change.

| Theme | Editor background | UI colors from |
|---|---|---|
| Boreal | `#272a30` | [Nord Palette](https://github.com/AvetisDN/nord-palette) (Nord Aurora) |
| Boreal Darker | `#252932` | [Nord Palette](https://github.com/AvetisDN/nord-palette) (Nord Aurora Darker) |
| Boreal Wave | `#212121` | [Nord Wave](https://github.com/DimitrisNL/nord-wave) |

### Boreal Darker

![Boreal Darker theme in VS Code](images/boreal-darker.png)

### Boreal Wave

![Boreal Wave theme in VS Code](images/boreal-wave.png)

## Install

Boreal is not on the VS Code Marketplace or Open VSX. Install it from a GitHub release.

1. Download `boreal-<version>.vsix` from the
   [latest release](https://github.com/jchimp/boreal-vscode-theme/releases/latest).
2. Install it:

   ```bash
   code --install-extension boreal-0.1.0.vsix
   codium --install-extension boreal-0.1.0.vsix
   ```

   Or, in the editor: Extensions view, `...` menu, **Install from VSIX...**.
3. Select the theme: `Ctrl+K Ctrl+T` (`Cmd+K Cmd+T` on macOS), then pick **Boreal**,
   **Boreal Darker** or **Boreal Wave**.

Each release also has a `.sha256` file. To check the download, compare its hash with the output
of `sha256sum boreal-0.1.0.vsix` (Linux, macOS: `shasum -a 256`) or
`Get-FileHash boreal-0.1.0.vsix` (PowerShell).

## Build from source

```bash
git clone https://github.com/jchimp/boreal-vscode-theme.git
cd boreal-vscode-theme

# Try it without installing: opens a new window with the themes loaded.
code --extensionDevelopmentPath="$PWD"

# Package and install.
npx @vscode/vsce package
code --install-extension boreal-0.1.0.vsix
```

## Change the colors

- **Syntax colors** are in one file, [themes/boreal-syntax.json](themes/boreal-syntax.json).
  Each variant loads it with `"include"`, so one edit changes all three.
- **UI colors** are in the variant files in [themes/](themes/).
- [tools/theme-preview.html](tools/theme-preview.html) is a browser page that shows a mock
  VS Code window. You can load a variant, edit its colors and export the result. See
  [tools/README.md](tools/README.md).

## Credits

- UI colors for Boreal and Boreal Darker: [Nord Palette](https://github.com/AvetisDN/nord-palette)
  by AvetisDN (MIT).
- UI colors for Boreal Wave: [Nord Wave](https://github.com/DimitrisNL/nord-wave) by Dimitrios Lytras.
- Syntax colors: Dark+ and Dark (Visual Studio) from
  [VS Code](https://github.com/microsoft/vscode/tree/main/extensions/theme-defaults)
  by Microsoft (MIT).
- Palette: [Nord](https://www.nordtheme.com) by Arctic Ice Studio (MIT).

## License

[MIT](LICENSE)
