from fastapi import FastAPI
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware

from app.api import adjustments, attendance, auth, business, employees, me, payroll
from app.core.config import settings
from app.core.errors import AppError, app_error_handler, validation_error_handler

app = FastAPI(title="PayRozgar API")

if settings.cors_origin_list:
    # Credentials are carried in the Authorization header, not cookies, so
    # allow_credentials is unnecessary — and pairing it with a wildcard origin
    # is what turns a permissive CORS config into a real vulnerability.
    app.add_middleware(
        CORSMiddleware,
        allow_origins=settings.cors_origin_list,
        allow_methods=["*"],
        allow_headers=["*"],
    )
app.add_exception_handler(AppError, app_error_handler)
app.add_exception_handler(RequestValidationError, validation_error_handler)
app.include_router(auth.router)
app.include_router(business.router)
app.include_router(employees.router)
app.include_router(attendance.router)
app.include_router(adjustments.router)
app.include_router(payroll.router)
app.include_router(me.router)


@app.get("/health")
def health() -> dict[str, str]:
    return {"status": "ok"}
