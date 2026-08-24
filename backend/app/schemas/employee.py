from datetime import date
from decimal import Decimal
from typing import Literal

from pydantic import BaseModel, Field, model_validator

# Every *_paise column is a Postgres INTEGER; an unbounded int 500s at insert.
INT32_MAX = 2_147_483_647


class EmployeeCreate(BaseModel):
    name: str = Field(min_length=1, max_length=120)
    phone: str | None = Field(default=None, max_length=20)
    designation: str | None = Field(default=None, max_length=80)
    joining_date: date
    salary_type: Literal["monthly", "daily"]
    salary_amount_paise: int = Field(ge=0, le=INT32_MAX)
    ot_mode: Literal["flat", "multiplier"] = "flat"
    ot_rate_paise: int = Field(default=0, ge=0, le=INT32_MAX)
    ot_multiplier: Decimal = Field(default=Decimal("1.00"), ge=Decimal("1.00"), le=Decimal("9.99"))

    @model_validator(mode="after")
    def check_ot_configuration(self):
        if self.ot_mode == "flat" and self.ot_rate_paise <= 0:
            raise ValueError("A flat overtime rate must be greater than zero.")
        return self


class EmployeeUpdate(BaseModel):
    # extra="forbid": with the default "ignore", a PATCH carrying a field this
    # model does not declare (is_active, a typo'd key) returns 200 with the old
    # value - a lying success on a correction the owner believes was applied.
    model_config = {"extra": "forbid"}

    name: str | None = Field(default=None, min_length=1, max_length=120)
    phone: str | None = Field(default=None, max_length=20)
    designation: str | None = Field(default=None, max_length=80)
    # Patchable: a typo'd joining date silently docks every future payroll for
    # the days outside the employment window, and there is no other way back.
    joining_date: date | None = None
    salary_type: Literal["monthly", "daily"] | None = None
    salary_amount_paise: int | None = Field(default=None, ge=0, le=INT32_MAX)
    ot_mode: Literal["flat", "multiplier"] | None = None
    ot_rate_paise: int | None = Field(default=None, ge=0, le=INT32_MAX)
    ot_multiplier: Decimal | None = Field(default=None, ge=Decimal("1.00"), le=Decimal("9.99"))


class EmployeeOut(BaseModel):
    id: int
    name: str
    phone: str | None
    designation: str | None
    joining_date: date
    salary_type: str
    salary_amount_paise: int
    ot_mode: str
    ot_rate_paise: int
    ot_multiplier: Decimal
    is_active: bool
    has_login: bool = False

    model_config = {"from_attributes": True}


class AccountCreate(BaseModel):
    phone: str = Field(min_length=10, max_length=20)
    password: str = Field(min_length=6, max_length=128)


class PasswordReset(BaseModel):
    password: str = Field(min_length=6, max_length=128)
