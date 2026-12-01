#!/usr/bin/env python3
"""Integra Shellby con Claude Code en ~/.claude/settings.json.

- statusLine → `shellbyctl hud` (sustituye a claude-hud; la línea anterior queda en la copia).
- hooks      → `shellbyctl hook <Evento>` para conocer el estado de cada sesión.
  Los hooks no hacen nada fuera de Shellby (salen al instante si no existe SHELLBY_TAB_ID).

Conserva el resto de settings y los hooks que ya tengas.
Uso: install-claude-integration.py <ruta a shellbyctl> [--uninstall]
"""
import json
import os
import shutil
import sys
import time

SETTINGS = os.path.expanduser("~/.claude/settings.json")
EVENTS = ["SessionStart", "UserPromptSubmit", "PostToolUse", "PermissionRequest",
          "Notification", "Stop", "SessionEnd"]
MARK = "shellbyctl"


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    ctl = os.path.expanduser(sys.argv[1])
    uninstall = "--uninstall" in sys.argv

    with open(SETTINGS) as f:
        data = json.load(f)

    backup = f"{SETTINGS}.bak-shellby-{time.strftime('%Y%m%d-%H%M%S')}"
    shutil.copy2(SETTINGS, backup)

    hooks = data.setdefault("hooks", {})
    # Quitamos entradas previas de Shellby para que el script sea idempotente.
    for event in list(hooks.keys()):
        groups = []
        for group in hooks[event]:
            kept = [h for h in group.get("hooks", []) if MARK not in h.get("command", "")]
            if kept:
                group["hooks"] = kept
                groups.append(group)
        if groups:
            hooks[event] = groups
        else:
            del hooks[event]

    if not uninstall:
        for event in EVENTS:
            entry = {"hooks": [{"type": "command", "command": f"{ctl} hook {event}", "timeout": 5}]}
            if event in ("PostToolUse", "PermissionRequest"):
                entry["matcher"] = "*"
            hooks.setdefault(event, []).append(entry)

        previous = data.get("statusLine")
        if previous and MARK not in previous.get("command", ""):
            data["shellbyPreviousStatusLine"] = previous
        data["statusLine"] = {"type": "command", "command": f"{ctl} hud", "padding": 0}
    else:
        if "shellbyPreviousStatusLine" in data:
            data["statusLine"] = data.pop("shellbyPreviousStatusLine")

    if not hooks:
        data.pop("hooks", None)

    tmp = SETTINGS + ".tmp"
    with open(tmp, "w") as f:
        json.dump(data, f, indent=2, ensure_ascii=False)
        f.write("\n")
    os.replace(tmp, SETTINGS)

    print(f"✓ {'Desinstalado' if uninstall else 'Instalado'} en {SETTINGS}")
    print(f"  copia de seguridad: {backup}")


if __name__ == "__main__":
    main()
