from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", extra="ignore")

    database_url: str
    test_database_url: str = ""
    jwt_secret: str
    access_token_minutes: int = 15
    refresh_token_days: int = 30

    # Browsers enforce CORS; the Flutter mobile client does not send Origin at
    # all, so this exists purely so a web build (and `flutter run -d chrome`
    # during development) can reach the API. Empty by default: a deployment
    # that serves no web client grants no origins.
    cors_origins: str = ""

    @property
    def cors_origin_list(self) -> list[str]:
        return [o.strip() for o in self.cors_origins.split(",") if o.strip()]


settings = Settings()
