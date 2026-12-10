import io
import struct
import warnings
import zlib

import pytest
from PIL import Image, ImageFile, PngImagePlugin

from foods import images
from foods.images import MAX_IMAGE_BYTES, MAX_IMAGE_PIXELS, validate_and_normalize_image


def _make_jpeg(size: tuple[int, int] = (1, 1)) -> bytes:
    buf = io.BytesIO()
    Image.new("RGB", size, color=(255, 0, 0)).save(buf, format="JPEG")
    return buf.getvalue()


def _png_chunk(kind: bytes, data: bytes) -> bytes:
    body = kind + data
    return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body))


def _png_header_only(width: int, height: int) -> bytes:
    # A syntactically valid 1-bit greyscale PNG whose IHDR claims any size but
    # carries no pixel data: lets the tests probe thresholds far above what
    # could be allocated, at a cost of ~60 bytes.
    ihdr = struct.pack(">IIBBBBB", width, height, 1, 0, 0, 0, 0)
    return (
        b"\x89PNG\r\n\x1a\n"
        + _png_chunk(b"IHDR", ihdr)
        + _png_chunk(b"IDAT", zlib.compress(b""))
        + _png_chunk(b"IEND", b"")
    )


def _decode(raw: bytes, ct: str = "image/jpeg") -> Image.Image:
    out = validate_and_normalize_image(raw, ct)
    img = Image.open(io.BytesIO(out))
    img.load()
    return img


@pytest.fixture
def decode_calls(monkeypatch: pytest.MonkeyPatch) -> list[str]:
    """Records every entry point that would decode or verify pixel data."""
    calls: list[str] = []

    def spy(name: str, original):  # type: ignore[no-untyped-def]
        def wrapper(self, *args, **kwargs):  # type: ignore[no-untyped-def]
            calls.append(name)
            return original(self, *args, **kwargs)

        return wrapper

    targets = [
        (Image.Image, "load"),
        (Image.Image, "convert"),
        (ImageFile.ImageFile, "load"),
        (ImageFile.ImageFile, "verify"),
        (PngImagePlugin.PngImageFile, "verify"),
        (PngImagePlugin.PngImageFile, "load_prepare"),
    ]
    for owner, attr in targets:
        monkeypatch.setattr(
            owner, attr, spy(f"{owner.__name__}.{attr}", owner.__dict__[attr])
        )
    return calls


def test_bomb_png_rejected_from_header_without_decoding(
    decode_calls: list[str],
) -> None:
    buf = io.BytesIO()
    Image.new("1", (10000, 10000)).save(buf, format="PNG")
    raw = buf.getvalue()
    assert len(raw) < MAX_IMAGE_BYTES
    decode_calls.clear()  # building the fixture image itself loads it

    with warnings.catch_warnings(record=True) as caught:
        warnings.simplefilter("always")
        with pytest.raises(ValueError, match="^Image dimensions are too large.$"):
            validate_and_normalize_image(raw, "image/png")

    assert decode_calls == []
    assert not [w for w in caught if issubclass(w.category, Warning)]


@pytest.mark.parametrize(
    "size",
    [
        # Above our cap but below Pillow's own warning threshold (~89M).
        (MAX_IMAGE_PIXELS + 1, 1),
        (8000, 8000),
        # Pillow's warning band (~89M-179M): must not leak as a log warning.
        (10000, 10000),
        # Above Pillow's error threshold (~179M): DecompressionBombError at open.
        (20000, 20000),
        (2**31 - 1, 2**31 - 1),
    ],
)
def test_oversized_headers_all_map_to_value_error(
    size: tuple[int, int], decode_calls: list[str]
) -> None:
    pixels_cap_before = Image.MAX_IMAGE_PIXELS

    with warnings.catch_warnings(record=True) as caught:
        warnings.simplefilter("always")
        with pytest.raises(ValueError, match="^Image dimensions are too large.$"):
            validate_and_normalize_image(_png_header_only(*size), "image/png")

    assert decode_calls == []
    assert caught == []
    assert Image.MAX_IMAGE_PIXELS == pixels_cap_before


def test_header_at_pixel_cap_is_not_rejected_as_too_large() -> None:
    # Exactly at the cap passes the dimension check; this header has no pixel
    # data, so it then fails as an invalid image rather than a bomb.
    with pytest.raises(ValueError, match="^File is not a valid image.$"):
        validate_and_normalize_image(_png_header_only(MAX_IMAGE_PIXELS, 1), "image/png")


def test_large_jpeg_downscaled_to_max_edge_keeping_aspect() -> None:
    img = _decode(_make_jpeg((3000, 1500)))

    assert img.format == "JPEG"
    assert img.mode == "RGB"
    assert max(img.size) == 1024
    assert abs(img.size[1] - 512) <= 1


def test_large_portrait_png_downscaled_on_height() -> None:
    buf = io.BytesIO()
    Image.new("RGB", (900, 2400), color=(0, 128, 0)).save(buf, format="PNG")

    img = _decode(buf.getvalue(), "image/png")

    assert img.size[1] == 1024
    assert abs(img.size[0] - 384) <= 1


def test_small_image_is_not_upscaled() -> None:
    img = _decode(_make_jpeg((200, 100)))

    assert img.size == (200, 100)


@pytest.mark.parametrize("mode", ["RGBA", "P", "LA", "1"])
def test_non_rgb_png_comes_out_as_rgb_jpeg(mode: str) -> None:
    buf = io.BytesIO()
    Image.new(mode, (64, 32)).save(buf, format="PNG")

    img = _decode(buf.getvalue(), "image/png")

    assert img.format == "JPEG"
    assert img.mode == "RGB"
    assert img.size == (64, 32)


def test_webp_is_accepted() -> None:
    buf = io.BytesIO()
    Image.new("RGBA", (2048, 1024), color=(1, 2, 3, 128)).save(buf, format="WEBP")

    img = _decode(buf.getvalue(), "image/webp; charset=binary")

    assert img.mode == "RGB"
    assert img.size == (1024, 512)


def test_unsupported_content_type_rejected() -> None:
    with pytest.raises(ValueError, match="Unsupported image content type"):
        validate_and_normalize_image(_make_jpeg(), "image/gif")


def test_oversized_bytes_rejected() -> None:
    with pytest.raises(ValueError, match="^Image exceeds maximum allowed size.$"):
        validate_and_normalize_image(b"\0" * (MAX_IMAGE_BYTES + 1), "image/jpeg")


def test_garbage_bytes_rejected() -> None:
    with pytest.raises(ValueError, match="^File is not a valid image.$"):
        validate_and_normalize_image(b"not an image at all", "image/png")


def test_truncated_jpeg_rejected_instead_of_server_error() -> None:
    raw = _make_jpeg((300, 300))

    with pytest.raises(ValueError, match="^File is not a valid image.$"):
        validate_and_normalize_image(raw[: len(raw) // 2], "image/jpeg")


@pytest.mark.parametrize("fmt", ["TIFF", "GIF", "BMP", "ICO"])
def test_formats_outside_the_allowlist_are_not_parsed(fmt: str) -> None:
    # The declared type passes the allowlist, but Pillow must not sniff and
    # run another format's decoder on the bytes.
    buf = io.BytesIO()
    Image.new("RGB", (16, 16), color=(1, 2, 3)).save(buf, format=fmt)

    with pytest.raises(ValueError, match="^File is not a valid image.$"):
        validate_and_normalize_image(buf.getvalue(), "image/png")


@pytest.mark.parametrize("size", [(10, 0), (0, 10)])
def test_zero_dimension_image_rejected_as_invalid(size: tuple[int, int]) -> None:
    # End to end: today Pillow's PNG plugin already refuses a zero edge at
    # open, so this guards the 400 whichever layer rejects it.
    with pytest.raises(ValueError, match="^File is not a valid image.$"):
        validate_and_normalize_image(_png_header_only(*size), "image/png")


@pytest.mark.parametrize("size", [(10, 0), (0, 10)])
def test_open_bounded_rejects_zero_dimension_header(
    size: tuple[int, int], monkeypatch: pytest.MonkeyPatch
) -> None:
    # Our own guard, independent of what a Pillow plugin happens to accept:
    # a header that reports a zero edge never reaches verify() or a decoder.
    header = Image.new("L", (1, 1))
    header._size = size
    monkeypatch.setattr(images.Image, "open", lambda *args, **kwargs: header)

    with pytest.raises(ValueError, match="^File is not a valid image.$"):
        images._open_bounded(b"any")


def test_encoder_failure_is_a_bad_upload_not_a_server_error(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    # Whatever slips past verify() and decoding (e.g. a degenerate bitmap
    # libjpeg refuses) must still surface as the invalid-image ValueError.
    raw = _make_jpeg((8, 8))

    def failing_save(self, *args, **kwargs):  # type: ignore[no-untyped-def]
        raise OSError("encoder error -2")

    monkeypatch.setattr(Image.Image, "save", failing_save)

    with pytest.raises(ValueError, match="^File is not a valid image.$"):
        validate_and_normalize_image(raw, "image/jpeg")
