import os

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import Session, sessionmaker

from app.core.config import settings
from app.db.base import Base
from app.db.session import get_db
from app.main import app

TEST_URL = os.environ.get("TEST_DATABASE_URL") or settings.test_database_url
engine = create_engine(TEST_URL)
# join_transaction_mode="create_savepoint": endpoints call db.rollback() in
# their IntegrityError handlers. Without this the session's rollback unwinds
# the fixture's outer transaction and leaves it dead, so any later commit on
# that session escapes into the real test database permanently. With it, an
# in-request rollback unwinds only that request's savepoint.
TestingSession = sessionmaker(
    bind=engine,
    autoflush=False,
    expire_on_commit=False,
    join_transaction_mode="create_savepoint",
)


@pytest.fixture(scope="session", autouse=True)
def schema():
    import app.db.models  # noqa: F401  ensure models are registered

    Base.metadata.drop_all(engine)
    Base.metadata.create_all(engine)
    yield
    Base.metadata.drop_all(engine)


@pytest.fixture
def db() -> Session:
    connection = engine.connect()
    transaction = connection.begin()
    session = TestingSession(bind=connection)
    try:
        yield session
    finally:
        session.close()
        transaction.rollback()
        connection.close()


@pytest.fixture
def client(db: Session) -> TestClient:
    app.dependency_overrides[get_db] = lambda: db
    yield TestClient(app)
    app.dependency_overrides.clear()
