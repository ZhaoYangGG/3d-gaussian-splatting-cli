#!/bin/zsh
set -euo pipefail

script_dir="${0:A:h}"
root_dir="${script_dir:h}"
colmap_bin="$root_dir/COLMAP/bin/colmap"

if (( $# < 1 || $# > 2 )); then
  print -u2 "Usage: $0 PROJECT_NAME [individual|video]"
  exit 2
fi

project_name="$1"
data_type="${2:-individual}"
project_dir="$root_dir/projects/$project_name"
images_dir="$project_dir/images"

if [[ "$data_type" != "individual" && "$data_type" != "video" ]]; then
  print -u2 "Input type must be 'individual' for photos or 'video' for extracted video frames."
  exit 2
fi
if [[ ! -x "$colmap_bin" ]]; then
  print -u2 "COLMAP not found: $colmap_bin"
  exit 1
fi
input_images=("$images_dir"/*(.N))
if [[ ! -d "$images_dir" ]] || (( ${#input_images[@]} == 0 )); then
  print -u2 "No input images found: $images_dir"
  exit 1
fi
if [[ -e "$project_dir/database.db" || -e "$project_dir/sparse" ]]; then
  print -u2 "This project already contains COLMAP results. Create a new project or back up the existing results to avoid overwriting them."
  exit 1
fi

mkdir -p \
  "$project_dir/output/Brush" \
  "$project_dir/output/msplat" \
  "$project_dir/output/OpenSplat" \
  "$project_dir/output/splat-apple"
"$colmap_bin" automatic_reconstructor \
  --workspace_path "$project_dir" \
  --image_path "$images_dir" \
  --data_type "$data_type" \
  --quality high \
  --single_camera 1 \
  --dense 0 \
  --use_gpu 0

if [[ ! -d "$project_dir/sparse" ]]; then
  print -u2 "COLMAP finished without generating a sparse model. Check the log above and the overlap between input images."
  exit 1
fi

print "COLMAP pose reconstruction complete: $project_dir/sparse"
