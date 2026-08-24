from datetime import date as date_type
from decimal import Decimal
from typing import Literal

from pydantic import BaseModel, Field, model_validator


class AttendanceMark(BaseModel):
    employee_id: int
    status: Literal["present", "absent", "half_day", "leave"]
    leave_is_paid: bool = False
    ot_hours: Decimal = Field(default=Decimal("0"), ge=Decimal("0"), le=Decimal("24"))
    note: str | None = Field(default=None, max_length=255)


class AttendanceBulkUpsert(BaseModel):
    date: date_type
    marks: list[AttendanceMark] = Field(min_length=1)

    @model_validator(mode="after")
    def check_no_duplicate_employees(self):
        seen: set[int] = set()
        duplicates: set[int] = set()
        for mark in self.marks:
            if mark.employee_id in seen:
                duplicates.add(mark.employee_id)
            seen.add(mark.employee_id)
        if duplicates:
            ids = ", ".join(str(i) for i in sorted(duplicates))
            raise ValueError(f"employee_id appears more than once in marks: {ids}")
        return self


class AttendanceOut(BaseModel):
    id: int
    employee_id: int
    date: date_type
    status: str
    leave_is_paid: bool
    ot_hours: Decimal
    note: str | None

    model_config = {"from_attributes": True}
