"""Sync-backend configuration (env-driven, 12-factor)."""

from __future__ import annotations

from functools import lru_cache
from pathlib import Path

from dotenv import load_dotenv
from pydantic_settings import BaseSettings, SettingsConfigDict

# Shared secrets live in ONE place: server/.env (GOOGLE_/PLAID_/OLLAMA_
# keys plus JWT/TOKEN_FERNET_KEY). A local server/api/.env overrides it.
_API_DIR = Path(__file__).parent.parent
load_dotenv(dotenv_path=_API_DIR.parent / ".env")
load_dotenv(dotenv_path=_API_DIR / ".env", override=True)


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", extra="ignore")

    # sqlite (dev) default; postgres in prod, e.g.
    # postgresql+asyncpg://app:app@db:5432/app
    database_url: str = "sqlite+aiosqlite:///./data/app.db"

    jwt_secret: str = "dev-only-change-me"
    jwt_algorithm: str = "HS256"
    access_token_minutes: int = 15
    refresh_token_days: int = 30

    # Absolute path of the Flutter web bundle the API serves. Empty means
    # "<repo>/build/web". A deployment worktree has no build/web of its
    # own, so point this at the checkout that actually holds the bundle
    # instead of relying on the server's cwd.
    web_build_dir: str = ""

    cors_origins: str = "*"  # comma-separated or "*"
    # Explicit hosts/origins for MCP DNS-rebinding protection. Include the
    # public reverse-proxy hostname when exposing the endpoint remotely.
    mcp_allowed_hosts: str = "localhost,localhost:*,127.0.0.1,127.0.0.1:*,[::1],[::1]:*"
    mcp_allowed_origins: str = "http://localhost,http://localhost:*,http://127.0.0.1,http://127.0.0.1:*"

    # Token encryption for Plaid/Google OAuth secrets stored per-user.
    # Fernet key (base64). If empty, tokens are stored plaintext (dev only).
    token_fernet_key: str = ""

    # In-app feedback → GitHub issues. The server files issues with its
    # own token, so reporters need no GitHub account. Empty token =
    # reports are stored for manual review but nothing is filed.
    github_token: str = ""
    github_repo: str = ""  # e.g. "owner/repo"
    # Comma-separated app-account emails with feedback-admin rights
    # (review queue + trusted-reporter list). Admins are auto-trusted.
    admin_emails: str = ""


@lru_cache
def get_settings() -> Settings:
    return Settings()
