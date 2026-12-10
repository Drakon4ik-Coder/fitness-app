from __future__ import annotations

from typing import IO

from django.core.files.uploadedfile import UploadedFile
from django.core.files.uploadhandler import FileUploadHandler, StopUpload
from django.http import HttpRequest, QueryDict
from django.utils.datastructures import MultiValueDict

from foods.images import MAX_IMAGE_BYTES

# Room for the multipart boundaries, part headers and the small text fields
# (image_signature) that travel with the image.
MULTIPART_OVERHEAD_BYTES = 64 * 1024


class MaxSizeUploadHandler(FileUploadHandler):
    """Caps an image upload while it streams, before it reaches disk.

    The API runs on Render with no reverse proxy body limit in front of it, and
    Django's DATA_UPLOAD_MAX_MEMORY_SIZE does not count file parts, so without
    this a single request could stream an unbounded body into temp files and
    fill the disk. It is installed per view (FoodImageUploadView) rather than
    globally so other endpoints keep Django's defaults.

    Two layers, because each covers a gap in the other:

    * ``handle_raw_input`` refuses a declared Content-Length above the cap
      without reading anything. Under WSGI, Django reads at most
      Content-Length bytes, and DRF treats a body without one (e.g. chunked)
      as empty, so this alone bounds the read there. The unread body means
      the server may close the socket mid-upload and the client can see a
      connection reset rather than the 400; acceptable, since the app's image
      upload is best-effort and never legitimately this large.
    * ``receive_data_chunk`` counts what actually reaches the parser, in
      case the declared length ever stops bounding the read (a lying
      Content-Length behind a buffering server). The count is cumulative over
      every file part: Django accepts up to DATA_UPLOAD_MAX_NUMBER_FILES
      parts, so a per-file count would still let one request write ~100x the
      cap to temp files.

    This is a WSGI defence. Django's ASGI handler spools the whole body to a
    temp file before any upload handler runs, so under ASGI the cap would
    need a server-level body limit instead.

    Either way the view sees ``too_big`` and answers 400; the parser just
    returns without the file, so the view must check the flag before treating
    a missing ``image`` as "image is required".
    """

    def __init__(self, request: HttpRequest | None = None) -> None:
        super().__init__(request)
        self.too_big = False
        self._received = 0

    def handle_raw_input(
        self,
        input_data: IO[bytes],
        META: dict[str, str],
        content_length: int,
        boundary: str,
        encoding: str | None = None,
    ) -> tuple[QueryDict, MultiValueDict[str, UploadedFile]] | None:
        if content_length > MAX_IMAGE_BYTES + MULTIPART_OVERHEAD_BYTES:
            self.too_big = True
            # StopUpload is not caught around this hook (it would surface as a
            # 500), so refuse by handing back an empty, already-parsed result:
            # the parser then reads nothing at all.
            return QueryDict(encoding=encoding), MultiValueDict()
        return None

    def receive_data_chunk(self, raw_data: bytes, start: int) -> bytes | None:
        self._received += len(raw_data)
        if self._received > MAX_IMAGE_BYTES:
            self.too_big = True
            # connection_reset=False lets the parser drain (not store) the rest
            # of the declared body, so the client still gets a clean 400; that
            # drain is bounded by the Content-Length check above.
            raise StopUpload(connection_reset=False)
        return raw_data

    def file_complete(self, file_size: int) -> UploadedFile | None:
        # Only a gate: the default handlers after this one hold the data.
        return None
