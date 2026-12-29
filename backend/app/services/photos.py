"""Photo files. They are kept in a private folder and leave it only through an endpoint that has
checked who is asking.

Every photo is drawn again and saved as a new JPEG, so whatever was hidden in the uploaded file,
such as where it was taken, is not kept.
"""

import io
import os
import uuid
from pathlib import Path
from typing import NamedTuple

from fastapi import Response
from PIL import Image, ImageOps

from app.config import get_settings
from app.errors import MAX_PHOTO_BYTES, ApiError

MAX_PER_TRIP = 10
FORMATS = ("JPEG", "PNG", "WEBP")
# A small file can unpack into an enormous picture and use up the server's memory.
MAX_PIXELS = 50_000_000
LONGEST_SIDE = 2048
SMALL_SIDE = 320


class Size(NamedTuple):
    width: int
    height: int
    bytes: int


def _path(photo_id: uuid.UUID, small: bool = False) -> Path:
    name = f"{photo_id}{'.small' if small else ''}.jpg"
    return Path(get_settings().photo_folder) / str(photo_id)[:2] / name


def _read(content: bytes) -> Image.Image:
    refused = ApiError(415, "UNSUPPORTED_PHOTO", "Choose a JPG, PNG or WebP photo.")
    try:
        # `formats` decides by the content, whatever the sender says it is.
        image = Image.open(io.BytesIO(content), formats=FORMATS)
        if image.width * image.height > MAX_PIXELS:
            raise ApiError(413, "PHOTO_TOO_LARGE", "The photo has too many pixels.")
        if image.format == "JPEG":
            image.draft("RGB", (LONGEST_SIDE, LONGEST_SIDE))
        # Upright, because the note saying how to turn it is not kept.
        image = ImageOps.exif_transpose(image).convert("RGBA")
    except ApiError:
        raise
    except Exception:  # Pillow fails in many ways on a damaged file
        raise refused from None
    # Transparent parts would turn black in a JPEG.
    page = Image.new("RGB", image.size, "white")
    page.paste(image, mask=image.getchannel("A"))
    return page


def _write(path: Path, image: Image.Image) -> int:
    path.parent.mkdir(parents=True, exist_ok=True)
    unfinished = path.with_suffix(f".{uuid.uuid4()}.part")
    try:
        image.save(unfinished, "JPEG", quality=85, optimize=True)
        os.replace(unfinished, path)
    finally:
        unfinished.unlink(missing_ok=True)
    return path.stat().st_size


def save(photo_id: uuid.UUID, content: bytes) -> Size:
    if len(content) > MAX_PHOTO_BYTES:
        raise ApiError(413, "PHOTO_TOO_LARGE", "The photo is larger than 10 MB.")
    image = _read(content)
    image.thumbnail((LONGEST_SIDE, LONGEST_SIDE))
    size = _write(_path(photo_id), image)
    width, height = image.size
    image.thumbnail((SMALL_SIDE, SMALL_SIDE))
    _write(_path(photo_id, small=True), image)
    return Size(width, height, size)


def delete(photo_id: uuid.UUID) -> None:
    for small in (False, True):
        _path(photo_id, small).unlink(missing_ok=True)


def not_found() -> ApiError:
    return ApiError(404, "PHOTO_NOT_FOUND", "Photo was not found.")


def reply(photo_id: uuid.UUID, small: bool) -> Response:
    try:
        content = _path(photo_id, small).read_bytes()
    except FileNotFoundError:
        raise not_found() from None
    # Not kept by browsers or proxies: the next request must be checked again.
    headers = {"Cache-Control": "private, no-store", "X-Content-Type-Options": "nosniff"}
    return Response(content, media_type="image/jpeg", headers=headers)
