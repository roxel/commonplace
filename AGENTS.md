# AGENTS.md

Commonplace is an event-driven second brain on AWS: it collects links shared from the phone and APIs,
summarizes them with an LLM, writes a daily note and exposes everything through an API, UI and MCP server.
It is my learning project for a portfolio, so my understanding of the code matters more than delivery speed.
Prefer clear, standard solutions over clever ones, and explain any choice that isn't obvious.

## Stack

Python 3.14 with type hints, asyncio, Pydantic, FastAPI with Mangum, LangChain, MCP.
AWS serverless (Lambda, SQS, S3, Cognito), PostgreSQL with pgvector, infrastructure in Terraform.
Tooling: uv, ruff, mypy (strict), make.
Tests: pytest; local test environment in docker compose (PostgreSQL with pgvector, Moto for SQS and S3).

## Commands

Run `make check` before you say a change is ready: it runs ruff, mypy, the unit tests and the integration tests.
The integration tests need the local environment: start it with `make up` and stop it with `make down`.
Unit tests sit next to the code as `src/commonplace/<package>/test_<module>.py`; integration tests go in `tests/`.
Run single steps with `make lint`, `make format`, `make typecheck`, `make test-unit` and `make test-integration`.
Add dependencies with `uv add <package>` (or `uv add --dev <package>` for tooling), never by editing `uv.lock`.

## Specs

Requirements, architecture and roadmap live in `docs/`, decisions in `docs/adr/`.
I implement these myself: the SQS worker (retries, idempotency), the Terraform SQS + DLQ module and the MCP server
tools. For them, you may scaffold, explain and review, but never write the implementation.
ADRs are mine: you may scaffold an ADR with the options and trade-offs, but leave the decision to me.
Tests come first, from the acceptance criteria (some of them in `docs/requirements.md`), error paths included.

## Conventions

Every query and S3 key is scoped to the user; never return another user's data.
Each package under `src/commonplace/` except `shared/` is a separate service: it imports only from `shared/`, never
from another service.
No secrets in code or in the repo.
Code, commits and docs in English.
Use only the libraries, tools and services listed in Stack or in the docs.
For simple things write plain code, even if it misses some edge cases, instead of adding a library or tool.
When a change is ready, ask me two or three questions about the diff before I merge it.

## Ask first

Ask before you:

- build anything the docs or an `Accepted` ADR don't cover, or diverge from them;
- add a dependency or an AWS service;
- run `terraform apply` or `terraform destroy`.
