#!/bin/zsh
set -euo pipefail

script_dir="${0:A:h}"
root_dir="${script_dir:h}"
source "$script_dir/dataset-utils.sh"

if (( $# != 7 )); then
  print -u2 "Usage: $0 PROJECT VIDEO INTERVAL PRESET CROP_SIZE MASKING TRAINING_OUTPUT"
  exit 2
fi

project_name="$1"
video_path="$2"
interval="$3"
preset="$4"
crop_size="$5"
masking="$6"
training_output="$7"

project_dir="$root_dir/projects/$project_name"
integration_dir="$root_dir/LichtFeld360"
python_bin="$integration_dir/plugin/.venv/bin/python"
processor="$integration_dir/standalone_cli.py"

if [[ ! -d "$project_dir" ]]; then
  print -u2 "Project not found: $project_dir"
  exit 1
fi
if [[ ! -f "$video_path" ]]; then
  print -u2 "Video not found: $video_path"
  exit 1
fi
video_path="${video_path:A}"
if [[ ! -x "$python_bin" || ! -f "$processor" ]]; then
  print -u2 "The integrated LichtFeld 360 runtime is incomplete: $integration_dir"
  exit 1
fi
if [[ ! "$interval" =~ '^[0-9]+([.][0-9]+)?$' ]] || (( interval <= 0 )); then
  print -u2 "Frame interval must be a number greater than zero."
  exit 2
fi
if [[ ! "$crop_size" =~ '^[0-9]+$' ]] || (( crop_size < 256 )); then
  print -u2 "Perspective image size must be an integer of at least 256 pixels."
  exit 2
fi
if [[ "$preset" != "medium" && "$preset" != "high" && "$preset" != "ultra" ]]; then
  print -u2 "Preset must be medium, high, or ultra."
  exit 2
fi
if [[ "$masking" != "none" && "$masking" != "fullcircle" && "$masking" != "sam3" ]]; then
  print -u2 "Masking must be none, fullcircle, or sam3."
  exit 2
fi
if [[ "$training_output" != "pinhole" && "$training_output" != "both" ]]; then
  print -u2 "Training output must be pinhole or both."
  exit 2
fi

run_id="$(/bin/date '+%Y%m%d-%H%M%S')-$$"
run_dir="$project_dir/preprocess/lichtfeld360/runs/$run_id"

typeset -a processor_args
processor_args=(
  "$processor"
  --video "$video_path"
  --output "$run_dir"
  --interval "$interval"
  --sharpness best
  --blur-metric tenengrad
  --preset "$preset"
  --crop-size "$crop_size"
  --jpeg-quality 95
  --training-output "$training_output"
  --masking "$masking"
  --matcher sequential
  --sequential-overlap 10
  --guided-matching
  --loop-closure
)

print ""
print "Integrated LichtFeld 360 processing"
print "  Project: $project_name"
print "  Video: $video_path"
print "  Run output: $run_dir"
print "  Sharp-frame interval: ${interval}s"
print "  Perspective preset: $preset"
print "  Perspective size: ${crop_size}x${crop_size}"
print "  Masking: $masking"
print "  Matching: sequential + guided matching + loop closure"
print ""
print "This stage extracts frames, solves native 360 poses, converts them to a Pinhole COLMAP dataset, and does not start training."

if ! "$python_bin" "${processor_args[@]}"; then
  print -u2 ""
  print -u2 "360 processing did not complete. Existing project data and dataset selection were not changed."
  print -u2 "Diagnostic files, if any, remain in: $run_dir"
  exit 1
fi

dataset_pointer="$run_dir/training-dataset-path.txt"
if [[ ! -f "$dataset_pointer" ]]; then
  print -u2 "The processor completed without writing a training dataset path."
  exit 1
fi
IFS= read -r dataset_dir < "$dataset_pointer"
dataset_dir="${dataset_dir:A}"

if ! dataset_has_colmap_model "$dataset_dir"; then
  print -u2 "The generated Pinhole COLMAP dataset is incomplete: $dataset_dir"
  exit 1
fi

typeset -a camera_models
camera_models=("${(@f)$(dataset_camera_models "$dataset_dir" "$root_dir/COLMAP/bin/colmap" 2>/dev/null)}")
if (( ${#camera_models[@]} == 0 )); then
  print -u2 "Could not verify the generated camera model."
  exit 1
fi
for camera_model in "${camera_models[@]}"; do
  case "$camera_model" in
    PINHOLE|SIMPLE_PINHOLE|SIMPLE_RADIAL|RADIAL|OPENCV|FULL_OPENCV) ;;
    *)
      print -u2 "Unsupported training camera model: $camera_model"
      print -u2 "Expected a perspective COLMAP model for the installed trainers."
      exit 1
      ;;
  esac
done

pointer_temp="$project_dir/.dataset-path.tmp.$$"
print -r -- "$dataset_dir" > "$pointer_temp"
/bin/mv "$pointer_temp" "$project_dir/.dataset-path"
print -r -- "$run_dir" > "$project_dir/preprocess/lichtfeld360/latest-run.txt"

image_count="$(count_dataset_images "$dataset_dir")"
print ""
print "360 processing completed and the project dataset was selected automatically."
print "Training dataset: $dataset_dir"
print "Training images: $image_count"
print "Next: choose 'Select trainer and train Gaussian PLY' from the main menu."
print "No trainer was selected automatically."
