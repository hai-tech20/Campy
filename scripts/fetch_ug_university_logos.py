#!/usr/bin/env python3
"""Fetch, normalize, and manifest Ugandan university logo assets."""

from __future__ import annotations

import argparse
import json
import re
import sys
import time
import unicodedata
from datetime import datetime, timezone
from io import BytesIO
from pathlib import Path
from typing import Any
from urllib.parse import urlparse

import requests
from PIL import Image, UnidentifiedImageError


ROOT = Path(__file__).resolve().parents[1]
USER_AGENT = (
    "CampyUniversityLogoPipeline/1.0 (Ugandan university logo asset fetcher)"
)
MAX_DOWNLOAD_BYTES = 12 * 1024 * 1024
CANVAS_SIZE = 256
LOGO_BOUND = 216


def slugify(value: str) -> str:
    """Return a stable lowercase filesystem slug."""
    normalized = unicodedata.normalize("NFKD", value)
    ascii_value = normalized.encode("ascii", "ignore").decode("ascii")
    slug = re.sub(r"[^a-z0-9]+", "-", ascii_value.lower()).strip("-")
    return slug or "institution"


def normalize_image(image_bytes: bytes) -> bytes:
    """Normalize an image to a centered, padded 256px transparent PNG."""
    try:
        with Image.open(BytesIO(image_bytes)) as source:
            source.seek(0)
            image = source.convert("RGBA")
    except (UnidentifiedImageError, OSError, ValueError) as error:
        raise ValueError("unsupported or corrupt image") from error

    if image.width < 1 or image.height < 1:
        raise ValueError("image has invalid dimensions")

    alpha_bounds = image.getchannel("A").getbbox()
    if alpha_bounds:
        image = image.crop(alpha_bounds)

    image.thumbnail((LOGO_BOUND, LOGO_BOUND), Image.Resampling.LANCZOS)
    canvas = Image.new("RGBA", (CANVAS_SIZE, CANVAS_SIZE), (0, 0, 0, 0))
    position = ((CANVAS_SIZE - image.width) // 2, (CANVAS_SIZE - image.height) // 2)
    canvas.alpha_composite(image, position)

    output = BytesIO()
    canvas.save(output, format="PNG", optimize=True)
    return output.getvalue()


def validate_wikipedia_logo_candidate(image_bytes: bytes) -> None:
    """Reject obvious landscape page photos before treating them as logos."""
    try:
        with Image.open(BytesIO(image_bytes)) as image:
            ratio = max(image.width, image.height) / min(image.width, image.height)
    except (UnidentifiedImageError, OSError, ValueError, ZeroDivisionError) as error:
        raise ValueError("unsupported Wikipedia page image") from error
    if ratio > 1.55:
        raise ValueError("landscape Wikipedia page image is not logo-like")


def _download(session: requests.Session, url: str, timeout: float) -> bytes:
    response = session.get(
        url,
        timeout=timeout,
        headers={"User-Agent": USER_AGENT, "Accept": "image/*,*/*;q=0.8"},
        stream=True,
    )
    response.raise_for_status()
    chunks: list[bytes] = []
    size = 0
    for chunk in response.iter_content(chunk_size=64 * 1024):
        if not chunk:
            continue
        size += len(chunk)
        if size > MAX_DOWNLOAD_BYTES:
            raise ValueError("image exceeds the 12 MiB download limit")
        chunks.append(chunk)
    if not chunks:
        raise ValueError("empty image response")
    return b"".join(chunks)


def _wikipedia_image(
    session: requests.Session, name: str, timeout: float
) -> bytes | None:
    params = {
        "action": "query",
        "format": "json",
        "prop": "pageimages",
        "pithumbsize": 512,
        "redirects": 1,
        "titles": name,
    }
    for attempt in range(3):
        response = session.get(
            "https://en.wikipedia.org/w/api.php",
            params=params,
            timeout=timeout,
            headers={"User-Agent": USER_AGENT},
        )
        if response.status_code != 429 or attempt == 2:
            response.raise_for_status()
            break
        retry_after = response.headers.get("Retry-After", "")
        try:
            delay = min(max(float(retry_after), 1.0), 30.0)
        except ValueError:
            delay = 2.0 * (attempt + 1)
        print(f"[info] Wikipedia rate limit; retrying in {delay:g}s", file=sys.stderr)
        time.sleep(delay)
    payload = response.json()
    pages = payload.get("query", {}).get("pages", {})
    for page in pages.values():
        thumbnail = page.get("thumbnail", {}).get("source")
        if thumbnail:
            return _download(session, thumbnail, timeout)
    return None


def _favicon_image(
    session: requests.Session, domain: str, timeout: float
) -> bytes | None:
    clean_domain = urlparse(f"https://{domain}").hostname
    if not clean_domain:
        return None
    url = "https://www.google.com/s2/favicons"
    response = session.get(
        url,
        params={"domain": clean_domain, "sz": 256},
        timeout=timeout,
        headers={"User-Agent": USER_AGENT},
        stream=True,
    )
    response.raise_for_status()
    chunks: list[bytes] = []
    size = 0
    for chunk in response.iter_content(chunk_size=64 * 1024):
        if not chunk:
            continue
        size += len(chunk)
        if size > MAX_DOWNLOAD_BYTES:
            raise ValueError("favicon response exceeds the download limit")
        chunks.append(chunk)
    return b"".join(chunks) or None


def _manual_candidates(record: dict[str, Any], manual_dir: Path) -> list[Path]:
    candidates: list[Path] = []
    explicit = record.get("manual_logo")
    if explicit:
        candidate = (manual_dir / str(explicit)).resolve()
        if candidate.parent == manual_dir.resolve():
            candidates.append(candidate)
    slug = record["slug"]
    candidates.extend(manual_dir / f"{slug}{suffix}" for suffix in (".png", ".jpg", ".jpeg", ".webp"))
    return candidates


def process_record(
    record: dict[str, Any],
    session: requests.Session,
    manual_dir: Path,
    output_dir: Path,
    timeout: float,
    previous_source: str | None = None,
) -> dict[str, Any]:
    slug = record["slug"]
    output_path = output_dir / f"{slug}.png"
    selected_source: str | None = None
    image_bytes: bytes | None = None

    for manual_path in _manual_candidates(record, manual_dir):
        if not manual_path.is_file():
            continue
        try:
            image_bytes = manual_path.read_bytes()
            normalize_image(image_bytes)
            selected_source = "manual"
            break
        except (OSError, ValueError) as error:
            print(f"[warn] {manual_path}: {error}", file=sys.stderr)
            image_bytes = None

    if image_bytes is None:
        try:
            candidate = _wikipedia_image(session, record["name"], timeout)
            if candidate:
                validate_wikipedia_logo_candidate(candidate)
                normalize_image(candidate)
                image_bytes = candidate
                selected_source = "wikipedia"
        except (requests.RequestException, ValueError, json.JSONDecodeError) as error:
            print(f"[warn] Wikipedia {record['name']}: {error}", file=sys.stderr)
            image_bytes = None

    if image_bytes is None and previous_source in {"wikipedia", "favicon"}:
        try:
            cached = output_path.read_bytes()
            if previous_source == "wikipedia":
                validate_wikipedia_logo_candidate(cached)
            normalize_image(cached)
            image_bytes = cached
            selected_source = previous_source
            print(f"[info] retaining previous {previous_source} logo for {record['name']}")
        except (OSError, ValueError) as error:
            print(f"[warn] cached logo {record['name']}: {error}", file=sys.stderr)

    if image_bytes is None and record.get("domain"):
        try:
            candidate = _favicon_image(session, str(record["domain"]), timeout)
            if candidate:
                normalize_image(candidate)
                image_bytes = candidate
                selected_source = "favicon"
        except (requests.RequestException, ValueError) as error:
            print(f"[warn] favicon {record['name']}: {error}", file=sys.stderr)
            image_bytes = None

    has_logo = False
    if image_bytes is not None and selected_source is not None:
        try:
            output_path.write_bytes(normalize_image(image_bytes))
            has_logo = True
        except (OSError, ValueError) as error:
            print(f"[warn] normalize {record['name']}: {error}", file=sys.stderr)
            selected_source = None

    return {
        "slug": slug,
        "name": record["name"],
        "abbreviation": record.get("abbreviation") or None,
        "domain": record.get("domain") or None,
        "city": record.get("city") or None,
        "district": record.get("district") or None,
        "latitude": record.get("latitude"),
        "longitude": record.get("longitude"),
        "logo_path": f"public/logos/universities/{slug}.png" if has_logo else None,
        "source": selected_source if has_logo else None,
        "has_logo": has_logo,
    }


def load_catalog(path: Path) -> list[dict[str, Any]]:
    document = json.loads(path.read_text(encoding="utf-8"))
    records = document.get("institutions", []) if isinstance(document, dict) else document
    if not isinstance(records, list):
        raise ValueError("catalog must be a JSON array or contain an institutions array")

    normalized: list[dict[str, Any]] = []
    seen: set[str] = set()
    for item in records:
        if not isinstance(item, dict) or not str(item.get("name", "")).strip():
            print("[warn] skipping catalog entry without a name", file=sys.stderr)
            continue
        record = dict(item)
        record["name"] = str(record["name"]).strip()
        record["slug"] = slugify(str(record.get("slug") or record["name"]))
        if record["slug"] in seen:
            print(f"[warn] duplicate slug {record['slug']}; skipping", file=sys.stderr)
            continue
        seen.add(record["slug"])
        normalized.append(record)
    return normalized


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--catalog", type=Path, default=ROOT / "data/ug_institutions.json")
    parser.add_argument("--manual-dir", type=Path, default=ROOT / "manual_raw")
    parser.add_argument("--output-dir", type=Path, default=ROOT / "public/logos/universities")
    parser.add_argument("--timeout", type=float, default=18.0)
    parser.add_argument("--delay", type=float, default=1.5)
    args = parser.parse_args()

    try:
        records = load_catalog(args.catalog)
    except (OSError, json.JSONDecodeError, ValueError) as error:
        parser.error(str(error))

    args.manual_dir.mkdir(parents=True, exist_ok=True)
    args.output_dir.mkdir(parents=True, exist_ok=True)
    session = requests.Session()
    previous_sources: dict[str, str] = {}
    previous_manifest_path = args.output_dir / "manifest.json"
    try:
        previous_manifest = json.loads(
            previous_manifest_path.read_text(encoding="utf-8")
        )
        previous_sources = {
            item["slug"]: item["source"]
            for item in previous_manifest.get("institutions", [])
            if item.get("has_logo") and item.get("source") in {"wikipedia", "favicon"}
        }
    except (OSError, json.JSONDecodeError, AttributeError, TypeError):
        pass
    results: list[dict[str, Any]] = []

    for index, record in enumerate(records):
        result = process_record(
            record,
            session,
            args.manual_dir,
            args.output_dir,
            args.timeout,
            previous_sources.get(record["slug"]),
        )
        results.append(result)
        label = result["source"] or "no-logo"
        print(f"[{index + 1}/{len(records)}] {result['name']}: {label}")
        if index + 1 < len(records) and args.delay > 0:
            time.sleep(args.delay)

    source_document = json.loads(args.catalog.read_text(encoding="utf-8"))
    manifest = {
        "generated_at": datetime.now(timezone.utc).isoformat(),
        "catalog_source": source_document.get("catalog_source")
        if isinstance(source_document, dict)
        else None,
        "catalog_note": source_document.get("catalog_note")
        if isinstance(source_document, dict)
        else None,
        "institutions": results,
    }
    manifest_path = args.output_dir / "manifest.json"
    manifest_path.write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    print(f"Wrote {manifest_path} ({sum(item['has_logo'] for item in results)}/{len(results)} logos)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())