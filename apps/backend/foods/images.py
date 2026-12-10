from __future__ import annotations

import io
import warnings

from PIL import Image

from foods.models import FoodItem

MAX_IMAGE_BYTES = 5 * 1024 * 1024
# A few KB of compressed PNG can declare a bitmap of hundreds of MB, so the
# byte cap alone does not bound decode memory; this caps it per request.
MAX_IMAGE_PIXELS = 40_000_000
# Large enough for the app's food thumbnails and detail header.
MAX_IMAGE_EDGE = 1024
_ALLOWED_CONTENT_TYPES = {"image/jpeg", "image/png", "image/webp"}
_ALLOWED_FORMATS = ("JPEG", "PNG", "WEBP")
_TOO_LARGE = "Image dimensions are too large."
_INVALID = "File is not a valid image."


def images_ok(item: FoodItem) -> bool:
    return bool(item.image) and item.image_status == FoodItem.IMAGE_STATUS_OK


def _open_bounded(raw: bytes) -> Image.Image:
    # Pillow's own bomb guard fires inside Image.open: an error above ~179M px
    # and only a warning between ~89M and ~179M px, which would otherwise end up
    # as a log line while the request goes on. Escalating it here keeps every
    # bomb a 400. The filter swap is process-global, which is safe only because
    # gunicorn runs sync (single-threaded) workers. Pillow's global
    # Image.MAX_IMAGE_PIXELS is deliberately left alone (KAN-149 decision).
    with warnings.catch_warnings():
        warnings.simplefilter("error", Image.DecompressionBombWarning)
        try:
            # Only the decoders behind the allowed content types: Pillow
            # would otherwise sniff and parse any format it knows (TIFF, ICO,
            # PSD, EPS…) whatever the client declared.
            img = Image.open(io.BytesIO(raw), formats=_ALLOWED_FORMATS)
        except (Image.DecompressionBombError, Image.DecompressionBombWarning) as exc:
            raise ValueError(_TOO_LARGE) from exc
        except Exception as exc:
            raise ValueError(_INVALID) from exc
    # Image.open has parsed only the header here, so this rejects a bomb
    # before verify()/convert() let any decoder allocate the bitmap.
    width, height = img.size
    if width <= 0 or height <= 0:
        raise ValueError(_INVALID)
    if width * height > MAX_IMAGE_PIXELS:
        raise ValueError(_TOO_LARGE)
    return img


def validate_and_normalize_image(raw: bytes, declared_ct: str) -> bytes:
    ct = declared_ct.split(";")[0].strip().lower()
    if ct not in _ALLOWED_CONTENT_TYPES:
        raise ValueError(f"Unsupported image content type: {ct!r}.")
    if len(raw) > MAX_IMAGE_BYTES:
        raise ValueError("Image exceeds maximum allowed size.")
    header = _open_bounded(raw)
    try:
        header.verify()
    except Exception as exc:
        raise ValueError(_INVALID) from exc
    # verify() leaves the image unusable, so decode from a fresh handle.
    img = _open_bounded(raw)
    try:
        # JPEG can decode at a reduced DCT scale (still >= the target edge),
        # which keeps peak memory well below the full-size bitmap; other
        # formats ignore this.
        img.draft("RGB", (MAX_IMAGE_EDGE, MAX_IMAGE_EDGE))
        # Convert before resizing: palette/1-bit images would otherwise be
        # resized with nearest-neighbour instead of LANCZOS.
        img = img.convert("RGB")
        img.thumbnail((MAX_IMAGE_EDGE, MAX_IMAGE_EDGE), Image.Resampling.LANCZOS)
        out = io.BytesIO()
        img.save(out, format="JPEG", quality=85, optimize=True)
    except Exception as exc:
        # verify() does not decode pixel data (e.g. a truncated JPEG passes
        # it), and the encoder can still refuse a degenerate bitmap, so a
        # broken body can fail anywhere here; that is a bad upload, not a
        # server error.
        raise ValueError(_INVALID) from exc
    return out.getvalue()


def safe_signature(signature: str | None) -> str:
    if not signature:
        return "image"
    safe = "".join(
        char for char in signature if char.isalnum() or char in ("-", "_", ".")
    )
    return safe or "image"
