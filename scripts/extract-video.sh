#!/bin/zsh
set -euo pipefail

script_dir="${0:A:h}"
root_dir="${script_dir:h}"
ffmpeg_bin="${FFMPEG_BIN:-}"
if [[ -z "$ffmpeg_bin" ]]; then
  ffmpeg_bin="$(command -v ffmpeg 2>/dev/null || true)"
fi
if [[ -z "$ffmpeg_bin" && -x /opt/homebrew/bin/ffmpeg ]]; then
  ffmpeg_bin="/opt/homebrew/bin/ffmpeg"
fi

if (( $# < 2 || $# > 3 )); then
  print -u2 "Usage: $0 PROJECT_NAME VIDEO_PATH [FRAMES_PER_SECOND=2]"
  exit 2
fi

project_name="$1"
video_path="$2"
fps="${3:-2}"
project_dir="$root_dir/projects/$project_name"
images_dir="$project_dir/images"

if [[ ! "$fps" =~ '^[0-9]+([.][0-9]+)?$' ]] || (( fps <= 0 )); then
  print -u2 "Frames per second must be a positive number."
  exit 2
fi
if [[ ! -f "$video_path" ]]; then
  print -u2 "Video not found: $video_path"
  exit 1
fi
if [[ ! -x "$ffmpeg_bin" ]]; then
  print -u2 "FFmpeg was not found. Run ./scripts/setup.sh to install it."
  exit 1
fi

mkdir -p "$images_dir"
existing_files=("$images_dir"/*(.N))
if (( ${#existing_files[@]} > 0 )); then
  print -u2 "The images directory is not empty. Use a new project or clean it manually to avoid duplicate frames: $images_dir"
  exit 1
fi

"$ffmpeg_bin" -i "$video_path" -vf "fps=$fps" -q:v 2 "$images_dir/frame_%06d.jpg"
print "Frame extraction complete: $images_dir"
