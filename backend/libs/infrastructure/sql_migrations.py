from __future__ import annotations

import os
import subprocess
from pathlib import Path
from urllib.parse import urlparse


def repo_root() -> Path:
    return Path(__file__).resolve().parents[3]


def sql_migrations_dir() -> Path:
    return repo_root() / "database" / "migrations"


def resolve_psql_executable() -> Path:
    configured = os.environ.get("PSQL_PATH", "").strip()
    if configured:
        path = Path(configured)
        if path.is_file():
            return path

    for candidate in Path(r"C:\Program Files\PostgreSQL").glob("*/bin/psql.exe"):
        if candidate.is_file():
            return candidate

    return Path("psql")


def parse_database_url(database_url: str) -> dict[str, str | int]:
    normalized = database_url.replace("postgresql+asyncpg://", "postgresql://")
    normalized = normalized.replace("postgresql+psycopg://", "postgresql://")
    parsed = urlparse(normalized)
    if parsed.scheme not in {"postgresql", "postgres"}:
        raise ValueError(f"Unsupported database URL scheme: {parsed.scheme}")

    database = parsed.path.lstrip("/")
    if not database:
        raise ValueError("Database URL must include a database name")

    return {
        "host": parsed.hostname or "localhost",
        "port": parsed.port or 5432,
        "user": parsed.username or "postgres",
        "password": parsed.password or "",
        "database": database,
    }


def apply_sql_file(database_url: str, sql_file: Path) -> None:
    if not sql_file.is_file():
        raise FileNotFoundError(f"SQL migration not found: {sql_file}")

    connection = parse_database_url(database_url)
    env = os.environ.copy()
    if connection["password"]:
        env["PGPASSWORD"] = str(connection["password"])

    command = [
        str(resolve_psql_executable()),
        "-h",
        str(connection["host"]),
        "-p",
        str(connection["port"]),
        "-U",
        str(connection["user"]),
        "-d",
        str(connection["database"]),
        "-v",
        "ON_ERROR_STOP=1",
        "-f",
        str(sql_file),
    ]
    subprocess.run(command, check=True, env=env)


def apply_domain_schema(database_url: str) -> None:
    for sql_file in sorted(sql_migrations_dir().glob("*.sql")):
        apply_sql_file(database_url, sql_file)
