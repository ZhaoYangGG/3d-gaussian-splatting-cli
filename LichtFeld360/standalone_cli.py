#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Standalone macOS entrypoint for the LichtFeld 360 processing core."""

from __future__ import annotations

import argparse
import json
import logging
import os
import sys
import threading
import time
from pathlib import Path


INTEGRATION_DIR = Path(__file__).resolve().parent
PLUGIN_DIR = INTEGRATION_DIR / "plugin"
if not (PLUGIN_DIR / "core").is_dir():
    raise RuntimeError(f"LichtFeld plugin source is missing: {PLUGIN_DIR}")
sys.path.insert(0, str(PLUGIN_DIR))
os.environ.setdefault("LICHTFELD360_STANDALONE", "1")
os.environ.setdefault("LICHTFELD360_PYTHON", sys.executable)
os.environ.setdefault("LICHTFELD360_FFMPEG", "/opt/homebrew/bin/ffmpeg")
os.environ.setdefault("LICHTFELD360_FFPROBE", "/opt/homebrew/bin/ffprobe")
os.environ.setdefault("HF_HOME", str(INTEGRATION_DIR / "cache" / "huggingface"))
os.environ.setdefault("TORCH_HOME", str(INTEGRATION_DIR / "cache" / "torch"))
os.environ.setdefault("YOLO_CONFIG_DIR", str(INTEGRATION_DIR / "cache" / "ultralytics"))
os.environ.setdefault("MPLCONFIGDIR", str(INTEGRATION_DIR / "cache" / "matplotlib"))
os.environ.setdefault("XDG_CACHE_HOME", str(INTEGRATION_DIR / "cache" / "xdg"))
# PyTorch and pycolmap/OpenCV ship separate libomp copies on arm64 macOS.
# The standalone process is isolated from every trainer, so permit those
# plugin-local runtimes to coexist here.
os.environ.setdefault("KMP_DUPLICATE_LIB_OK", "TRUE")


def configure_macos_standalone_runtime() -> None:
    """Adapt the unmodified LichtFeld host plugin to a standalone CPU Mac."""
    import pycolmap
    import core.pycolmap_guard as pycolmap_guard

    # The host guard requires a CUDA wheel because LichtFeld Studio is
    # Windows/CUDA. The standalone Mac integration intentionally uses the
    # plugin-local CPU wheel.
    pycolmap_guard.verify_pycolmap_provenance = lambda _module: None
    pycolmap_guard.check_loaded_pycolmap = lambda: None

    import core.colmap_runner as colmap_runner

    colmap_runner.verify_pycolmap_provenance = lambda _module: None
    colmap_runner._VENV_PYTHON = sys.executable
    original_try_set_attr = colmap_runner._try_set_attr

    def cpu_safe_try_set_attr(obj, attr: str, value) -> bool:
        if (
            attr == "use_gpu"
            and value is True
            and not bool(getattr(pycolmap, "has_cuda", False))
        ):
            original_try_set_attr(obj, attr, False)
            return False
        return original_try_set_attr(obj, attr, value)

    colmap_runner._try_set_attr = cpu_safe_try_set_attr

    import core.sharpest_extractor as sharpest_extractor

    sharpest_extractor._FFMPEG = os.environ["LICHTFELD360_FFMPEG"]
    sharpest_extractor._FFPROBE = os.environ["LICHTFELD360_FFPROBE"]

    # The host plugin defaults every ML backend to CUDA. Route optional
    # masking to Metal when PyTorch exposes MPS, otherwise use CPU.
    try:
        import torch

        masking_device = "mps" if torch.backends.mps.is_available() else "cpu"
        import core.backends as backends
        import core.masker as masker

        original_sam3_backend = backends.Sam3Backend

        def standalone_sam3_backend(*args, **kwargs):
            kwargs.setdefault("device", masking_device)
            return original_sam3_backend(*args, **kwargs)

        def standalone_get_backend(preference=None):
            if preference == "sam3" and backends.HAS_SAM3 and backends.HAS_TORCH:
                return standalone_sam3_backend()
            if (
                preference in (None, "yolo_sam1")
                and backends.HAS_YOLO
                and backends.HAS_SAM1
                and backends.HAS_TORCH
            ):
                return backends.YoloSamBackend(device=masking_device)
            return None

        def standalone_get_video_backend(
            preference=None, fallback_image_backend=None, targets=None
        ):
            if backends.HAS_SAM2 and backends.HAS_TORCH and preference != "fallback":
                return backends.Sam2VideoBackend(device=masking_device)
            if fallback_image_backend is not None:
                return backends.FallbackVideoBackend(
                    fallback_image_backend, targets or ["person"]
                )
            return None

        backends.Sam3Backend = standalone_sam3_backend
        backends.get_backend = standalone_get_backend
        backends.get_video_backend = standalone_get_video_backend
        masker.get_backend = standalone_get_backend
    except ImportError:
        pass


configure_macos_standalone_runtime()

import core.pipeline as pipeline_module  # noqa: E402

pipeline_module.check_loaded_pycolmap = lambda: None
PipelineConfig = pipeline_module.PipelineConfig
PipelineJob = pipeline_module.PipelineJob
PipelineResult = pipeline_module.PipelineResult


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description=(
            "Process a stitched 2:1 equirectangular video into a standard "
            "Pinhole COLMAP dataset using the LichtFeld 360 pipeline."
        )
    )
    parser.add_argument("--video", required=True)
    parser.add_argument("--output", required=True)
    parser.add_argument("--interval", type=float, default=2.0)
    parser.add_argument(
        "--sharpness", choices=("none", "basic", "better", "best"), default="best"
    )
    parser.add_argument(
        "--blur-metric", choices=("tenengrad", "laplacian"), default="tenengrad"
    )
    parser.add_argument(
        "--preset", choices=("cubemap", "low", "medium", "high", "ultra"),
        default="medium",
    )
    parser.add_argument("--crop-size", type=int, default=1920)
    parser.add_argument("--jpeg-quality", type=int, default=95)
    parser.add_argument(
        "--training-output", choices=("pinhole", "both"), default="pinhole"
    )
    parser.add_argument(
        "--masking", choices=("none", "fullcircle", "sam3"), default="none"
    )
    parser.add_argument("--mask-prompt", action="append", default=[])
    parser.add_argument(
        "--matcher", choices=("sequential", "exhaustive"), default="sequential"
    )
    parser.add_argument("--sequential-overlap", type=int, default=10)
    parser.add_argument("--guided-matching", action="store_true")
    parser.add_argument("--loop-closure", action="store_true")
    parser.add_argument("--start-sec", type=float)
    parser.add_argument("--end-sec", type=float)
    return parser.parse_args()


def validate_video(path: Path) -> tuple[int, int]:
    import cv2

    if not path.is_file():
        raise ValueError(f"Video not found: {path}")
    capture = cv2.VideoCapture(str(path))
    try:
        if not capture.isOpened():
            raise ValueError(f"Could not open video: {path}")
        width = int(capture.get(cv2.CAP_PROP_FRAME_WIDTH))
        height = int(capture.get(cv2.CAP_PROP_FRAME_HEIGHT))
    finally:
        capture.release()
    if width <= 0 or height <= 0:
        raise ValueError("Could not read the video dimensions")
    ratio = width / height
    if abs(ratio - 2.0) > 0.04:
        raise ValueError(
            f"Expected a stitched 2:1 equirectangular video, got {width}x{height} "
            f"(aspect ratio {ratio:.3f})"
        )
    return width, height


def main() -> int:
    args = parse_args()
    video_path = Path(args.video).expanduser().resolve()
    output_dir = Path(args.output).expanduser().resolve()

    if args.interval <= 0:
        raise ValueError("--interval must be greater than zero")
    if args.crop_size < 256:
        raise ValueError("--crop-size must be at least 256")
    if not 1 <= args.jpeg_quality <= 100:
        raise ValueError("--jpeg-quality must be between 1 and 100")
    if not 2 <= args.sequential_overlap <= 20:
        raise ValueError("--sequential-overlap must be between 2 and 20")
    if args.loop_closure:
        vocab_tree = (
            PLUGIN_DIR
            / "lib"
            / "vocab_tree_faiss_flickr100K_words256K.bin"
        )
        if not vocab_tree.is_file():
            raise RuntimeError(
                "Loop closure requires the COLMAP FAISS vocabulary tree. "
                "Run scripts/setup.sh to install or repair the 360 runtime."
            )

    width, height = validate_video(video_path)
    if args.masking != "none":
        from core.setup_checks import (
            is_operator_masking_ready,
            is_sam3_masking_ready,
        )

        if args.masking == "fullcircle" and not is_operator_masking_ready():
            raise RuntimeError(
                "FullCircle masking is not ready. Install the optional masking "
                "runtime (torch, ultralytics, segment-anything, and sam2), then retry."
            )
        if args.masking == "sam3" and not is_sam3_masking_ready():
            raise RuntimeError(
                "SAM 3 masking is not ready. Its runtime, approved Hugging Face "
                "access, and downloaded facebook/sam3 weights are required."
            )

    output_dir.mkdir(parents=True, exist_ok=False)

    log_path = output_dir / "standalone-pipeline.log"
    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s %(levelname)s %(name)s: %(message)s",
        handlers=(logging.StreamHandler(), logging.FileHandler(log_path, encoding="utf-8")),
    )

    prompts = args.mask_prompt or ["person", "tripod"]
    masking_enabled = args.masking != "none"
    masking_method = "sam3_cubemap" if args.masking == "sam3" else "fullcircle"

    config = PipelineConfig(
        video_path=str(video_path),
        output_dir=str(output_dir),
        interval=args.interval,
        extraction_sharpness=args.sharpness,
        blur_metric=args.blur_metric,
        quality=args.jpeg_quality,
        start_sec=args.start_sec,
        end_sec=args.end_sec,
        enable_masking=masking_enabled,
        masking_method=masking_method,
        mask_prompts=prompts,
        enable_overlap_masks=True,
        preset_name=args.preset,
        output_size=args.crop_size,
        jpeg_quality=args.jpeg_quality,
        output_mode="erp_native",
        input_type="erp",
        training_output=args.training_output,
        keep_extracted_data=True,
        colmap_matcher=args.matcher,
        colmap_match_budget_tier="default",
        sift_preset="high",
        sift_max_features=8192,
        sift_max_image_size=None,
        colmap_feature_type="sift",
        colmap_matcher_type="bruteforce",
        colmap_mapper="incremental",
        colmap_ba_solver="ceres",
        loop_detection=args.loop_closure,
        colmap_sequential_overlap=args.sequential_overlap,
        colmap_guided_matching=args.guided_matching,
    )

    print(f"Input: {video_path}", flush=True)
    print(f"Video: {width}x{height} equirectangular", flush=True)
    print(f"Output: {output_dir}", flush=True)
    print(
        f"Settings: interval={args.interval:g}s, sharpness={args.sharpness}, "
        f"preset={args.preset}, crop={args.crop_size}, masking={args.masking}",
        flush=True,
    )

    completion = threading.Event()
    result_holder: list[PipelineResult] = []
    last_report = {"stage": "", "bucket": -1}

    def on_progress(stage: str, progress: float, status: str) -> None:
        bucket = int(progress // 5) * 5
        if stage != last_report["stage"] or bucket != last_report["bucket"]:
            print(f"[{progress:5.1f}%] {stage}: {status}", flush=True)
            last_report.update(stage=stage, bucket=bucket)

    def on_complete(result: PipelineResult) -> None:
        result_holder.append(result)
        completion.set()

    job = PipelineJob(config, on_progress=on_progress, on_complete=on_complete)
    job.start()
    try:
        while not completion.wait(0.25):
            if not job.is_running and not result_holder:
                raise RuntimeError("The pipeline stopped without returning a result")
    except KeyboardInterrupt:
        print("Cancellation requested; waiting for the active stage to stop...", flush=True)
        job.cancel()
        while job.is_running:
            time.sleep(0.25)
        return 130

    result = result_holder[0]
    summary_path = output_dir / "pipeline-result.json"
    summary = {
        "success": result.success,
        "error": result.error,
        "source_frames": result.num_source_frames,
        "output_images": result.num_output_images,
        "aligned_cameras": result.num_aligned_cameras,
        "registered_frames": result.num_registered_frames,
        "elapsed_sec": result.elapsed_sec,
        "preset": result.preset_signature,
    }

    if not result.success:
        summary_path.write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
        print(f"360 processing failed: {result.error}", file=sys.stderr, flush=True)
        return 1

    dataset_dir = (
        output_dir / "colmap" / "pinhole"
        if args.training_output == "both"
        else output_dir / "colmap"
    )
    required = (
        dataset_dir / "images",
        dataset_dir / "sparse" / "0",
    )
    missing = [str(path) for path in required if not path.exists()]
    if missing:
        raise RuntimeError(
            "Pipeline reported success but the Pinhole dataset is incomplete: "
            + ", ".join(missing)
        )

    summary["dataset_path"] = str(dataset_dir)
    summary_path.write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
    (output_dir / "training-dataset-path.txt").write_text(
        str(dataset_dir) + "\n", encoding="utf-8"
    )

    print("360 processing completed successfully.", flush=True)
    print(f"Training dataset: {dataset_dir}", flush=True)
    print(f"Source frames: {result.num_source_frames}", flush=True)
    print(f"Pinhole training images: {result.num_output_images}", flush=True)
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(f"Error: {exc}", file=sys.stderr)
        raise SystemExit(1)
