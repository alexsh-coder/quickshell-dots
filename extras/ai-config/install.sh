#!/usr/bin/env bash
# Link only portable configuration files; keep authentication and session data local.
set -euo pipefail
repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
for file in .codex/scripts/statusline.py .claude/settings.json .claude/scripts/statusline.sh; do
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

# Codex writes its model, reasoning effort and pet choices into config.toml, so it is a
# local copy seeded from the repo template. Existing files are never overwritten.
codex_config="$HOME/.codex/config.toml"
if [[ -L "$codex_config" && "$(readlink -f -- "$codex_config")" == "$repo/.codex/config.toml" ]]; then
    unlink -- "$codex_config"
    cp -- "$repo/.codex/config.toml" "$codex_config"
    echo "Replaced symlink with local copy $codex_config (re-add your model and pet settings)"
elif [[ ! -e "$codex_config" ]]; then
    mkdir -p -- "$(dirname -- "$codex_config")"
    cp -- "$repo/.codex/config.toml" "$codex_config"
    echo "Created $codex_config"
fi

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
