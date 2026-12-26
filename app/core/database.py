"""Database connection pool management using asyncpg."""

import asyncio
from collections.abc import AsyncGenerator
from contextlib import asynccontextmanager
from typing import Any

import asyncpg

from app.core.config import settings
from app.core.infra.logging import get_logger

logger = get_logger(__name__)

_pool: asyncpg.Pool | None = None


async def init_db_pool() -> asyncpg.Pool:
    """Initialize the global asyncpg connection pool."""
    global _pool
    if _pool is None:
        logger.info("Initializing database connection pool...")
        dsn = settings.database_url
        ssl_arg = (
            "require"
            if ("supabase.co" in dsn or "supabase.com" in dsn) and "sslmode=" not in dsn
            else None
        )
        _pool = await asyncpg.create_pool(
            dsn=dsn,
            min_size=settings.database_pool_min,
            max_size=settings.database_pool_max,
            statement_cache_size=0,
            command_timeout=15.0,
            timeout=10.0,
            server_settings={
                "statement_timeout": "15000",
                "lock_timeout": "5000",
                "idle_in_transaction_session_timeout": "30000",
            },
            ssl=ssl_arg,
        )
    return _pool


async def close_db_pool() -> None:
    """Close the global asyncpg connection pool."""
    global _pool
    if _pool is not None:
        logger.info("Closing database connection pool...")
        await _pool.close()
        _pool = None


def get_db_pool() -> asyncpg.Pool:
    """Retrieve the initialized database connection pool."""
    if _pool is None:
        raise RuntimeError("Database connection pool is not initialized.")
    return _pool


@asynccontextmanager
async def get_db_connection() -> AsyncGenerator[Any, None]:
    """Context manager for acquiring a database connection from the pool."""
    pool = get_db_pool()
    async with pool.acquire() as conn:
        yield conn


async def check_db_readiness(timeout_seconds: float = 2.0) -> bool:
    """Return True if the DB pool is initialized and answers SELECT 1 within timeout."""
    if _pool is None:
        return False
    try:
        async with asyncio.timeout(timeout_seconds), _pool.acquire() as conn:
            val = await conn.fetchval("SELECT 1;")
            return val == 1
    except (asyncpg.PostgresError, OSError, TimeoutError, RuntimeError):
        return False
