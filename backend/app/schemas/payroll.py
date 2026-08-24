from datetime import date as date_type
from decimal import Decimal
from typing import Literal

from pydantic import BaseModel, Field


class PayrollLineOut(BaseModel):
    item_id: int | None
    employee_id: int
    employee_name: str
    # Populated for finalized lines only. A draft line has no run to belong to;
    # the draft endpoint labels the whole period with its own year/month.
    period_year: int | None = None
    period_month: int | None = None
    base_paise: int
    present_days: int
    absent_days: int
    half_days: int
    paid_leave_days: int
    unpaid_leave_days: int
    day_rate_paise: int
    ot_hours: Decimal
    ot_rate_paise: int
    ot_amount_paise: int
    additions_paise: int
    advances_paise: int
    deductions_paise: int
    net_paise: int
    payment_status: str = "unpaid"
    paid_on: date_type | None = None
    method: str | None = None
    reference: str | None = None


class PayrollPeriodOut(BaseModel):
    year: int
    month: int
    status: Literal["draft", "finalized"]
    fully_paid: bool
    total_net_paise: int
    items: list[PayrollLineOut]


class MarkPaid(BaseModel):
    paid_on: date_type
    method: str | None = Field(default=None, max_length=30)
    reference: str | None = Field(default=None, max_length=80)
