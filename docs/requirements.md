# Requirements – Commonplace

## Goal

Collect selected content consumed during the day and completed tasks, then generate an LLM-written daily note every
evening. Resources form a searchable "Second Brain" available through an MCP server.

## Roles

- **Admin** – me; creates accounts and sets their limits.
- **User** – a person with an account created by the admin (me included).
- **System** – workers and schedulers.
- **MCP client** – Claude or another model acting on behalf of a user.

## Processes and MVP scope (MoSCoW)

Stage 1 is the MVP, stage 2 adds AI features and the remote MCP server, stage 3 is extensions.

| Process                                   | Role                   | Steps                                                                                                                                      | Acceptance criteria                                                                                                                                                                                                          | Priority                                            | Stage |
|-------------------------------------------|------------------------|--------------------------------------------------------------------------------------------------------------------------------------------|------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|-----------------------------------------------------|-------|
| Create an account                         | Admin                  | Enters an email, sets a starting password or links a Google account, and sets a daily LLM cost limit                                       | Account active; the user gets a personal API key for the iOS Shortcut; existing email → error; a user sees only their own resources                                                                                          | Must                                                | 1     |
| Log in                                    | User                   | Logs in with Google or with the password set by the admin                                                                                  | Account not created by the admin → 403; wrong password → 401; expired session → log in again                                                                                                                                 | Should                                              | 1     |
| Save a resource from the phone            | User                   | Share in any app → iOS Shortcut → optional comment → `POST /resources`                                                                     | 202 with resource id; resource stored and event queued; same URL on the same day → 200, no duplicate; missing or wrong API key → 401; invalid URL → 422 with error details                                                   | Must                                                | 1     |
| Fetch YouTube videos                      | System                 | EventBridge Scheduler in the evening fetches new videos from the user's YouTube playlist (OAuth, pagination)                               | Resource stored and event queued; only items from the given day; API rate limit → paused until the next run; no duplicates                                                                                                   | Should                                              | 1     |
| Fetch completed Todoist tasks             | System                 | In the evening fetches the tasks completed that day                                                                                        | Only tasks from the given day; a Todoist error does not stop the YouTube fetch; API rate limit → retried on the next run                                                                                                     | Should                                              | 1     |
| Fetch resource content                    | System                 | Worker receives the event from SQS → fetches the web page or YouTube link; for an Instagram post fetches the caption via oEmbed (Meta API) | Status follows the diagram below; fetch error → 3 retries with backoff, then DLQ; content length limit; errors stored on the resource; processing the same event twice creates no duplicate                                  | Must                                                | 1     |
| Summarize text content                    | System                 | Worker summarizes and tags the web page or file → stores it in PostgreSQL                                                                  | LLM error or timeout → 3 retries with backoff, then DLQ and status `failed`; content over the limit is truncated or split; user's daily cost limit exceeded → resource waits for the next day; errors stored on the resource | Must                                                | 1     |
| Browse via MCP                            | MCP client             | Calls `get_daily_note`, `list_resources` or `add_resource`                                                                                 | Only the authenticated user's data; invalid date → readable message, not an exception; `list_resources` filters by date and tag; `add_resource` goes through the same path as the Shortcut                                   | Must                                                | 1     |
| Generate the daily note                   | System                 | EventBridge Scheduler at 22:00 → collect the user's resources and tasks → LLM writes the note → save to S3                                 | File `<user_id>/notes/YYYY-MM-DD.md` in S3; day without resources → short "no new resources" note; LLM error → note with a plain list of resources instead of no note; re-run overwrites the file                            | Must                                                | 1     |
| Semantic search (RAG)                     | User / MCP client      | Asks a question → `search_resources` returns matching resources with links and their stored summaries                                      | For a set of 10 test questions, the right resource is in the top 3 at least 8 times; every result has a link and a date                                                                                                      | Should                                              | 2     |
| Daily note with related resources         | System                 | Agent with tool use (function calling) links earlier resources on the same topic in the note                                               | Every link points to an existing resource; no invented links; note quality scored on a fixed evaluation set on every prompt or model change                                                                                  | Should                                              | 2     |
| Save a resource through Todoist           | User / external system | User adds a link as a Todoist task → Todoist sends an event to our API → Lambda fetches the task content                                   | Resource stored and event queued; webhook signature verified (HMAC); repeated delivery creates no duplicate                                                                                                                  | Could                                               | 2     |
| Summarize videos                          | System                 | Worker sends the YouTube video URL to Gemini                                                                                               | Resource linked to the summary; Gemini error or non-public video → title and description are kept                                                                                                                            | Could                                               | 2     |
| Web UI and weekly summaries               | User                   | Browses the timeline, reads the weekly summary                                                                                             | To be refined before stage 3                                                                                                                                                                                                 | Could                                               | 3     |
| Automatic import of saved Instagram posts | –                      | –                                                                                                                                          | –                                                                                                                                                                                                                            | Won't (no API, not allowed by the terms of service) | –     |

## Example: resource lifecycle

**User story:** As a user I want every shared link to be processed and summarized, so that it appears in the evening's
daily note even if something fails along the way.

**Priority:** Must

### Acceptance criteria

- [ ] A resource only moves between the statuses in the diagram.
- [ ] A resource with status `failed` appears in the daily note as "not processed" with its original link.
- [ ] Manually redriving from the DLQ moves the resource back to `queued`.
- [ ] Every status change is stored with a timestamp.

```mermaid
flowchart LR
    A[received] --> B[queued]
    B --> C[processing]
    C --> D[summarized]
    D --> E[indexed]
    C -->|3 failed attempts| F[failed]
    F -->|redrive from DLQ| B
```

The `indexed` status arrives in stage 2 together with RAG; in the MVP the flow ends at `summarized`.

## Functional requirements

**Accounts**

- FR1: The admin creates accounts with a starting password or a linked Google account; each user gets a personal API
  key and a daily LLM cost limit.
- FR2: Users log in with Google (OpenID Connect) or with the password set by the admin (Amazon Cognito).

**Collecting**

- FR3: Add a resource from iPhone via the Share menu (iOS Shortcut → POST to the API with the user's API key), with an
  optional "why I'm saving this" comment.
- FR4: Fetch videos from the user's dedicated YouTube playlist (e.g. "Valuable") via OAuth, with the date added.
- FR5: Fetch completed Todoist tasks for a given day.
- FR6: Instagram: posts shared manually through FR3; caption and author fetched via oEmbed (Meta API).
- FR7 (stage 2): Todoist webhook: a link added as a task becomes a resource.
- FR8 (optional): Periodic import from Google Takeout and Google Maps timeline export.

**Processing**

- FR9: For each resource: fetch content, then summarize web pages and files, tag them and assign a topic (LangChain).
- FR10 (stage 2): YouTube videos summarized by Gemini from the video URL.
- FR11 (stage 2): Chunking, embeddings, storage in pgvector.
- FR12: Evening daily note generated by an LLM. MVP: a simple prompt with the day's resources and tasks. Stage 2: an
  agent with tool use (get day's resources, get tasks, find related earlier resources, save note).
- FR13 (stage 2): Evaluation set for summaries, daily notes and search accuracy, run on every prompt or model change.

**Second Brain and access**

- FR14: Daily notes as Markdown (Obsidian-compatible), with tags and links to related notes.
- FR15 (stage 2): Semantic search (RAG), e.g. "which mentoring video did I watch last month?".
- FR16: MCP server with `get_daily_note`, `list_resources` (by date and tag) and `add_resource` in the MVP, plus
  `search_resources` (RAG) and remote access with OAuth in stage 2.
- FR17 (stage 3): Simple web UI: timeline of days, resource list, search.
- FR18 (stage 3): GraphRAG – extracting concepts and relations into a knowledge graph.

## Non-functional requirements

- NFR1 Cost: at most 20 USD per month; serverless and pay-per-use (Lambda, S3, PostgreSQL on a free plan); daily LLM
  spend limit per user, with a budget alert.
- NFR2 Scale: a few users with accounts created by the admin, tens of resources per day per user; no high-availability
  requirements.
- NFR3 Demonstrable scalability: queue-based architecture with independent workers, so it can move to a stream
  (Kinesis/Kafka) or containers without rewriting business logic.
- NFR4 Swappable models: abstraction over LLMs (LangChain); model chosen in configuration.
- NFR5 Reliable processing: idempotency (dedup by user + URL + day), retries with backoff, DLQ.
- NFR6 Security: every request is authenticated (API key for the Shortcut, login with Google or a password); users see
  only their own data; secrets in Secrets Manager; no sensitive data sent to LLMs.
- NFR7 Observability: structured logs, basic CloudWatch metrics, budget alerts.
- NFR8 Quality: mypy and Pydantic, ruff, pytest against a local environment in docker compose, CI on GitHub Actions,
  IaC with Terraform.
- NFR9 Presentation: README with a diagram, a short demo video or GIF, sample notes, public OpenAPI docs,
  `terraform plan` in CI, a public read-only demo on sample data.
