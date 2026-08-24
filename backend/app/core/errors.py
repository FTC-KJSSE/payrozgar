from fastapi import Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse


class AppError(Exception):
    """Every error the API returns uses this one shape, so the Flutter client
    maps `code` to a user-facing string in a single file."""

    def __init__(self, code: str, message: str, status: int = 400, detail: dict | None = None):
        self.code = code
        self.message = message
        self.status = status
        self.detail = detail or {}
        super().__init__(message)


def app_error_handler(request: Request, exc: AppError) -> JSONResponse:
    return JSONResponse(
        status_code=exc.status,
        content={"code": exc.code, "message": exc.message, "detail": exc.detail},
    )


def validation_error_handler(request: Request, exc: RequestValidationError) -> JSONResponse:
    """Pydantic validation failures must use the same shape as every other error,
    so the client has exactly one error-parsing path."""
    fields = [
        {"field": ".".join(str(p) for p in err["loc"][1:]), "message": err["msg"]}
        for err in exc.errors()
    ]
    return JSONResponse(
        status_code=422,
        content={
            "code": "validation_error",
            "message": "Please check the details you entered.",
            "detail": {"fields": fields},
        },
    )
