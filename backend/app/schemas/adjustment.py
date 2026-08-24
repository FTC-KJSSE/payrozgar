from datetime import date as date_type
from datetime import datetime
from typing import Literal

from pydantic import BaseModel, Field


class AdjustmentCreate(BaseModel):
    employee_id: int
    kind: Literal["advance", "deduction", "addition"]
    # Upper bound matches the Postgres `Integer` column (2^31-1) so an
    # absurd value is rejected as a 422 instead of overflowing into a 500.
    amount_paise: int = Field(gt=0, le=2_147_483_647)
    date: date_type
    reason: str | None = Field(default=None, max_length=255)


class AdjustmentOut(BaseModel):
    id: int
    employee_id: int
    kind: str
    amount_paise: int
    date: date_type
    reason: str | None
    created_at: datetime

    model_config = {"from_attributes": True}
