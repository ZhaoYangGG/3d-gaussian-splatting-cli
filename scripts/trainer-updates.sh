#!/bin/zsh
set -u
setopt pipefail

script_dir="${0:A:h}"
root_dir="${script_dir:h}"
mode="${1:---manual}"

typeset -a active_trainers
typeset -a update_ids
typeset -a update_names
typeset -a update_versions
brush_api_json=""
check_failures=0

detect_active_training() {
  active_trainers=()

  /usr/bin/pgrep -f "$root_dir/Brush/brush" >/dev/null 2>&1 && active_trainers+=("Brush")
  /usr/bin/pgrep -f "$root_dir/msplat/.venv/bin/msplat-train" >/dev/null 2>&1 && active_trainers+=("msplat")
  /usr/bin/pgrep -f "$root_dir/OpenSplat/build/opensplat" >/dev/null 2>&1 && active_trainers+=("OpenSplat")
  /usr/bin/pgrep -f "$root_dir/splat-apple/train_mlx.py" >/dev/null 2>&1 && active_trainers+=("splat-apple MLX")
  /usr/bin/pgrep -f "$root_dir/splat-apple/train_torch.py" >/dev/null 2>&1 && active_trainers+=("splat-apple PyTorch")

  (( ${#active_trainers[@]} > 0 ))
}

print_update_lock() {
  print "Trainer updates are locked while training is active."
  print "Active trainer processes: ${(j:, :)active_trainers}"
  print "The current training process was not modified. Check again after training finishes."
}

check_brush_update() {
  local current_version latest_tag

  if [[ ! -x "$root_dir/Brush/brush" ]]; then
    return 0
  fi

  current_version="$("$root_dir/Brush/brush" --version 2>/dev/null | /usr/bin/awk '{print $NF}')"
  brush_api_json="$(/usr/bin/curl -fsSL --connect-timeout 10 --max-time 30 https://api.github.com/repos/ArthurBrussee/brush/releases/latest 2>/dev/null)"
  if [[ -z "$brush_api_json" ]]; then
    print "Warning: could not check Brush releases."
    (( check_failures++ ))
    return 0
  fi

  latest_tag="$(print -r -- "$brush_api_json" | /usr/bin/sed -nE 's/.*"tag_name":[[:space:]]*"([^"]+)".*/\1/p' | /usr/bin/head -n 1)"
  if [[ -z "$latest_tag" ]]; then
    print "Warning: could not parse the latest Brush release."
    (( check_failures++ ))
    return 0
  fi

  if [[ "v$current_version" != "$latest_tag" && "$current_version" != "$latest_tag" ]]; then
    update_ids+=("brush")
    update_names+=("Brush")
    update_versions+=("$current_version -> $latest_tag")
  fi
}

check_git_update() {
  local id="$1"
  local name="$2"
  local repo_dir="$3"
  local upstream behind current remote

  if [[ ! -d "$repo_dir/.git" ]]; then
    return 0
  fi

  if ! /usr/bin/git -C "$repo_dir" fetch --quiet origin; then
    print "Warning: could not check $name."
    (( check_failures++ ))
    return 0
  fi

  upstream="$(/usr/bin/git -C "$repo_dir" rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null)"
  if [[ -z "$upstream" ]]; then
    print "Warning: $name has no configured upstream branch."
    (( check_failures++ ))
    return 0
  fi

  behind="$(/usr/bin/git -C "$repo_dir" rev-list --count "HEAD..$upstream" 2>/dev/null)"
  if [[ "$behind" == <-> && "$behind" -gt 0 ]]; then
    current="$(/usr/bin/git -C "$repo_dir" rev-parse --short HEAD)"
    remote="$(/usr/bin/git -C "$repo_dir" rev-parse --short "$upstream")"
    update_ids+=("$id")
    update_names+=("$name")
    update_versions+=("$current -> $remote ($behind commit(s))")
  fi
}

update_brush() {
  local latest_tag archive_url checksum_url update_dir archive_path checksum_path release_dir candidate

  latest_tag="$(print -r -- "$brush_api_json" | /usr/bin/sed -nE 's/.*"tag_name":[[:space:]]*"([^"]+)".*/\1/p' | /usr/bin/head -n 1)"
  archive_url="$(print -r -- "$brush_api_json" | /usr/bin/grep 'browser_download_url' | /usr/bin/grep 'brush-app-aarch64-apple-darwin.tar.xz"' | /usr/bin/sed -E 's/.*"([^"]+)".*/\1/' | /usr/bin/head -n 1)"
  checksum_url="$(print -r -- "$brush_api_json" | /usr/bin/grep 'browser_download_url' | /usr/bin/grep 'brush-app-aarch64-apple-darwin.tar.xz.sha256"' | /usr/bin/sed -E 's/.*"([^"]+)".*/\1/' | /usr/bin/head -n 1)"

  if [[ -z "$latest_tag" || -z "$archive_url" ]]; then
    print "Brush update failed: release assets were not found."
    return 1
  fi

  update_dir="$root_dir/Brush/.updates/$latest_tag"
  archive_path="$update_dir/brush-app-aarch64-apple-darwin.tar.xz"
  checksum_path="$archive_path.sha256"
  release_dir="$root_dir/Brush/releases/$latest_tag"
  /bin/mkdir -p "$update_dir" "$release_dir"

  if ! /usr/bin/curl -fL --retry 3 -o "$archive_path" "$archive_url"; then
    print "Brush update failed while downloading the archive."
    return 1
  fi

  if [[ -n "$checksum_url" ]]; then
    if ! /usr/bin/curl -fL --retry 3 -o "$checksum_path" "$checksum_url"; then
      print "Brush update failed while downloading the checksum."
      return 1
    fi
    if ! (cd "$update_dir" && /usr/bin/shasum -a 256 -c "${checksum_path:t}"); then
      print "Brush update failed checksum verification."
      return 1
    fi
  fi

  if ! /usr/bin/tar -xf "$archive_path" -C "$release_dir"; then
    print "Brush update failed while extracting the archive."
    return 1
  fi

  candidate="$(/usr/bin/find "$release_dir" -type f -name brush_app -perm -111 -print -quit)"
  if [[ -z "$candidate" ]] || ! "$candidate" --version >/dev/null 2>&1; then
    print "Brush update failed validation. The existing launcher was kept."
    return 1
  fi

  /bin/ln -sfn "$candidate" "$root_dir/Brush/brush"
  print "Brush updated to $latest_tag."
}

update_git_repo() {
  local id="$1"
  local name="$2"
  local repo_dir="$3"
  local tracked_changes developer_dir jobs torch_config torch_prefix opencv_config opencv_dir

  tracked_changes="$(/usr/bin/git -C "$repo_dir" status --porcelain --untracked-files=no)"
  if [[ -n "$tracked_changes" ]]; then
    print "$name update skipped: tracked local changes are present."
    return 1
  fi

  if ! /usr/bin/git -C "$repo_dir" pull --ff-only; then
    print "$name update failed during git pull."
    return 1
  fi

  case "$id" in
    msplat)
      "$repo_dir/.venv/bin/pip" install --upgrade -e "${repo_dir}[cli]" || return 1
      "$repo_dir/.venv/bin/msplat-train" --help >/dev/null || return 1
      ;;
    opensplat)
      developer_dir="$(/usr/bin/xcode-select --print-path)"
      jobs="$(/usr/sbin/sysctl -n hw.logicalcpu)"
      torch_config="$(/usr/bin/find -L /opt/homebrew/opt/pytorch -name TorchConfig.cmake -print -quit)"
      opencv_config="$(/usr/bin/find -L /opt/homebrew/opt/opencv -name OpenCVConfig.cmake -print -quit)"
      if [[ -z "$opencv_config" && -d /opt/homebrew/opt/opencv@4 ]]; then
        opencv_config="$(/usr/bin/find -L /opt/homebrew/opt/opencv@4 -name OpenCVConfig.cmake -print -quit)"
      fi
      if [[ -z "$torch_config" || -z "$opencv_config" ]]; then
        print "OpenSplat update failed: Torch or OpenCV 4 CMake configuration was not found."
        return 1
      fi
      torch_prefix="${torch_config:h}"
      opencv_dir="${opencv_config:h}"
      /usr/bin/env DEVELOPER_DIR="$developer_dir" /opt/homebrew/bin/cmake \
        -S "$repo_dir" -B "$repo_dir/build" \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_PREFIX_PATH="$torch_prefix" \
        -DOpenCV_DIR="$opencv_dir" \
        -DGPU_RUNTIME=MPS || return 1
      /usr/bin/env DEVELOPER_DIR="$developer_dir" /opt/homebrew/bin/cmake \
        --build "$repo_dir/build" --config Release --parallel "$jobs" || return 1
      "$repo_dir/build/opensplat" --version || return 1
      ;;
    gsplat_mlx)
      "$repo_dir/.venv/bin/pip" install --upgrade -e "$repo_dir" || return 1
      "$repo_dir/.venv/bin/python" -c 'import gsplat_mlx' || return 1
      ;;
    splat_apple)
      developer_dir="$(/usr/bin/xcode-select --print-path)"
      jobs="$(/usr/sbin/sysctl -n hw.logicalcpu)"
      "$repo_dir/.venv/bin/pip" install --upgrade -r "$repo_dir/requirements.txt" || return 1
      (
        cd "$repo_dir" || exit 1
        /usr/bin/env DEVELOPER_DIR="$developer_dir" "$repo_dir/.venv/bin/python" \
          "$repo_dir/setup_mlx.py" build_ext --inplace || exit 1
        /usr/bin/env DEVELOPER_DIR="$developer_dir" MAX_JOBS="$jobs" "$repo_dir/.venv/bin/python" \
          "$repo_dir/setup.py" build_ext --inplace
      ) || return 1
      "$repo_dir/.venv/bin/python" "$repo_dir/train_mlx.py" --help >/dev/null || return 1
      ;;
  esac

  print "$name updated successfully."
}

run_update() {
  local id="$1"
  case "$id" in
    brush) update_brush ;;
    msplat) update_git_repo msplat msplat "$root_dir/msplat" ;;
    opensplat) update_git_repo opensplat OpenSplat "$root_dir/OpenSplat" ;;
    gsplat_mlx) update_git_repo gsplat_mlx gsplat-mlx "$root_dir/gsplat-mlx" ;;
    splat_apple) update_git_repo splat_apple splat-apple "$root_dir/splat-apple" ;;
  esac
}

if detect_active_training; then
  print ""
  print_update_lock
  exit 0
fi

if [[ "$mode" == "--startup" ]]; then
  print ""
  read -r "startup_reply?Check for trainer updates now? [y/N]: "
  if [[ "$startup_reply" != "y" && "$startup_reply" != "Y" ]]; then
    exit 0
  fi
fi

print "Checking trainer updates..."
update_ids=()
update_names=()
update_versions=()
check_brush_update
check_git_update msplat msplat "$root_dir/msplat"
check_git_update opensplat OpenSplat "$root_dir/OpenSplat"
check_git_update gsplat_mlx gsplat-mlx "$root_dir/gsplat-mlx"
check_git_update splat_apple splat-apple "$root_dir/splat-apple"

if (( ${#update_ids[@]} == 0 )); then
  if (( check_failures == 0 )); then
    print "All installed trainers are up to date."
  else
    print "No updates were found, but some sources could not be checked."
  fi
  exit 0
fi

print ""
print "Available updates:"
for (( index = 1; index <= ${#update_ids[@]}; index++ )); do
  print "  - ${update_names[$index]}: ${update_versions[$index]}"
done

for (( index = 1; index <= ${#update_ids[@]}; index++ )); do
  if detect_active_training; then
    print_update_lock
    exit 0
  fi

  read -r "update_reply?Update ${update_names[$index]} now? [y/N]: "
  if [[ "$update_reply" == "y" || "$update_reply" == "Y" ]]; then
    if ! run_update "${update_ids[$index]}"; then
      print "${update_names[$index]} update did not complete. Other trainers were not rolled back or modified."
    fi
  else
    print "Skipped ${update_names[$index]}."
  fi
done
