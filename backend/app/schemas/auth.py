from pydantic import BaseModel, Field


class RegisterBusiness(BaseModel):
    business_name: str = Field(min_length=2, max_length=120)
    category: str = Field(max_length=60)
    owner_phone: str = Field(min_length=10, max_length=20)
    password: str = Field(min_length=6, max_length=128)
    address: str | None = Field(default=None, max_length=255)


class LoginRequest(BaseModel):
    phone: str
    password: str


class RefreshRequest(BaseModel):
    refresh_token: str


class TokenPair(BaseModel):
    access_token: str
    refresh_token: str
    role: str
