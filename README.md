# Boreal

Nord UI colors with VS Code Dark+ syntax highlighting (green comments, yellow functions,
teal types). Works in VS Code and VSCodium.

## Variants

| Theme | Editor background | UI source |
|---|---|---|
| Boreal | `#272a30` | Nord Palette — Nord Aurora |
| Boreal Darker | `#252932` | Nord Palette — Nord Aurora Darker |
| Boreal Wave | `#212121` | Nord Wave |

All three variants share one syntax file: `themes/boreal-syntax.json`. Each variant loads it
with `"include"`. To change syntax colors, edit that one file.

## Try it without installing

```bash
code --extensionDevelopmentPath="$PWD"
codium --extensionDevelopmentPath="$PWD"
```

Then pick a theme: `Ctrl+K Ctrl+T`.

## Package and install

```bash
npx @vscode/vsce package
code --install-extension boreal-0.1.0.vsix
codium --install-extension boreal-0.1.0.vsix
```

## Credits

- UI colors for Boreal and Boreal Darker: [Nord Palette](https://github.com/AvetisDN/nord-palette)
  by AvetisDN (MIT).
- UI colors for Boreal Wave: [Nord Wave](https://github.com/DimitrisNL/nord-wave) by Dimitrios Lytras.
- Syntax colors: Dark+ and Dark (Visual Studio) from
  [VS Code](https://github.com/microsoft/vscode/tree/main/extensions/theme-defaults)
  by Microsoft (MIT).
- Palette: [Nord](https://www.nordtheme.com) by Arctic Ice Studio (MIT).
