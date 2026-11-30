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

# Install individual pets without replacing a user's own collection.
codex_pets_dir="${CODEX_HOME:-$HOME/.codex}/pets"
mkdir -p -- "$codex_pets_dir"
# Remove only links created by the old bundled collection; keep user-owned pets.
for old_pet in aethercore aethermite aetherwing aureo; do
    target="$codex_pets_dir/$old_pet"
    if [[ -L "$target" && "$(readlink -- "$target")" == "$repo/.codex/pets/$old_pet" ]]; then
        unlink -- "$target"
        echo "Removed old pet link $target"
    fi
done
for source_pet in "$repo"/.codex/pets/*/; do
    [[ -f "$source_pet/pet.json" ]] || continue
    source_pet=${source_pet%/}
    target="$codex_pets_dir/${source_pet##*/}"
    if [[ -L "$target" && "$(readlink -f -- "$target")" == "$source_pet" ]]; then
        continue
    fi
    if [[ -e "$target" || -L "$target" ]]; then
        echo "Keeping existing pet: $target"
        continue
    fi
    ln -s -- "$source_pet" "$target"
    echo "Linked pet $target"
done
