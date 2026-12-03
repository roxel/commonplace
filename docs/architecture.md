# Architecture – Commonplace

Processes and acceptance criteria are in `requirements.md`. This file describes only what has been decided so far; open
points are listed at the end and get an ADR before they are implemented.

## Overview

```mermaid
flowchart LR
    SC[iOS Shortcut] -->|POST /resources + API key| API[API]
    MCP[MCP server] -->|add_resource| API
    API --> DB[(PostgreSQL + pgvector)]
    API -->|event| Q[SQS queue]
    SCH[EventBridge Scheduler<br/>evening] --> SYNC[YouTube and Todoist fetch]
    SYNC --> DB
    SYNC -->|event| Q
    Q --> W[Worker<br/>fetch content + summarize]
    Q -.->|after 3 failed attempts| DLQ[DLQ]
    W --> DB
    SCH2[EventBridge Scheduler<br/>22:00] --> NOTE[Lambda: daily note]
    NOTE --> DB
    NOTE --> S3[(S3)]
    MCP --> DB
    MCP --> S3
```

## Event processing

- A new resource is stored in the database and an event is put on an SQS queue.
- Events are versioned.
- A worker reads the queue, fetches the content and summarizes it with an LLM.
- Workers are independent and idempotent: processing the same event twice creates no duplicate.
- A failed attempt is retried with backoff; after 3 failed attempts the event goes to the DLQ, the resource gets status
  `failed`, and the error is stored on the resource.
- The queue-based design should allow moving to Kinesis, Kafka or Kubernetes without rewriting business logic. The
  choice of SQS is justified in an ADR comparing SQS, Kinesis and Kafka; Kinesis and Kafka are not deployed.

## API and workers

- The API is a FastAPI application. It runs in one Lambda behind an API Gateway HTTP API, wrapped by Mangum, so the
  same app runs locally under uvicorn.
- Each worker is a plain Lambda handler with an SQS event source mapping. It reports failed messages with partial batch
  responses, so only they are retried.
- Scheduled jobs (YouTube and Todoist fetch, daily note, sweeper) are plain Lambda handlers triggered by EventBridge
  Scheduler.
- Handlers only parse the input and call the business logic, which does not import Lambda, SQS or FastAPI (NFR3).

## Sources

- **iOS Shortcut:** share in any app → optional comment → `POST /resources` with the user's API key.
- **YouTube:** in the evening, EventBridge Scheduler triggers a fetch of new videos from the user's playlist via the
  YouTube Data API (OAuth, pagination).
- **Todoist:** in the evening, the tasks completed that day are fetched. Later (Could): a Todoist webhook with an HMAC
  signature check.
- **Instagram:** posts are shared manually through the Shortcut; the caption and author come from oEmbed (Meta API).

## LLM

- All LLM calls go through LangChain, so the model is chosen in configuration.
- Each user has a daily LLM cost limit; when it is exceeded, the resource waits for the next day.
- Later (Could): YouTube videos summarized by Gemini.

## Storage

- **PostgreSQL with pgvector** (e.g. Neon on a free plan): users, resources, statuses and errors; later the vectors for
  RAG in the same database.
- **S3:** daily notes as Markdown files at `<user_id>/notes/YYYY-MM-DD.md`.

## Authentication and access

- The admin creates accounts; each user gets a personal API key for the Shortcut.
- Users log in with Google or with a password set by the admin (Amazon Cognito).
- The remote MCP server uses OAuth.
- Every request is authenticated, and a user sees only their own data.
- Secrets are kept in AWS Secrets Manager.

## MCP server

- MVP tools: `get_daily_note`, `list_resources` (filtered by date and tag), `add_resource` (same path as the Shortcut).
- Later: `search_resources` (RAG).

## Daily note

- At 22:00 EventBridge Scheduler triggers a Lambda that collects the user's resources and tasks, has the LLM write the
  note and saves it to S3.
- Later: the note is written by an agent with tool use that links earlier resources on the same topic.

## Infrastructure and quality

- Infrastructure in Terraform.
- Local test environment in docker compose.
- Tests in pytest; CI on GitHub Actions.
- Observability: structured logs, basic CloudWatch metrics, budget alerts.
- Later: one component in Go.

## Repository layout

```
src/commonplace/
  shared/       event schemas, resource model and statuses, settings, database connection
  api/          FastAPI app, its Lambda handler and its queries
  fetch/        fetch worker: handler and one fetcher per source
  summarize/    summarize worker: handler and LLM calls
  sync/         evening YouTube and Todoist fetch
  daily_note/   daily note job
  sweeper/      job that sets status `failed` on resources stuck in a step
  mcp_server/   MCP server tools
tests/          integration tests against the docker compose environment
infra/          Terraform
docker/         init script for Moto in the docker compose environment
docs/
```

Each package under `src/commonplace/` except `shared/` is one service, deployed as its own Lambda. A service keeps
its logic, queries and SQS or S3 calls in its own package and imports only from `shared/`, never from another service.
Services communicate only through events on SQS and the shared database. A package is created by the first change that
puts code in it.

Unit tests sit next to the code they test, as `test_<module>.py` in the same package, and use no network, database
or Docker.

## Local environment

`docker compose up` starts:

- PostgreSQL 18 from the pgvector image, at `localhost:5432`; the `vector` extension is created later, with RAG;
- Moto in server mode for SQS and S3, at `http://localhost:5050`, with the `commonplace-fetch` queue, its
  `commonplace-fetch-dlq` DLQ (`maxReceiveCount = 3`) and the `commonplace-local` bucket created at start. Moto is
  used instead of LocalStack, which needs an account and an auth token since 2026.

## Open decisions

- Event schema fields and the database schema.
- Whether Cognito meets what the MCP specification expects from an OAuth authorization server.
- Which timezone defines "the given day".
