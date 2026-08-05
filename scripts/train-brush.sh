#!/bin/zsh
set -euo pipefail

script_dir="${0:A:h}"
root_dir="${script_dir:h}"
brush_bin="$root_dir/Brush/brush"
source "$script_dir/dataset-utils.sh"

if (( $# < 1 || $# > 2 )); then
  print -u2 "Usage: $0 PROJECT_NAME [TRAINING_STEPS=30000]"
  exit 2
fi

project_name="$1"
steps="${2:-30000}"
project_dir="$root_dir/projects/$project_name"
dataset_dir="$(resolve_project_dataset "$project_dir")" || {
  print -u2 "Could not resolve the project's training dataset."
  exit 1
}
export_dir="$project_dir/output/Brush"

if [[ ! "$steps" =~ '^[1-9][0-9]*$' ]]; then
  print -u2 "Training steps must be a positive integer."
  exit 2
fi
if [[ ! -x "$brush_bin" ]]; then
  print -u2 "Brush not found: $brush_bin"
  exit 1
fi
if ! dataset_has_colmap_model "$dataset_dir"; then
  print -u2 "Training-ready COLMAP dataset not found: $dataset_dir"
  print -u2 "Run COLMAP for a standard project or link a LichtFeld 360 Pinhole dataset from ./3dgs."
  exit 1
fi

mkdir -p "$export_dir"
(
  cd "$export_dir"
  "$brush_bin" "$dataset_dir" \
    --with-viewer \
    --total-steps "$steps" \
    --export-path "$export_dir" \
    --export-name 'model_{iter}.ply'
)
