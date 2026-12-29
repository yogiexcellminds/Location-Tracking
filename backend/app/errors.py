"""One error shape for every failure: {"error": {"code", "message", "request_id"}}."""

import logging
import uuid

from fastapi import FastAPI, HTTPException, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse

from app.config import get_settings

MAX_PHOTO_BYTES = 10 * 1024 * 1024

log = logging.getLogger("app")


class ApiError(HTTPException):
    def __init__(self, status: int, code: str, message: str):
        super().__init__(status_code=status, detail=message)
        self.code = code


def _response(request: Request, status: int, code: str, message: str, **extra) -> JSONResponse:
    request_id = getattr(request.state, "request_id", None)
    return JSONResponse(
        {"error": {"code": code, "message": message, "request_id": request_id, **extra}},
        status_code=status,
        headers={"X-Request-ID": request_id} if request_id else None,
    )


def install(app: FastAPI) -> None:
    @app.middleware("http")
    async def request_context(request: Request, call_next):
        request.state.request_id = str(uuid.uuid4())
        length = request.headers.get("content-length")
        if request.method in ("POST", "PUT", "PATCH"):
            if length is None or not length.isdigit():
                return _response(request, 411, "LENGTH_REQUIRED", "Content-Length is required.")
            photo = request.method == "PUT" and "/photo" in request.url.path
            if int(length) > (MAX_PHOTO_BYTES if photo else get_settings().max_body_bytes):
                message = (
                    "The photo is larger than 10 MB." if photo else "Request body is too large."
                )
                return _response(request, 413, "BODY_TOO_LARGE", message)
        try:
            response = await call_next(request)
        except Exception:
            log.exception("Unhandled error request_id=%s", request.state.request_id)
            return _response(request, 500, "INTERNAL_ERROR", "Unexpected server error.")
        response.headers["X-Request-ID"] = request.state.request_id
        return response

    @app.exception_handler(HTTPException)
    async def http_error(request: Request, exc: HTTPException):
        return _response(
            request, exc.status_code, getattr(exc, "code", "HTTP_ERROR"), str(exc.detail)
        )

    @app.exception_handler(RequestValidationError)
    async def validation_error(request: Request, exc: RequestValidationError):
        # Field locations and messages only: input values may hold passwords or coordinates.
        fields = [
            {"field": ".".join(map(str, e["loc"])), "message": e["msg"]} for e in exc.errors()
        ]
        return _response(request, 422, "VALIDATION_ERROR", "Request is not valid.", fields=fields)
