"""H11 server-only product image validation. No network or database access.

Run in a bounded worker process. The caller must authenticate and authorize
before reading untrusted bytes. Never trust browser MIME, dimensions or hashes.
Only the canonical output (not the original upload) may reach Storage.
"""
from dataclasses import dataclass
import hashlib
from io import BytesIO
from typing import BinaryIO
from uuid import UUID, uuid4

from PIL import Image, ImageFile, UnidentifiedImageError, __version__ as PILLOW_VERSION

WIDTH, HEIGHT = 896, 1200
MAX_BYTES = 2 * 1024 * 1024
FORMATS = {"image/jpeg": ("JPEG", "jpg"), "image/png": ("PNG", "png"),
           "image/webp": ("WEBP", "webp")}
VALIDATOR_VERSION = "h11-media-v1-pillow-" + PILLOW_VERSION


class InvalidPhoto(ValueError):
    """Only stable codes cross the service boundary, never decoder details."""


@dataclass(frozen=True, slots=True)
class ValidatedPhoto:
    body: bytes
    mime: str
    extension: str
    width: int
    height: int
    input_sha256: str
    sha256: str
    size_bytes: int
    validator_version: str


def read_bounded(stream: BinaryIO) -> bytes:
    # Transport/proxy must separately enforce request limits and read deadlines.
    parts = bytearray()
    while len(parts) <= MAX_BYTES:
        chunk = stream.read(min(65536, MAX_BYTES + 1 - len(parts)))
        if not isinstance(chunk, bytes):
            raise InvalidPhoto("INVALID_BODY")
        if not chunk:
            break
        parts.extend(chunk)
        if len(parts) > MAX_BYTES:
            raise InvalidPhoto("INPUT_TOO_LARGE")
    if not parts:
        raise InvalidPhoto("EMPTY_BODY")
    return bytes(parts)


def _signature(raw: bytes, mime: str) -> bool:
    if mime == "image/jpeg":
        return raw.startswith(b"\xff\xd8\xff")
    if mime == "image/png":
        return raw.startswith(b"\x89PNG\r\n\x1a\n")
    return len(raw) >= 12 and raw[:4] == b"RIFF" and raw[8:12] == b"WEBP"


def _shape(im: Image.Image, fmt: str) -> None:
    if im.format != fmt:
        raise InvalidPhoto("FORMAT_MISMATCH")
    if im.size != (WIDTH, HEIGHT):
        raise InvalidPhoto("INVALID_DIMENSIONS")
    if getattr(im, "n_frames", 1) != 1 or getattr(im, "is_animated", False):
        raise InvalidPhoto("ANIMATION_NOT_ALLOWED")
    if im.mode not in ("RGB", "RGBA", "L", "LA", "P"):
        raise InvalidPhoto("UNSUPPORTED_COLOR_MODE")


def validate_photo(raw: bytes, declared_mime: str) -> ValidatedPhoto:
    if not isinstance(raw, bytes) or not raw:
        raise InvalidPhoto("INVALID_BODY")
    if len(raw) > MAX_BYTES:
        raise InvalidPhoto("INPUT_TOO_LARGE")
    if not isinstance(declared_mime, str) or declared_mime not in FORMATS:
        raise InvalidPhoto("UNSUPPORTED_FORMAT")
    fmt, ext = FORMATS[declared_mime]
    if not _signature(raw, declared_mime):
        raise InvalidPhoto("FORMAT_MISMATCH")
    # Do not silently run a permissive decoder if another module changes this.
    if ImageFile.LOAD_TRUNCATED_IMAGES:
        raise RuntimeError("Unsafe decoder configuration")
    try:
        with Image.open(BytesIO(raw), formats=[fmt]) as check:
            _shape(check, fmt)
            check.verify()
        with Image.open(BytesIO(raw), formats=[fmt]) as decoded:
            _shape(decoded, fmt)
            decoded.load()
            # PNG getexif() can load pixels; only inspect after the separate verify pass.
            if decoded.getexif().get(274, 1) != 1:
                raise InvalidPhoto("INVALID_ORIENTATION")
            alpha = decoded.mode in ("RGBA", "LA") or "transparency" in decoded.info
            if fmt == "JPEG" and alpha:
                raise InvalidPhoto("UNSUPPORTED_COLOR_MODE")
            # A new pixel buffer intentionally drops EXIF, XMP, comments and ICC.
            # Color-profile normalization is a future commercial-quality gate.
            mode = "RGBA" if alpha else "RGB"
            with decoded.convert(mode) as pixels, Image.new(mode, (WIDTH, HEIGHT)) as clean:
                clean.paste(pixels)
                output = BytesIO()
                options = {"JPEG": {"quality": 90, "subsampling": 0},
                           "PNG": {"compress_level": 6},
                           "WEBP": {"quality": 90, "method": 4}}[fmt]
                clean.save(output, format=fmt, **options)
        body = output.getvalue()
        if len(body) > MAX_BYTES:
            raise InvalidPhoto("OUTPUT_TOO_LARGE")
        with Image.open(BytesIO(body), formats=[fmt]) as result:
            _shape(result, fmt)
            result.load()
    except InvalidPhoto:
        raise
    except (OSError, ValueError, SyntaxError, OverflowError, UnidentifiedImageError,
            Image.DecompressionBombError) as exc:
        raise InvalidPhoto("INVALID_IMAGE") from exc
    return ValidatedPhoto(body, declared_mime, ext, WIDTH, HEIGHT,
                          hashlib.sha256(raw).hexdigest(),
                          hashlib.sha256(body).hexdigest(), len(body),
                          VALIDATOR_VERSION)


def new_object_path(product_id: str, photo: ValidatedPhoto) -> str:
    # New immutable key: never accept a client path or overwrite an existing key.
    if not isinstance(product_id, str):
        raise InvalidPhoto("INVALID_PRODUCT")
    try:
        product = UUID(product_id)
    except ValueError as exc:
        raise InvalidPhoto("INVALID_PRODUCT") from exc
    if product.int == 0 or str(product) != product_id:
        raise InvalidPhoto("INVALID_PRODUCT")
    if not isinstance(photo, ValidatedPhoto) or FORMATS.get(photo.mime, (None, None))[1] != photo.extension:
        raise InvalidPhoto("INVALID_VALIDATION")
    return f"products/{product}/{uuid4()}.{photo.extension}"
