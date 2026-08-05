# Integrated LichtFeld 360 runtime

This directory embeds the official open-source `alexmgee/lichtfeld-360-plugin` processing core behind a standalone macOS adapter.

- `plugin/` is an unmodified Git checkout of the upstream GPL-3.0-or-later project.
- `plugin/.venv/` is an isolated Python environment used only for 360 processing.
- `standalone_cli.py` adapts the Windows/CUDA host assumptions to macOS, CPU pycolmap, Homebrew FFmpeg, and Metal/CPU masking.
- `cache/` holds integration-local Hugging Face, Torch, Ultralytics, and plotting caches where supported.

The main project CLI calls this adapter through `scripts/process-360-video.sh`. A successful run produces a validated perspective COLMAP dataset and updates the selected project's `.dataset-path`; it never chooses or starts a Gaussian Splatting trainer.

FullCircle dependencies are installed. The first masked run may download large YOLO, SAM v1, and SAM v2 model files. SAM 3 source support remains in the upstream plugin, but the SAM 3 runtime is disabled on this Mac because its current package requires Triton and gated model weights.

Upstream: <https://github.com/alexmgee/lichtfeld-360-plugin>

The standalone adapter is licensed under GPL-3.0-or-later. See [COPYING](COPYING)
for the complete license text.
