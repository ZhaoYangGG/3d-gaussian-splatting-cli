#!/bin/zsh
set -euo pipefail

script_dir="${0:A:h}"
root_dir="${script_dir:h}"
colmap_bin="$root_dir/COLMAP/bin/colmap"
source "$script_dir/dataset-utils.sh"

if (( $# < 2 || $# > 3 )); then
  print -u2 "Usage: $0 PROJECT_NAME LICHTFELD_OUTPUT_PATH [--replace]"
  exit 2
fi

project_name="$1"
selected_path="$2"
replace_mode="${3:-}"
project_dir="$root_dir/projects/$project_name"
pointer_file="$project_dir/.dataset-path"

if [[ "$replace_mode" != "" && "$replace_mode" != "--replace" ]]; then
  print -u2 "The optional third argument must be --replace."
  exit 2
fi
if [[ ! -d "$project_dir" ]]; then
  print -u2 "Project not found: $project_dir"
  exit 1
fi
if [[ ! -d "$selected_path" ]]; then
  print -u2 "LichtFeld output path not found: $selected_path"
  exit 1
fi

if ! dataset_dir="$(resolve_lichtfeld_pinhole_dataset "$selected_path")"; then
  print -u2 "No training-ready Pinhole COLMAP dataset was found under: $selected_path"
  print -u2 "Expected either colmap/pinhole/{images,sparse}, colmap/{images,sparse}, or {images,sparse}."
  exit 1
fi

image_count="$(count_dataset_images "$dataset_dir")"
if [[ "$image_count" != <-> || "$image_count" -eq 0 ]]; then
  print -u2 "The detected dataset has no supported training images: $dataset_dir/images"
  exit 1
fi

camera_models="$(dataset_camera_models "$dataset_dir" "$colmap_bin")" || {
  print -u2 "Could not inspect the COLMAP camera models in: $dataset_dir"
  exit 1
}

unsupported_camera=""
for camera_model in ${(f)camera_models}; do
  case "$camera_model" in
    EQUIRECTANGULAR|*FISHEYE*)
      unsupported_camera="$camera_model"
      break
      ;;
  esac
done

if [[ -n "$unsupported_camera" ]]; then
  print -u2 "The selected dataset uses a native panoramic or fisheye camera model: ${(j:, :)${(f)camera_models}}"
  print -u2 "Select the plugin's Pinhole training output instead of Native."
  exit 1
fi

if [[ -f "$pointer_file" && "$replace_mode" != "--replace" ]]; then
  existing_dataset="$(resolve_project_dataset "$project_dir" 2>/dev/null || true)"
  if [[ "$existing_dataset" == "$dataset_dir" ]]; then
    print "LichtFeld 360 dataset is already linked: $dataset_dir"
    exit 0
  fi
  print -u2 "This project already has a linked dataset: ${existing_dataset:-unknown}"
  print -u2 "Run again with --replace to change only the dataset link. Existing images and outputs will not be deleted."
  exit 1
fi

/usr/bin/printf '%s\n' "$dataset_dir" > "$pointer_file"

print "LichtFeld 360 Pinhole dataset linked successfully."
print "  Project: $project_name"
print "  Dataset: $dataset_dir"
print "  Camera models: ${(j:, :)${(f)camera_models}}"
print "  Training images: $image_count"
print "You can now select any installed trainer from the main CLI."
