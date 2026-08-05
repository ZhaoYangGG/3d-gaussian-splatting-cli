# 3D Gaussian Splatting CLI for Apple Silicon

A small, trainer-neutral macOS command-line workflow for:

- organizing 3D Gaussian Splatting projects outside trainer repositories;
- extracting frames from ordinary video;
- estimating camera poses with COLMAP;
- linking Pinhole datasets produced by the LichtFeld Studio 360 Camera Plugin;
- choosing an installed trainer at run time; and
- keeping each trainer's PLY output in a separate project directory.

The repository contains orchestration and guided installation scripts. It does **not** vendor COLMAP, LichtFeld Studio, trainer source trees, Python environments, model weights, compiled binaries, datasets, or generated PLY files. The first-run installer downloads selected third-party components from their official sources only after confirmation.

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
4. recommends Brush as the smallest and easiest first trainer;
5. optionally installs msplat, OpenSplat, or splat-apple; and
6. validates the installed executables before enabling training.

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
- one or more trainers installed in the layout above

Allow approximately 1-3 GB for the core Homebrew packages and shared dependencies. Trainer storage varies: Brush is roughly 200 MB; msplat is usually a few hundred MB; OpenSplat and splat-apple can each require roughly 1-3 GB once build or Python dependencies are included. Exact sizes vary by macOS and upstream versions.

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
7) Link LichtFeld 360 Camera Plugin output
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

## LichtFeld 360 Camera Plugin bridge

Use the [LichtFeld 360 Camera Plugin](https://github.com/alexmgee/lichtfeld-360-plugin) as a preprocessing stage for stitched 2:1 equirectangular video or supported 360-camera sources.

1. Create a project with this CLI.
2. In the plugin, select `Pinhole` or `Both` as the training output.
3. Select `Process Only`.
4. Use this output path:

   ```text
   projects/<project>/preprocess/lichtfeld360
   ```

5. After processing finishes, run `./3dgs` and select option 7.
6. Select option 4 and choose any detected trainer.

The bridge detects all of these layouts:

```text
<output>/colmap/pinhole/   # Both output
<output>/colmap/           # Pinhole-only output
<selected>/                # dataset root selected directly
```

The selected dataset must contain `images/` and a valid COLMAP sparse model. Native `EQUIRECTANGULAR` and fisheye camera models are rejected because the installed trainers expect a perspective/Pinhole dataset.

Linking writes only a `.dataset-path` pointer inside the project. It does not copy or delete the potentially large image dataset, and it does not run COLMAP again.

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

The LichtFeld plugin can include a `masks/` directory. Whether it is used depends on the selected trainer. For example, Brush explicitly supports a dataset-level `masks/` folder; other trainers may ignore it.

## Third-party software

All linked projects are independent third-party software and retain their own licenses and distribution terms. See [THIRD_PARTY.md](THIRD_PARTY.md). No third-party source code, binaries, or model weights are included here.
