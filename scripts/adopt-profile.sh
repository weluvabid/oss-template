#!/bin/sh
set -eu

usage() {
  cat <<'EOF'
Usage:
  sh scripts/adopt-profile.sh [--dry-run] [--list] [profile ...]

Adopt optional tooling profiles into the current Git repository.
Existing files are never overwritten.
EOF
}

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
template_root=$(CDPATH= cd -- "$script_dir/.." && pwd)

dry_run=0
list_only=0
profiles=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --dry-run) dry_run=1 ;;
    --list) list_only=1 ;;
    -h|--help) usage; exit 0 ;;
    -*)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
    *)
      profiles="${profiles}${profiles:+
}$1"
      ;;
  esac
  shift
done

if [ "$list_only" -eq 1 ]; then
  printf '%s\n' "Available profiles:"
  for manifest in "$template_root"/profiles/*/manifest.txt; do
    [ -f "$manifest" ] || continue
    profile=$(basename "$(dirname "$manifest")")
    printf '  %s\n' "$profile"
  done
  exit 0
fi

if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  echo "Run this command from inside the target Git repository." >&2
  exit 1
fi

target_root=$(git rev-parse --show-toplevel)

if [ -z "$profiles" ]; then
  printf '%s\n' "Available profiles:"
  for manifest in "$template_root"/profiles/*/manifest.txt; do
    [ -f "$manifest" ] || continue
    profile=$(basename "$(dirname "$manifest")")
    printf '  %s\n' "$profile"
  done
  printf '\nEnter profile names separated by spaces: '
  IFS= read -r selected
  profiles=$(printf '%s' "$selected" | tr ' ' '\n')
fi

if [ -z "$profiles" ]; then
  echo "No profiles selected; nothing to do."
  exit 0
fi

# Validate all selections before performing any filesystem changes.
printf '%s\n' "$profiles" | while IFS= read -r profile; do
  [ -n "$profile" ] || continue
  case "$profile" in
    *[!a-z0-9-]*)
      echo "Invalid profile name: $profile" >&2
      exit 2
      ;;
  esac
  if [ ! -f "$template_root/profiles/$profile/manifest.txt" ]; then
    echo "Unknown profile: $profile" >&2
    exit 2
  fi
done

printf '\nProfile adoption plan:\n'
for profile in $profiles; do
  manifest="$template_root/profiles/$profile/manifest.txt"
  printf '\n[%s]\n' "$profile"
  while IFS= read -r relative_path || [ -n "$relative_path" ]; do
    case "$relative_path" in ''|\#*) continue ;; esac
    case "$relative_path" in
      /*|../*|*/../*|*/..)
        echo "Unsafe path in $manifest: $relative_path" >&2
        exit 1
        ;;
    esac
    source_file="$template_root/profiles/$profile/$relative_path"
    if [ ! -f "$source_file" ]; then
      echo "Missing profile file: $source_file" >&2
      exit 1
    fi
    if [ -e "$target_root/$relative_path" ]; then
      printf '  SKIP (already exists): %s\n' "$relative_path"
    else
      printf '  ADD: %s\n' "$relative_path"
    fi
  done < "$manifest"
done

if [ "$dry_run" -eq 1 ]; then
  printf '\nDry run complete; no files were changed.\n'
  exit 0
fi

printf '\nProceed with non-conflicting files? [y/N] '
IFS= read -r answer
case "$answer" in
  y|Y|yes|YES) ;;
  *) echo "Cancelled; no files were changed."; exit 0 ;;
esac

added=0
skipped=0
for profile in $profiles; do
  manifest="$template_root/profiles/$profile/manifest.txt"
  while IFS= read -r relative_path || [ -n "$relative_path" ]; do
    case "$relative_path" in ''|\#*) continue ;; esac
    source_file="$template_root/profiles/$profile/$relative_path"
    destination="$target_root/$relative_path"
    if [ -e "$destination" ]; then
      skipped=$((skipped + 1))
      continue
    fi
    mkdir -p "$(dirname "$destination")"
    cp -p "$source_file" "$destination"
    added=$((added + 1))
    printf 'Added: %s\n' "$relative_path"
  done < "$manifest"
done

printf '\nAdoption complete: %s added, %s skipped due to existing files.\n' "$added" "$skipped"
printf '%s\n' "Review each profile README for dependencies and package-script changes."
