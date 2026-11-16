"""Generate Boreal theme files: Nord UI colors + VS Code Dark+ syntax.

Overwrites everything in themes/, including hand edits. Use --dry-run first.
"""

import argparse
import json
from pathlib import Path

DRY_RUN = False


def load(path: Path) -> dict:
    """Load a JSON theme file.

    Args:
        path: Theme file path.

    Returns:
        Parsed JSON object.
    """
    return json.loads(path.read_text(encoding="utf-8"))


def write(path: Path, data: dict) -> None:
    """Write a JSON theme file with stable formatting.

    Args:
        path: Output path.
        data: Theme object.
    """
    text = json.dumps(data, indent=2, ensure_ascii=False) + "\n"
    if DRY_RUN:
        state = "overwrite" if path.exists() else "create"
        print(f"[dry-run] would {state} {path} ({len(text)} bytes)")
        return
    path.write_text(text, encoding="utf-8")
    print(f"wrote {path}")


def main(root: Path) -> None:
    """Build the syntax file and the three UI variants.

    Args:
        root: Repo root (contains reference/).
    """
    ref = root / "reference"
    defaults = ref / "theme-defaults" / "themes"
    dark_vs = load(defaults / "dark_vs.json")
    dark_plus = load(defaults / "dark_plus.json")

    # dark_plus "include"s dark_vs: base rules load first, Dark+ rules after so they win.
    semantic = {**dark_vs.get("semanticTokenColors", {}), **dark_plus.get("semanticTokenColors", {})}
    syntax = {
        "$schema": "vscode://schemas/color-theme",
        "name": "Boreal Syntax (Dark+)",
        "semanticHighlighting": True,
        "semanticTokenColors": semantic,
        "tokenColors": dark_vs["tokenColors"] + dark_plus["tokenColors"],
    }

    out = root / "themes"
    if not DRY_RUN:
        out.mkdir(exist_ok=True)
    write(out / "boreal-syntax.json", syntax)

    variants = {
        "boreal-color-theme.json": (
            "Boreal",
            ref / "avetis.nord-palette-0.1.0" / "themes" / "nord-aurora.json",
        ),
        "boreal-darker-color-theme.json": (
            "Boreal Darker",
            ref / "avetis.nord-palette-0.1.0" / "themes" / "nord-darker.json",
        ),
        "boreal-wave-color-theme.json": (
            "Boreal Wave",
            ref / "dnlytras.nord-wave-0.3.5" / "themes" / "Nord Wave-color-theme.json",
        ),
    }
    # Only the UI "colors" block is taken; source tokenColors would override Dark+ syntax.
    for filename, (name, src) in variants.items():
        theme = {
            "$schema": "vscode://schemas/color-theme",
            "name": name,
            "type": "dark",
            "include": "./boreal-syntax.json",
            "colors": load(src)["colors"],
        }
        write(out / filename, theme)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--root",
        type=Path,
        default=Path(__file__).resolve().parent.parent,
        help="Repo root that contains reference/ (default: parent of tools/).",
    )
    parser.add_argument(
        "--dry-run", action="store_true", help="Show what would be written; write nothing."
    )
    args = parser.parse_args()
    DRY_RUN = args.dry_run
    main(args.root)
