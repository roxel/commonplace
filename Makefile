.PHONY: check lint format typecheck test-unit test-integration up down

check: lint typecheck test-unit test-integration

lint:
	uv run ruff check
	uv run ruff format --check

format:
	uv run ruff check --fix
	uv run ruff format

typecheck:
	uv run mypy

# pytest exits with 5 when it collects no tests; treat that as success until src and tests have tests.
test-unit:
	uv run pytest src || [ $$? -eq 5 ]

test-integration:
	uv run pytest tests || [ $$? -eq 5 ]

up:
	docker compose up --detach --wait

down:
	docker compose down --volumes
