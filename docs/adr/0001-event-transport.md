# 0001. Event transport for resource processing

- Status: Accepted
- Date: 2026-12-01

## Context

A resource can be saved from the phone through the API, by the evening YouTube fetch, and later by a Todoist webhook.
It is stored in the database and its processing must happen outside the request that saved it.
Processing is a pipeline of separate steps: fetching the content (a different tool per source: web page, YouTube,
Instagram oEmbed), summarizing and tagging it with an LLM, and in stage 2 indexing it for search. The steps differ in
tools, run time and limits: fetching calls external sites and is quick, summarizing waits for the LLM API and its rate
limits. Each step depends on external services that sometimes fail.

The design has to handle:

- Decoupling: the code that saves a resource does not wait for processing. Processing runs in workers that can be
  scaled or replaced without rewriting business logic.
- Failures: a failed attempt of a step is retried with backoff. After 3 failed attempts of a step processing stops, the
  resource gets status `failed`, and the event is kept so that it can be inspected and processed again by hand.
- Duplicates: the same event may be delivered more than once and the same URL may be saved multiple times a day. Neither
  creates a second summary (deduplicate by user, resource title (like URL) and day).
- Deferral: when a user's daily LLM cost limit is exceeded, the resource waits until the next day.

Related requirements:

- NFR1: at most 20 USD per month in total, serverless and pay-per-use.
- NFR2: a few users, tens of resources per day per user, no high-availability requirements.
- NFR3: workers independent of the code that saves resources, so the design can move to a stream or containers without
  rewriting business logic.
- NFR5: idempotency (dedup by user + URL + day), retries with backoff, failed events kept for reprocessing.

The load is small: even with 10 users at 50 resources a day that is about 15,000 events a month.
This ADR chooses how events reach the workers and records what changing that choice later would take.

## Options

1. **Amazon SQS** – a managed queue; a worker receives a message, processes it and deletes it.
2. **Apache Kafka on Amazon MSK** – a managed Kafka cluster; workers read topic partitions and commit offsets.
3. **PostgreSQL (table as a queue)** – a row per event in the existing database, claimed by workers with
   `SELECT … FOR UPDATE SKIP LOCKED`.

Also considered and rejected:

- **Amazon Kinesis Data Streams**: a stream with replay and several consumers, which one consumer per step does not
  need;
  one provisioned shard costs about 10.80 USD a month, more than half of NFR1, and like Kafka it has no DLQ or
  configurable backoff.
- **AWS Step Functions**: has many features like retries with backoff, but adds an AWS service outside of stack and it's
  more of an orchestration not event transport.
- **Lambda asynchronous invocation** with an on-failure destination: up to 2 retries give exactly 3 attempts, but Lambda
  sets the backoff, keeps an event for at most 6 hours, has no redrive, and ties the workers to Lambda, against NFR3.
- **DynamoDB Streams → Lambda**: saving a resource and publishing its event would be one write, but it requires DynamoDB
  as the primary database instead of considering SQL options, and the stream has the same retry limits as Kinesis.
- **Amazon MQ** (RabbitMQ or ActiveMQ): a broker instance billed by the hour whether it is used or not, against NFR1.

## Trade-offs

| Criterion                 | SQS                                                                                                          | Kafka (MSK)                                                                                              | PostgreSQL                                                                                                  |
|---------------------------|--------------------------------------------------------------------------------------------------------------|----------------------------------------------------------------------------------------------------------|-------------------------------------------------------------------------------------------------------------|
| Retries and DLQ           | Built in: per-message visibility timeout for backoff, redrive policy to a DLQ after 3 receives, redrive back | Built by hand: retry topics with delays and a DLQ topic; otherwise a failing record blocks its partition | Built by hand: `attempts` and `next_attempt_at` columns; status `failed` is the DLQ, redrive is an `UPDATE` |
| Deferral to the next day  | Delay max 15 minutes                                                                                         | Needs the database and a scheduler                                                                       | `next_attempt_at` set to the next day                                                                       |
| Replay, other consumers   | No replay; another consumer needs its own queue                                                              | Replay within retention; each consumer group reads everything                                            | Reset rows; another consumer needs its own status                                                           |
| Cost per month (NFR1)     | 0 USD within the free tier (1 million requests, idle polling included)                                       | From 66 USD (2 × `kafka.t3.small`); over the limit                                                       | 0 USD extra; polling may use up a free-plan database's compute                                              |
| Operations                | Terraform for the queue, DLQ and redrive policy                                                              | Cluster in a VPC, topics, partitions; workers need VPC access                                            | No new service; claim and retry queries to write and test                                                   |
| Moving to a stream (NFR3) | Swap the publisher and a thin consumer adapter; retries and DLQ rebuilt as on Kafka                          | Already a stream                                                                                         | Swap the publisher and the poller; retries move from SQL to retry topics                                    |

## Decision

Each processing step has its own Amazon SQS standard queue with a DLQ (`maxReceiveCount = 3`, backoff through the
visibility timeout) and its own worker. A worker saves its step's result and then publishes the event for the next step.
SQS gives retries, backoff, the DLQ and redrive without code, has nothing to run and stays within the free tier (NFR1,
NFR5).

The diagram shows the first step; every next step repeats the same pattern with its own queue, DLQ and worker.

```mermaid
flowchart LR
    S[API, YouTube fetch, Todoist webhook] -->|save, status queued| DB[(PostgreSQL)]
    S -->|event| Q[SQS queue]
    Q --> W[Worker]
    W -->|result, status completed| DB
    W -.->|event| N[Next step: same pattern]
    Q -.->|after 3 failed attempts| D[DLQ]
    D -.->|redrive| Q
    SWP[Sweeper] -.->|stuck in a step: status failed| DB
    SC[Scheduler] -.->|next day: deferred resources| Q
```

Kafka on MSK is rejected because of its cost and complexity. PostgreSQL is rejected because it scales only with the
database that also serves the API (NFR3) and mixes the transport with the storage.

## Consequences

Retries, the DLQ and redrive become configuration in the Terraform SQS + DLQ module, used once per step. Each step
gets its own timeout, concurrency and dependencies, and a failed summary does not fetch the content again. The event
schema stays independent of SQS, so the transport can change without touching the business logic (NFR3). The status
diagram gains the statuses needed between the steps (as required by business logic).

SQS does not cover everything in the Context. SQS moves a message to the DLQ silently, so a scheduled sweeper sets
status `failed` on resources that stay in a step longer than all its attempts can take. The workers dedup by user + URL + day
in the database, since a standard queue can deliver a message twice. A resource over the daily cost limit waits in the
database, and a scheduler publishes its event the next day.
