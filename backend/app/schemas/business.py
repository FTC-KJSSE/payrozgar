from decimal import Decimal

from pydantic import BaseModel, Field


class BusinessOut(BaseModel):
    id: int
    name: str
    category: str
    phone: str
    address: str | None
    normal_hours_per_day: int
    recovery_email: str | None

    model_config = {"from_attributes": True}


class BusinessUpdate(BaseModel):
    # See EmployeeUpdate: an undeclared field must 422, not a silent 200.
    model_config = {"extra": "forbid"}

    name: str | None = Field(default=None, min_length=2, max_length=120)
    category: str | None = Field(default=None, max_length=60)
    phone: str | None = Field(default=None, max_length=20)
    address: str | None = Field(default=None, max_length=255)
    normal_hours_per_day: int | None = Field(default=None, ge=1, le=24)
    recovery_email: str | None = Field(default=None, max_length=255)


class FinalizedPeriodOut(BaseModel):
    """The most recent finalized period. Payment tracking lives here rather than
    on the current period, which can never be finalized while it is still running."""

    period_year: int
    period_month: int
    total_payable_paise: int
    unpaid_count: int
    unpaid_total_paise: int


class DashboardOut(BaseModel):
    period_year: int
    period_month: int
    payroll_status: str
    active_employees: int
    total_payable_paise: int
    marked_today: int
    month_ot_hours: Decimal
    last_finalized: FinalizedPeriodOut | None = None
