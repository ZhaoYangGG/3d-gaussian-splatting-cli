#!/bin/zsh
set -euo pipefail

script_dir="${0:A:h}"
root_dir="${script_dir:h}"

if (( $# != 1 )); then
  print -u2 "Usage: $0 PROJECT_NAME"
  exit 2
fi

project_name="$1"
if [[ -z "$project_name" || "$project_name" == */* || "$project_name" == "." || "$project_name" == ".." ]]; then
  print -u2 "The project name cannot be empty or contain '/'."
  exit 2
fi

project_dir="$root_dir/projects/$project_name"
if [[ -e "$project_dir" ]]; then
  print -u2 "Project already exists: $project_dir"
  exit 1
fi

mkdir -p \
  "$project_dir/images" \
  "$project_dir/preprocess/lichtfeld360" \
  "$project_dir/output/Brush" \
  "$project_dir/output/msplat" \
  "$project_dir/output/OpenSplat" \
  "$project_dir/output/splat-apple"
print "Project created: $project_dir"
print "Next: place multi-view images in $project_dir/images"
print "For a stitched 2:1 360 video, use main-menu option 7. Processing runs will be stored in $project_dir/preprocess/lichtfeld360"
