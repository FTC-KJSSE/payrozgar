from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)


def test_health_returns_ok():
    response = client.get("/health")
    assert response.status_code == 200
    assert response.json() == {"status": "ok"}


def test_cors_default_is_closed():
    """An API serving no web client must grant no browser origin. Asserted on
    the parsed setting rather than the ambient .env, so a developer adding dev
    origins locally cannot turn this test green-or-red by accident — the earlier
    version of this test did exactly that."""
    from app.core.config import Settings

    closed = Settings(
        database_url="postgresql://x/y", jwt_secret="x", cors_origins=""
    )
    assert closed.cors_origin_list == []

    configured = Settings(
        database_url="postgresql://x/y",
        jwt_secret="x",
        cors_origins="http://localhost:8080, http://127.0.0.1:8080",
    )
    assert configured.cors_origin_list == [
        "http://localhost:8080",
        "http://127.0.0.1:8080",
    ]


def test_an_unlisted_origin_is_never_granted_cors(client):
    """The property that actually protects an owner: a site they happen to visit
    while signed in must not be able to read their payroll. True whatever is in
    CORS_ORIGINS locally, because evil.example is in no one's allow-list."""
    response = client.get("/health", headers={"Origin": "https://evil.example"})
    granted = {k.lower(): v for k, v in response.headers.items()}
    assert "access-control-allow-origin" not in granted
