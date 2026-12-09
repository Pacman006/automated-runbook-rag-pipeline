#!/usr/bin/env python3
"""
Local-first RAG pipeline verifier ($0 AWS cost).
Indexes all Markdown files in ./runbooks using the exact Ingest Lambda code,
then executes sample SRE queries using the exact Query Lambda code.
"""
import importlib.util
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def load_module(name: str, path: Path):
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


ingest_handler = load_module("ingest_handler", ROOT / "src" / "ingest" / "handler.py")
query_handler = load_module("query_handler", ROOT / "src" / "query" / "handler.py")

CASES = (
    ("Why is my ALB returning 502 Bad Gateway after deployment?", "runbooks/alb-502-bad-gateway.md"),
    ("How do I fix RDS PostgreSQL logical replication lag?", "runbooks/rds-replication-lag.md"),
    ("My ECS Fargate container died with exit code 137 OOMKilled", "runbooks/ecs-oomkilled-recovery.md"),
    ("AWS Lambda returns HTTP 429 TooManyRequestsException", "runbooks/lambda-throttling-429.md"),
)


def build_index():
    documents = {}
    for path in sorted((ROOT / "runbooks").glob("*.md")):
        key = f"runbooks/{path.name}"
        documents[key] = ingest_handler.chunk_markdown(key, path.read_text(encoding="utf-8"))
    return {"documents": documents}


def main():
    index_data = build_index()
    for key, chunks in index_data["documents"].items():
        print(f"[INGEST] {key} -> {len(chunks)} heading-aware chunks")

    correct = 0
    for question, expected in CASES:
        matches = query_handler.retrieve_top_k(question, index_data, top_k=1)
        actual = matches[0][1]["source"] if matches else None
        correct += actual == expected
        print(f"\nQ: {question}")
        print(f"Expected {expected}, retrieved {actual}")
        print(query_handler.synthesize_answer(question, matches))

    total = len(CASES)
    print(f"\nTop-1 retrieval accuracy: {correct}/{total} ({correct / total:.0%})")
    return int(correct != total)


if __name__ == "__main__":
    raise SystemExit(main())
