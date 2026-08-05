#!/bin/zsh

# Shared helpers for resolving either a project's native COLMAP dataset or an
# externally generated training dataset linked through .dataset-path.

resolve_project_dataset() {
  emulate -L zsh
  local project_dir="$1"
  local pointer_file="$project_dir/.dataset-path"
  local configured_path dataset_dir

  if [[ -f "$pointer_file" ]]; then
    IFS= read -r configured_path < "$pointer_file" || return 1
    if [[ -z "$configured_path" ]]; then
      return 1
    fi
    if [[ "$configured_path" == /* ]]; then
      dataset_dir="$configured_path"
    else
      dataset_dir="$project_dir/$configured_path"
    fi
  else
    dataset_dir="$project_dir"
  fi

  print -r -- "${dataset_dir:A}"
}

find_sparse_model_dir() {
  emulate -L zsh
  local dataset_dir="$1"
  local candidate

  for candidate in "$dataset_dir/sparse/0" "$dataset_dir/sparse"; do
    if [[ -d "$candidate" ]] && \
       [[ -f "$candidate/cameras.bin" || -f "$candidate/cameras.txt" ]] && \
       [[ -f "$candidate/images.bin" || -f "$candidate/images.txt" ]] && \
       [[ -f "$candidate/points3D.bin" || -f "$candidate/points3D.txt" ]]; then
      print -r -- "${candidate:A}"
      return 0
    fi
  done

  return 1
}

dataset_has_colmap_model() {
  emulate -L zsh
  local dataset_dir="$1"
  [[ -d "$dataset_dir/images" ]] && find_sparse_model_dir "$dataset_dir" >/dev/null 2>&1
}

count_dataset_images() {
  emulate -L zsh
  local dataset_dir="$1"
  local count

  if [[ ! -d "$dataset_dir/images" ]]; then
    print 0
    return 0
  fi

  count="$(/usr/bin/find "$dataset_dir/images" -type f \( \
    -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o \
    -iname '*.tif' -o -iname '*.tiff' -o -iname '*.webp' \
  \) -print | /usr/bin/wc -l | /usr/bin/tr -d '[:space:]')"
  print "${count:-0}"
}

resolve_lichtfeld_pinhole_dataset() {
  emulate -L zsh
  local selected_path="$1"
  local -a candidates
  local candidate

  selected_path="${selected_path:A}"
  candidates=(
    "$selected_path/colmap/pinhole"
    "$selected_path/pinhole"
    "$selected_path/colmap"
    "$selected_path"
  )

  for candidate in "${candidates[@]}"; do
    if dataset_has_colmap_model "$candidate"; then
      print -r -- "${candidate:A}"
      return 0
    fi
  done

  return 1
}

dataset_camera_models() {
  emulate -L zsh
  setopt local_options pipe_fail
  local dataset_dir="$1"
  local colmap_bin="$2"
  local model_dir cameras_txt temporary_dir

  model_dir="$(find_sparse_model_dir "$dataset_dir")" || return 1
  cameras_txt="$model_dir/cameras.txt"

  if [[ -f "$cameras_txt" ]]; then
    /usr/bin/awk '!/^#/ && NF >= 2 { print $2 }' "$cameras_txt" | /usr/bin/sort -u
    return 0
  fi

  if [[ ! -x "$colmap_bin" ]]; then
    return 1
  fi

  temporary_dir="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/3dgs-camera-models.XXXXXX")" || return 1
  if ! "$colmap_bin" model_converter \
      --input_path "$model_dir" \
      --output_path "$temporary_dir" \
      --output_type TXT >/dev/null 2>&1; then
    /bin/rm -rf "$temporary_dir"
    return 1
  fi

  /usr/bin/awk '!/^#/ && NF >= 2 { print $2 }' "$temporary_dir/cameras.txt" | /usr/bin/sort -u
  /bin/rm -rf "$temporary_dir"
}
