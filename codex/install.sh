#!/usr/bin/env bash
set -euo pipefail

codex_dotfiles=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
skills_dir=${1:-"$HOME/.agents/skills"}
skills=(dft reporting)

for skill in "${skills[@]}"; do
    source_dir="$codex_dotfiles/skills/$skill"
    destination="$skills_dir/$skill"
    if [[ -L "$destination" && "$destination" -ef "$source_dir" ]]; then
        continue
    fi
    if [[ -e "$destination" || -L "$destination" ]]; then
        printf 'Existing skill at %s. Move it before installing.\n' "$destination" >&2
        exit 1
    fi
done

mkdir -p -- "$skills_dir"
for skill in "${skills[@]}"; do
    source_dir="$codex_dotfiles/skills/$skill"
    destination="$skills_dir/$skill"
    if [[ -L "$destination" && "$destination" -ef "$source_dir" ]]; then
        continue
    fi
    ln -sT -- "$source_dir" "$destination"
    printf 'Linked %s\n' "$destination"
done
