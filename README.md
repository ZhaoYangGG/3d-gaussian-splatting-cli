# 3D Gaussian Splatting CLI for Apple Silicon

A small, trainer-neutral macOS command-line workflow for:

- organizing 3D Gaussian Splatting projects outside trainer repositories;
- extracting frames from ordinary video;
- estimating camera poses with COLMAP;
- processing stitched 2:1 360 video directly with the integrated LichtFeld pipeline;
- choosing an installed trainer at run time; and
- keeping each trainer's PLY output in a separate project directory.

The repository contains orchestration, a macOS adapter for the open-source LichtFeld 360 processing core, and guided installation scripts. It does **not** vendor COLMAP, trainer source trees, Python environments, model weights, compiled binaries, datasets, or generated PLY files. The first-run installer downloads selected third-party components from their official sources only after confirmation.

## Quick start

```bash
git clone https://github.com/ZhaoYangGG/3d-gaussian-splatting-cli.git
cd 3d-gaussian-splatting-cli
./3dgs
```

The first launch opens an English setup wizard. It:

1. verifies Apple Silicon macOS;
2. explains the required dependencies and approximate storage impact;
3. offers to install Homebrew, FFmpeg, and COLMAP;
4. installs the integrated LichtFeld 360 processing runtime in an isolated environment;
5. optionally installs the FullCircle masking runtime;
6. recommends Brush as the smallest and easiest first trainer;
7. optionally installs msplat, OpenSplat, or splat-apple; and
8. validates the installed executables before enabling training.

Nothing is installed without confirmation, and setup never starts training. Run the installer again at any time with:

```bash
./scripts/setup.sh
```

To inspect the installation without changing anything:

```bash
./scripts/setup.sh --status
```

## Supported trainer layout

The CLI detects a trainer only when its executable exists in the expected location:

| Trainer | Expected path |
| --- | --- |
| [Brush](https://github.com/ArthurBrussee/brush) | `Brush/brush` |
| [msplat](https://github.com/rayanht/msplat) | `msplat/.venv/bin/msplat-train` |
| [OpenSplat](https://github.com/pierotofy/OpenSplat) | `OpenSplat/build/opensplat` |
| [splat-apple](https://github.com/ghif/splat-apple) | `splat-apple/.venv/bin/python` plus its compiled MLX Metal rasterizer |

The CLI never chooses a trainer automatically. Every training run displays the installed trainer menu and waits for the user's selection.

`gsplat-mlx` can be kept beside these folders for research and update checks, but it is not presented as a COLMAP multi-view trainer because its included example trainer does not provide the same ready-to-use workflow.

## Requirements and installer behavior

- Apple Silicon Mac
- zsh
- Homebrew (the wizard can install it from the official installer)
- FFmpeg (the wizard installs the Homebrew formula)
- COLMAP available through `COLMAP/bin/colmap` (the wizard installs the formula and creates this local link)
- Python 3.13 and the integrated LichtFeld runtime (installed into `LichtFeld360/plugin/.venv`)
- one or more trainers installed in the layout above

Allow approximately 2-5 GB for the core Homebrew packages, shared dependencies, and base 360 runtime. Optional FullCircle packages add about 1 GB; its first masked run can download another 3-4 GB of model files. Trainer storage varies: Brush is roughly 200 MB; msplat is usually a few hundred MB; OpenSplat and splat-apple can each require roughly 1-3 GB once build or Python dependencies are included. Exact sizes vary by macOS and upstream versions.

The default trainer recommendation is Brush because its official Apple Silicon build is precompiled. OpenSplat, msplat source builds, and splat-apple require Apple's Metal compiler; the wizard detects this and explains how to install full Xcode when it cannot proceed automatically.

To expose an existing Homebrew COLMAP installation manually:

```bash
mkdir -p COLMAP/bin
ln -s "$(command -v colmap)" COLMAP/bin/colmap
```

You can still install trainers manually by following their upstream instructions. Different trainers have different dependencies, convergence behavior, checkpoint support, and memory requirements.

## Start the CLI

```bash
./3dgs
```

The main menu provides:

```text
1) Create project
2) Extract images from video
3) Estimate camera poses with COLMAP
4) Select trainer and train Gaussian PLY
5) Show project status
6) Check and update trainers
7) Process 360 video (integrated LichtFeld pipeline)
8) Install or repair dependencies and trainers
0) Exit
```

## Standard photo or perspective-video workflow

Create a project, then place photos in:

```text
projects/<project>/images/
```

For an ordinary perspective video, option 2 extracts frames with FFmpeg. Option 3 runs a high-quality sparse COLMAP reconstruction with GPU feature extraction disabled for Apple Silicon compatibility. The result is stored at:

```text
projects/<project>/
├── images/
├── database.db
└── sparse/
```

After camera poses are ready, option 4 asks which installed trainer to run.

## Integrated LichtFeld 360 workflow

For an Insta360 or similar camera, export a stitched 2:1 equirectangular MP4. Open `./3dgs`, select option 7, choose the project, and enter the video path. No LichtFeld Studio window or manual plugin export is required.

The integrated workflow performs:

```text
2:1 MP4
  -> best-sharpness frame selection
  -> native EQUIRECTANGULAR COLMAP reconstruction
  -> sequential matching + guided matching + loop closure
  -> pose propagation into perspective views
  -> validated Pinhole COLMAP training dataset
```

The default quality profile uses a 2-second interval, 20 perspective views per source frame, and 1920-pixel crops. Medium (16 views) and Ultra (24 views) are also available. More views, larger crops, and denser frame selection can use substantially more CPU time, memory, and storage.

Each attempt is isolated under:

```text
projects/<project>/preprocess/lichtfeld360/runs/<timestamp-pid>/
```

Only a successful Pinhole result replaces the project's `.dataset-path`. A failed run keeps its log and intermediate data for diagnosis without changing the previously selected dataset. The processor never chooses or starts a trainer; after it succeeds, select option 4 and choose any installed trainer.

FullCircle operator/tripod masking is optional and can be added through menu option 8. Its model files download on first use. SAM 3 masking is not enabled on the current macOS runtime because its upstream package requires Triton and gated model weights.

## Output structure

Trainer results stay separated:

```text
projects/<project>/output/
├── Brush/
├── msplat/
├── OpenSplat/
└── splat-apple/
```

The default prompt is 30,000 steps for consistency, but identical step counts are not performance-equivalent between trainers. `splat-apple` displays an additional warning because its upstream default is much lower.

## Trainer updates

The CLI can check for trainer updates at startup or through option 6. Updates require explicit confirmation. The updater refuses to change trainer installations while a matching training process is running.

## Masks

The integrated LichtFeld pipeline can generate a `masks/` directory when FullCircle is selected. Whether those masks are used during training depends on the selected trainer. Brush supports a dataset-level `masks/` folder; other trainers may ignore it.

## Third-party software

All linked projects are independent third-party software and retain their own licenses and distribution terms. See [THIRD_PARTY.md](THIRD_PARTY.md). The repository includes only the GPL-compatible standalone adapter; setup clones the official LichtFeld plugin source locally. No third-party binaries or model weights are committed.
