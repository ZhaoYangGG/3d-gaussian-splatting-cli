#!/bin/zsh
set -u
setopt pipefail

script_dir="${0:A:h}"
root_dir="${script_dir:h}"
setup_marker="$root_dir/.setup-version"
setup_version="2"
mode="${1:---manual}"
dry_run="${GSCLI_SETUP_DRY_RUN:-0}"
brew_bin=""
lichtfeld_commit="6487196f8b5871fbf8a700198fa9564db1aadf88"
vocab_tree_url="https://github.com/colmap/colmap/releases/download/3.11.1/vocab_tree_faiss_flickr100K_words256K.bin"
vocab_tree_sha256="96ca8ec8ea60b1f73465aaf2c401fd3b3ca75cdba2d3c50d6a2f6f760f275ddc"

if [[ "$mode" == "--dry-run" ]]; then
  mode="--manual"
  dry_run="1"
elif [[ "$mode" != "--manual" && "$mode" != "--first-run" && "$mode" != "--status" ]]; then
  print -u2 "Usage: $0 [--manual|--first-run|--status|--dry-run]"
  exit 2
fi

confirm_default_yes() {
  local prompt="$1"
  local reply
  read -r "reply?$prompt [Y/n]: "
  [[ "$reply" != "n" && "$reply" != "N" ]]
}

confirm_default_no() {
  local prompt="$1"
  local reply
  read -r "reply?$prompt [y/N]: "
  [[ "$reply" == "y" || "$reply" == "Y" ]]
}

run_or_describe() {
  if [[ "$dry_run" == "1" ]]; then
    print -n "  Would run:"
    printf ' %q' "$@"
    print ""
    return 0
  fi
  "$@"
}

find_homebrew() {
  if command -v brew >/dev/null 2>&1; then
    brew_bin="$(command -v brew)"
  elif [[ -x /opt/homebrew/bin/brew ]]; then
    brew_bin="/opt/homebrew/bin/brew"
  else
    brew_bin=""
  fi
  [[ -n "$brew_bin" ]]
}

install_homebrew() {
  local installer_path

  print ""
  print "Homebrew is required to install FFmpeg, COLMAP, Python, and build tools."
  print "Official installer: https://brew.sh/"
  if ! confirm_default_yes "Download and run the official Homebrew installer now?"; then
    print "Homebrew installation skipped. Setup cannot continue."
    return 1
  fi

  if [[ "$dry_run" == "1" ]]; then
    print "  Would download the official Homebrew installer and run it with /bin/bash."
    brew_bin="/opt/homebrew/bin/brew"
    return 0
  fi

  installer_path="$(/usr/bin/mktemp "${TMPDIR:-/tmp}/3dgs-homebrew.XXXXXX")" || return 1
  if ! /usr/bin/curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh -o "$installer_path"; then
    print -u2 "Could not download the Homebrew installer."
    /bin/rm -f "$installer_path"
    return 1
  fi
  if ! /bin/bash "$installer_path"; then
    print -u2 "Homebrew installation did not complete."
    /bin/rm -f "$installer_path"
    return 1
  fi
  /bin/rm -f "$installer_path"

  if ! find_homebrew; then
    print -u2 "Homebrew was installed but could not be located. Open a new Terminal and run setup again."
    return 1
  fi
}

ensure_homebrew() {
  find_homebrew && return 0
  install_homebrew
}

formula_is_installed() {
  local formula="$1"
  [[ -n "$brew_bin" ]] && "$brew_bin" list --formula "$formula" >/dev/null 2>&1
}

ensure_formulae() {
  local -a missing_formulae
  local formula

  missing_formulae=()
  for formula in "$@"; do
    if ! formula_is_installed "$formula"; then
      missing_formulae+=("$formula")
    fi
  done
  if (( ${#missing_formulae[@]} == 0 )); then
    return 0
  fi

  print "Missing Homebrew packages: ${(j:, :)missing_formulae}"
  if ! confirm_default_yes "Install these packages now?"; then
    print "Package installation skipped."
    return 1
  fi
  run_or_describe "$brew_bin" install "${missing_formulae[@]}"
}

locate_colmap() {
  local candidate
  candidate="$(command -v colmap 2>/dev/null || true)"
  if [[ -z "$candidate" && -n "$brew_bin" ]]; then
    candidate="$($brew_bin --prefix 2>/dev/null)/bin/colmap"
  fi
  [[ -x "$candidate" ]] || return 1
  print -r -- "$candidate"
}

locate_ffmpeg() {
  local candidate
  candidate="$(command -v ffmpeg 2>/dev/null || true)"
  if [[ -z "$candidate" && -n "$brew_bin" ]]; then
    candidate="$($brew_bin --prefix 2>/dev/null)/bin/ffmpeg"
  fi
  if [[ -z "$candidate" && -x /opt/homebrew/bin/ffmpeg ]]; then
    candidate="/opt/homebrew/bin/ffmpeg"
  fi
  [[ -x "$candidate" ]] || return 1
  print -r -- "$candidate"
}

link_colmap() {
  local colmap_path="$1"
  local cli_colmap="$root_dir/COLMAP/bin/colmap"

  if [[ -x "$cli_colmap" ]]; then
    return 0
  fi
  if [[ -e "$cli_colmap" && ! -L "$cli_colmap" ]]; then
    print -u2 "Cannot create the COLMAP link because this path already exists: $cli_colmap"
    return 1
  fi
  if [[ "$dry_run" == "1" ]]; then
    print "  Would link $cli_colmap -> $colmap_path"
    return 0
  fi
  /bin/mkdir -p "$root_dir/COLMAP/bin"
  /bin/ln -sfn "$colmap_path" "$cli_colmap"
}

has_brush() {
  [[ -x "$root_dir/Brush/brush" ]]
}

has_msplat() {
  [[ -x "$root_dir/msplat/.venv/bin/msplat-train" ]]
}

has_opensplat() {
  [[ -x "$root_dir/OpenSplat/build/opensplat" ]]
}

has_splat_apple() {
  local -a rasterizers
  rasterizers=("$root_dir/splat-apple/mlx_gs/renderer"/_rasterizer_metal*.so(N))
  [[ -x "$root_dir/splat-apple/.venv/bin/python" && ${#rasterizers[@]} -gt 0 ]]
}

has_any_trainer() {
  has_brush || has_msplat || has_opensplat || has_splat_apple
}

has_lichtfeld360() {
  [[ -d "$root_dir/LichtFeld360/plugin/.git" ]] && \
    [[ -x "$root_dir/LichtFeld360/plugin/.venv/bin/python" ]] && \
    [[ -f "$root_dir/LichtFeld360/standalone_cli.py" ]] && \
    "$root_dir/LichtFeld360/plugin/.venv/bin/python" \
      -c 'import cv2, numpy, pycolmap' >/dev/null 2>&1
}

has_fullcircle_runtime() {
  local pip_bin="$root_dir/LichtFeld360/plugin/.venv/bin/pip"
  [[ -x "$pip_bin" ]] || return 1
  "$pip_bin" show torch torchvision ultralytics segment-anything sam2 >/dev/null 2>&1
}

has_loop_closure_tree() {
  [[ -f "$root_dir/LichtFeld360/plugin/lib/vocab_tree_faiss_flickr100K_words256K.bin" ]]
}

print_status() {
  local colmap_status="missing"
  local ffmpeg_status="missing"
  local brew_status="missing"
  local detected_ffmpeg

  find_homebrew && brew_status="$brew_bin"
  if detected_ffmpeg="$(locate_ffmpeg)"; then
    ffmpeg_status="$detected_ffmpeg"
  fi
  [[ -x "$root_dir/COLMAP/bin/colmap" ]] && colmap_status="$root_dir/COLMAP/bin/colmap"

  print ""
  print "Installation status"
  print "  Homebrew:    $brew_status"
  print "  FFmpeg:      $ffmpeg_status"
  print "  COLMAP:      $colmap_status"
  print "  360 runtime: $(has_lichtfeld360 && print installed || print missing)"
  print "  Loop closure: $(has_loop_closure_tree && print installed || print missing)"
  print "  FullCircle:  $(has_fullcircle_runtime && print installed || print optional)"
  print "  Brush:       $(has_brush && print installed || print missing)"
  print "  msplat:      $(has_msplat && print installed || print missing)"
  print "  OpenSplat:   $(has_opensplat && print installed || print missing)"
  print "  splat-apple: $(has_splat_apple && print installed || print missing)"
}

core_dependencies_ready() {
  locate_ffmpeg >/dev/null 2>&1 && \
    [[ -x "$root_dir/COLMAP/bin/colmap" ]] && \
    has_lichtfeld360 && \
    has_loop_closure_tree
}

ensure_core_dependencies() {
  local colmap_path

  print ""
  print "Core workflow dependencies"
  print "  - Homebrew: dependency manager"
  print "  - FFmpeg: video frame extraction"
  print "  - COLMAP: camera pose estimation for photos and perspective video"
  print "  - Integrated LichtFeld 360 runtime: stitched 2:1 video to Pinhole COLMAP data"
  print "  Approximate additional storage varies by machine; allow 2-5 GB for core packages and the 360 runtime."

  ensure_homebrew || return 1
  ensure_formulae ffmpeg colmap || return 1

  if colmap_path="$(locate_colmap)"; then
    link_colmap "$colmap_path" || return 1
  elif [[ "$dry_run" == "1" ]]; then
    link_colmap "/opt/homebrew/bin/colmap" || return 1
  else
    print -u2 "COLMAP was installed but its executable could not be located."
    return 1
  fi

  ensure_lichtfeld360 || return 1
}

ensure_git() {
  if command -v git >/dev/null 2>&1; then
    return 0
  fi
  ensure_formulae git
}

require_metal_toolchain() {
  local trainer_name="$1"
  local developer_dir

  developer_dir="$(/usr/bin/xcode-select --print-path 2>/dev/null || true)"
  if [[ -n "$developer_dir" ]] && /usr/bin/xcrun -f metal >/dev/null 2>&1; then
    return 0
  fi

  print -u2 ""
  print -u2 "$trainer_name requires Apple's Metal compiler."
  print -u2 "Install full Xcode from the Mac App Store, open it once, then run:"
  print -u2 "  sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer"
  print -u2 "After that, run this setup again."
  return 1
}

clone_or_reuse() {
  local url="$1"
  local destination="$2"
  local git_bin

  if [[ -d "$destination/.git" ]]; then
    print "Using existing source checkout: $destination"
    return 0
  fi
  if [[ -e "$destination" ]]; then
    print -u2 "Cannot clone because this non-Git path already exists: $destination"
    return 1
  fi
  git_bin="$(command -v git 2>/dev/null || true)"
  if [[ -z "$git_bin" && -n "$brew_bin" ]] && formula_is_installed git; then
    git_bin="$($brew_bin --prefix git)/bin/git"
  fi
  if [[ -z "$git_bin" ]]; then
    print -u2 "Git was not found after installation."
    return 1
  fi
  run_or_describe "$git_bin" clone "$url" "$destination"
}

install_fullcircle_runtime() {
  local pip_bin="$root_dir/LichtFeld360/plugin/.venv/bin/pip"

  if has_fullcircle_runtime; then
    print "FullCircle masking runtime is already installed."
    return 0
  fi
  print ""
  print "FullCircle masking adds about 1 GB of Python packages."
  print "The first masked run can download another 3-4 GB of YOLO, SAM v1, and SAM v2 model files."
  if ! confirm_default_no "Install the optional FullCircle masking runtime now?"; then
    print "FullCircle installation skipped. Integrated 360 processing without masking remains available."
    return 0
  fi
  if [[ "$dry_run" == "1" ]]; then
    print "  Would install PyTorch, Ultralytics, Segment Anything, and SAM 2 in the isolated 360 environment."
    return 0
  fi

  "$pip_bin" install \
    'huggingface-hub==1.9.0' \
    'torch==2.13.0' \
    'torchvision==0.28.0' \
    'ultralytics==8.4.115' \
    'segment-anything==1.0' \
    'sam2==1.1.0' || return 1

  # Ultralytics installs the smaller opencv-python distribution even though
  # the plugin already provides the required superset. Restore the pinned
  # contrib build so pycolmap, reframing, and masking share one cv2 runtime.
  "$pip_bin" uninstall -y opencv-python >/dev/null 2>&1 || true
  "$pip_bin" install --force-reinstall --no-deps \
    'opencv-contrib-python==4.13.0.92' || return 1
  print "FullCircle masking runtime installed successfully."
}

ensure_loop_closure_tree() {
  local destination="$root_dir/LichtFeld360/plugin/lib/vocab_tree_faiss_flickr100K_words256K.bin"
  local temporary_file actual_sha256

  if [[ -f "$destination" ]]; then
    return 0
  fi
  print "Downloading the official COLMAP FAISS vocabulary tree for loop closure (about 69 MB)..."
  if [[ "$dry_run" == "1" ]]; then
    print "  Would download $vocab_tree_url and verify SHA-256 $vocab_tree_sha256."
    return 0
  fi

  temporary_file="$(/usr/bin/mktemp "${TMPDIR:-/tmp}/3dgs-vocab-tree.XXXXXX")" || return 1
  if ! /usr/bin/curl -fL --retry 3 -o "$temporary_file" "$vocab_tree_url"; then
    /bin/rm -f "$temporary_file"
    return 1
  fi
  actual_sha256="$(/usr/bin/shasum -a 256 "$temporary_file" | /usr/bin/awk '{print $1}')"
  if [[ "$actual_sha256" != "$vocab_tree_sha256" ]]; then
    print -u2 "Vocabulary-tree checksum verification failed."
    /bin/rm -f "$temporary_file"
    return 1
  fi
  /bin/mkdir -p "${destination:h}"
  /bin/mv "$temporary_file" "$destination"
}

ensure_lichtfeld360() {
  local integration_dir="$root_dir/LichtFeld360"
  local repo_dir="$integration_dir/plugin"
  local python_bin pip_bin checkout_was_present

  checkout_was_present=0
  if [[ -d "$repo_dir/.git" ]]; then
    checkout_was_present=1
  fi

  if has_lichtfeld360; then
    print "Integrated LichtFeld 360 runtime is already installed."
    ensure_loop_closure_tree || return 1
    install_fullcircle_runtime
    return $?
  fi

  print ""
  print "Installing the integrated LichtFeld 360 runtime (about 0.5 GB without optional masking)..."
  ensure_formulae python@3.13 || return 1
  ensure_git || return 1
  clone_or_reuse https://github.com/alexmgee/lichtfeld-360-plugin.git "$repo_dir" || return 1

  if [[ "$dry_run" == "1" ]]; then
    print "  Would pin the plugin checkout to $lichtfeld_commit, create its isolated Python environment, and install the macOS processing dependencies."
    ensure_loop_closure_tree || return 1
    install_fullcircle_runtime
    return $?
  fi

  if (( checkout_was_present == 0 )); then
    /usr/bin/git -C "$repo_dir" checkout --detach "$lichtfeld_commit" || return 1
  elif [[ "$(/usr/bin/git -C "$repo_dir" rev-parse HEAD 2>/dev/null)" != "$lichtfeld_commit" ]]; then
    print "Using the existing LichtFeld checkout without changing its current revision."
  fi

  python_bin="$($brew_bin --prefix python@3.13)/bin/python3.13"
  pip_bin="$repo_dir/.venv/bin/pip"
  "$python_bin" -m venv "$repo_dir/.venv" || return 1
  "$pip_bin" install --upgrade pip || return 1
  "$pip_bin" install \
    'numpy==2.5.1' \
    'opencv-contrib-python==4.13.0.92' \
    'pycolmap==4.1.1' \
    'static-ffmpeg==3.0' || return 1

  "$repo_dir/.venv/bin/python" "$integration_dir/standalone_cli.py" --help >/dev/null || return 1
  ensure_loop_closure_tree || return 1
  print "Integrated LichtFeld 360 runtime installed successfully."
  install_fullcircle_runtime
}

install_brush() {
  local release_json latest_tag archive_url checksum_url
  local download_dir archive_path checksum_path release_dir candidate

  if has_brush; then
    print "Brush is already installed."
    return 0
  fi
  print ""
  print "Installing Brush (recommended, prebuilt, approximately 200 MB)..."
  if [[ "$dry_run" == "1" ]]; then
    print "  Would download the latest official Apple Silicon release, verify its checksum, extract it, and create Brush/brush."
    return 0
  fi

  release_json="$(/usr/bin/curl -fsSL --connect-timeout 10 --max-time 60 https://api.github.com/repos/ArthurBrussee/brush/releases/latest 2>/dev/null)"
  latest_tag="$(print -r -- "$release_json" | /usr/bin/sed -nE 's/.*"tag_name":[[:space:]]*"([^"]+)".*/\1/p' | /usr/bin/head -n 1)"
  archive_url="$(print -r -- "$release_json" | /usr/bin/grep 'browser_download_url' | /usr/bin/grep 'brush-app-aarch64-apple-darwin.tar.xz"' | /usr/bin/sed -E 's/.*"([^"]+)".*/\1/' | /usr/bin/head -n 1)"
  checksum_url="$(print -r -- "$release_json" | /usr/bin/grep 'browser_download_url' | /usr/bin/grep 'brush-app-aarch64-apple-darwin.tar.xz.sha256"' | /usr/bin/sed -E 's/.*"([^"]+)".*/\1/' | /usr/bin/head -n 1)"
  if [[ -z "$latest_tag" || -z "$archive_url" ]]; then
    print -u2 "Could not locate the latest Brush Apple Silicon release."
    return 1
  fi

  download_dir="$root_dir/Brush/.downloads/$latest_tag"
  archive_path="$download_dir/brush-app-aarch64-apple-darwin.tar.xz"
  checksum_path="$archive_path.sha256"
  release_dir="$root_dir/Brush/releases/$latest_tag"
  /bin/mkdir -p "$download_dir" "$release_dir"
  /usr/bin/curl -fL --retry 3 -o "$archive_path" "$archive_url" || return 1
  if [[ -n "$checksum_url" ]]; then
    /usr/bin/curl -fL --retry 3 -o "$checksum_path" "$checksum_url" || return 1
    (cd "$download_dir" && /usr/bin/shasum -a 256 -c "${checksum_path:t}") || return 1
  fi
  /usr/bin/tar -xf "$archive_path" -C "$release_dir" || return 1
  candidate="$(/usr/bin/find "$release_dir" -type f -name brush_app -perm -111 -print -quit)"
  if [[ -z "$candidate" ]] || ! "$candidate" --version >/dev/null 2>&1; then
    print -u2 "Brush was downloaded but the executable failed validation."
    return 1
  fi
  /bin/ln -sfn "$candidate" "$root_dir/Brush/brush"
  print "Brush installed successfully."
}

install_msplat() {
  local python_bin macos_major
  local repo_dir="$root_dir/msplat"

  if has_msplat; then
    print "msplat is already installed."
    return 0
  fi
  print ""
  print "Installing msplat (native Metal, approximately 100-300 MB)..."
  macos_major="$(/usr/bin/sw_vers -productVersion | /usr/bin/cut -d. -f1)"
  if [[ "$macos_major" != <-> ]] || (( macos_major < 14 )); then
    print -u2 "msplat requires macOS 14 or newer."
    return 1
  fi
  ensure_formulae python@3.13 cmake || return 1
  ensure_git || return 1
  require_metal_toolchain msplat || return 1
  clone_or_reuse https://github.com/rayanht/msplat.git "$repo_dir" || return 1
  if [[ "$dry_run" == "1" ]]; then
    print "  Would create msplat/.venv and install the official msplat CLI from this checkout."
    return 0
  fi
  python_bin="$($brew_bin --prefix python@3.13)/bin/python3.13"
  "$python_bin" -m venv "$repo_dir/.venv" || return 1
  "$repo_dir/.venv/bin/pip" install --upgrade pip || return 1
  "$repo_dir/.venv/bin/pip" install -e "${repo_dir}[cli]" || return 1
  "$repo_dir/.venv/bin/msplat-train" --help >/dev/null || return 1
  print "msplat installed successfully."
}

install_opensplat() {
  local repo_dir="$root_dir/OpenSplat"
  local developer_dir jobs torch_config opencv_config torch_prefix opencv_dir cmake_bin

  if has_opensplat; then
    print "OpenSplat is already installed."
    return 0
  fi
  print ""
  print "Installing OpenSplat (C++/MPS; allow roughly 1-3 GB including PyTorch and OpenCV)..."
  ensure_formulae cmake opencv pytorch libomp || return 1
  ensure_git || return 1
  require_metal_toolchain OpenSplat || return 1
  clone_or_reuse https://github.com/pierotofy/OpenSplat.git "$repo_dir" || return 1
  if [[ "$dry_run" == "1" ]]; then
    print "  Would configure and compile OpenSplat with the MPS runtime."
    return 0
  fi

  developer_dir="$(/usr/bin/xcode-select --print-path)"
  jobs="$(/usr/sbin/sysctl -n hw.logicalcpu)"
  torch_config="$(/usr/bin/find -L "$($brew_bin --prefix pytorch)" -name TorchConfig.cmake -print -quit)"
  opencv_config="$(/usr/bin/find -L "$($brew_bin --prefix opencv)" -name OpenCVConfig.cmake -print -quit)"
  if [[ -z "$torch_config" || -z "$opencv_config" ]]; then
    print -u2 "Torch or OpenCV CMake configuration was not found."
    return 1
  fi
  torch_prefix="${torch_config:h}"
  opencv_dir="${opencv_config:h}"
  cmake_bin="$(command -v cmake 2>/dev/null || true)"
  if [[ -z "$cmake_bin" ]]; then
    cmake_bin="$($brew_bin --prefix)/bin/cmake"
  fi
  /usr/bin/env DEVELOPER_DIR="$developer_dir" "$cmake_bin" \
    -S "$repo_dir" -B "$repo_dir/build" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_PREFIX_PATH="$torch_prefix" \
    -DOpenCV_DIR="$opencv_dir" \
    -DGPU_RUNTIME=MPS || return 1
  /usr/bin/env DEVELOPER_DIR="$developer_dir" "$cmake_bin" \
    --build "$repo_dir/build" --config Release --parallel "$jobs" || return 1
  "$repo_dir/build/opensplat" --version >/dev/null || return 1
  print "OpenSplat installed successfully."
}

install_splat_apple() {
  local repo_dir="$root_dir/splat-apple"
  local python_bin developer_dir

  if has_splat_apple; then
    print "splat-apple is already installed."
    return 0
  fi
  print ""
  print "Installing splat-apple (experimental MLX; allow roughly 1-3 GB including Python packages)..."
  ensure_formulae python@3.13 cmake || return 1
  ensure_git || return 1
  require_metal_toolchain splat-apple || return 1
  clone_or_reuse https://github.com/ghif/splat-apple.git "$repo_dir" || return 1
  if [[ "$dry_run" == "1" ]]; then
    print "  Would create splat-apple/.venv, install its pinned packages, and compile the MLX Metal rasterizer."
    return 0
  fi
  python_bin="$($brew_bin --prefix python@3.13)/bin/python3.13"
  developer_dir="$(/usr/bin/xcode-select --print-path)"
  "$python_bin" -m venv "$repo_dir/.venv" || return 1
  "$repo_dir/.venv/bin/pip" install --upgrade pip || return 1
  "$repo_dir/.venv/bin/pip" install -r "$repo_dir/requirements.txt" || return 1
  (
    cd "$repo_dir" || exit 1
    /usr/bin/env DEVELOPER_DIR="$developer_dir" "$repo_dir/.venv/bin/python" \
      "$repo_dir/setup_mlx.py" build_ext --inplace
  ) || return 1
  "$repo_dir/.venv/bin/python" "$repo_dir/train_mlx.py" --help >/dev/null || return 1
  has_splat_apple || return 1
  print "splat-apple installed successfully."
}

add_trainer_once() {
  local id="$1"
  if (( ${selected_trainers[(Ie)$id]} == 0 )); then
    selected_trainers+=("$id")
  fi
}

choose_and_install_trainers() {
  local choice token trainer failures
  local -a tokens
  typeset -ga selected_trainers
  selected_trainers=()
  failures=0

  print ""
  print "Select one or more trainers (space-separated):"
  print "  1) Brush       Recommended; prebuilt and easiest to start"
  print "  2) msplat      Very fast native Metal trainer; macOS 14+"
  print "  3) OpenSplat   C++/MPS trainer; larger build dependencies"
  print "  4) splat-apple Experimental MLX trainer; large Python environment"
  print "  5) All trainers"
  print "  0) Skip for now"
  read -r "choice?Selection [default: 1]: "
  choice="${choice:-1}"
  choice="${choice//,/ }"
  tokens=("${(@s: :)choice}")

  for token in "${tokens[@]}"; do
    case "$token" in
      1) add_trainer_once brush ;;
      2) add_trainer_once msplat ;;
      3) add_trainer_once opensplat ;;
      4) add_trainer_once splat_apple ;;
      5)
        add_trainer_once brush
        add_trainer_once msplat
        add_trainer_once opensplat
        add_trainer_once splat_apple
        ;;
      0) ;;
      *) print -u2 "Ignoring invalid trainer selection: $token" ;;
    esac
  done

  if (( ${#selected_trainers[@]} == 0 )); then
    print "Trainer installation skipped. Run ./scripts/setup.sh later."
    return 0
  fi

  for trainer in "${selected_trainers[@]}"; do
    case "$trainer" in
      brush) install_brush || (( failures++ )) ;;
      msplat) install_msplat || (( failures++ )) ;;
      opensplat) install_opensplat || (( failures++ )) ;;
      splat_apple) install_splat_apple || (( failures++ )) ;;
    esac
  done

  if (( failures > 0 )); then
    print -u2 "$failures trainer installation(s) did not complete. Installed trainers were kept."
    return 1
  fi
}

mark_setup_complete() {
  if [[ "$dry_run" == "1" ]]; then
    print "  Dry run complete; no setup marker was written."
    return 0
  fi
  print -r -- "$setup_version" > "$setup_marker"
}

if [[ "$(uname -s)" != "Darwin" || "$(uname -m)" != "arm64" ]]; then
  print -u2 "This installer currently supports Apple Silicon macOS only."
  exit 1
fi

if [[ "$mode" == "--status" ]]; then
  print_status
  exit 0
fi

if [[ "$mode" == "--first-run" && -f "$setup_marker" && "$(<"$setup_marker")" == "$setup_version" ]] && core_dependencies_ready && has_any_trainer; then
  exit 0
fi

if [[ "$mode" == "--first-run" ]] && core_dependencies_ready && has_any_trainer; then
  mark_setup_complete
  exit 0
fi

if [[ "$dry_run" != "1" && ! -t 0 ]]; then
  print -u2 "Setup is interactive. Run ./scripts/setup.sh from a Terminal."
  exit 1
fi

print ""
print "3D Gaussian Splatting CLI setup"
print "This guided setup installs only after confirmation and never starts a training job."
print_status

if ! confirm_default_yes "Run dependency and trainer setup now?"; then
  print "Setup skipped. Run ./scripts/setup.sh whenever you are ready."
  exit 0
fi

ensure_core_dependencies || {
  print -u2 "Core dependency setup did not complete. Run ./scripts/setup.sh to retry."
  exit 1
}
trainer_setup_failed=0
choose_and_install_trainers || trainer_setup_failed=1

if [[ "$dry_run" == "1" ]]; then
  mark_setup_complete
elif core_dependencies_ready && has_any_trainer; then
  mark_setup_complete
  print ""
  if (( trainer_setup_failed == 1 )); then
    print "Core setup is complete and at least one trainer works, but some selected trainers failed to install."
    print "Use menu option 8 later to retry them."
  else
    print "Setup complete. Run ./3dgs to create your first project."
  fi
else
  print ""
  print "Setup is not complete because no working trainer was detected."
  print "Run ./scripts/setup.sh to install or repair a trainer."
fi

print_status
