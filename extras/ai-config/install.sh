#!/usr/bin/env bash
# Link only portable configuration files; keep authentication and session data local.
set -euo pipefail
repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
for file in .codex/config.toml .codex/scripts/statusline.py .claude/settings.json .claude/scripts/statusline.sh; do
    source_file="$repo/$file"
    target="$HOME/$file"
    mkdir -p -- "$(dirname -- "$target")"
    if [[ -L "$target" && "$(readlink -f -- "$target")" == "$source_file" ]]; then
        continue
    fi
    if [[ -e "$target" || -L "$target" ]]; then
        backup="$target.backup.$(date +%Y%m%d%H%M%S)"
        if [[ -e "$backup" || -L "$backup" ]]; then
            echo "Backup already exists: $backup" >&2
            exit 1
        fi
        mv -- "$target" "$backup"
        echo "Backed up $target to $backup"
    fi
    ln -s -- "$source_file" "$target"
    echo "Linked $target"
done
