# AGENTS.md

Commonplace is an event-driven second brain on AWS: it collects links shared from the phone and APIs,
summarizes them with an LLM, writes a daily note and exposes everything through an API, UI and MCP server.
It is my learning project for a portfolio, so my understanding of the code matters more than delivery speed.
Prefer clear, standard solutions over clever ones, and explain any choice that isn't obvious.

## Stack

Python 3.14 with type hints, asyncio, Pydantic, LangChain, MCP.
AWS serverless (Lambda, SQS, S3, Cognito), PostgreSQL with pgvector, infrastructure in Terraform.
Tests: pytest; local test environment in docker compose.

## Specs

Requirements, architecture and roadmap live in `docs/`, decisions in `docs/adr/`.
I implement these myself: the SQS worker (retries, idempotency), the Terraform SQS + DLQ module and the MCP server
tools. For them, you may scaffold, explain and review, but never write the implementation.
ADRs are mine: you may scaffold an ADR with the options and trade-offs, but leave the decision to me.
Tests come first, from the acceptance criteria (some of them in `docs/requirements.md`), error paths included.

## Conventions

Every query and S3 key is scoped to the user; never return another user's data.
No secrets in code or in the repo.
Code, commits and docs in English.
Use only the libraries, tools and services listed in Stack or in the docs.
For simple things write plain code, even if it misses some edge cases, instead of adding a library or tool.
Commit your changes apart from mine, with author `Claude <noreply@anthropic.com>` and no Co-Authored-By trailer.
When a change is ready, ask me two or three questions about the diff before I merge it.

## Ask first

Ask before you:

- build anything the docs or an `Accepted` ADR don't cover, or diverge from them;
- add a dependency or an AWS service;
- run `terraform apply` or `terraform destroy`.
