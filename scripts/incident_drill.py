#!/usr/bin/env python3
"""Exercise the real ingestion handler with an in-memory S3 client."""
import io
import json
import sys
from time import perf_counter
from types import SimpleNamespace
from unittest.mock import patch
from urllib.parse import quote_plus

from local_rag_test import CASES, ROOT, ingest_handler, query_handler


class NoSuchKey(Exception):
    pass


class MemoryS3:
    exceptions = SimpleNamespace(NoSuchKey=NoSuchKey)

    def __init__(self):
        self.objects = {
            f"runbooks/{path.name}": path.read_bytes()
            for path in (ROOT / "runbooks").glob("*.md")
        }

    def get_object(self, *, Bucket, Key):
        if Key not in self.objects:
            raise NoSuchKey(Key)
        return {"Body": io.BytesIO(self.objects[Key])}

    def put_object(self, *, Bucket, Key, Body, ContentType):
        self.objects[Key] = Body

    def get_paginator(self, operation):
        if operation != "list_objects_v2":
            raise ValueError(operation)
        return SimpleNamespace(paginate=self.list_pages)

    def list_pages(self, *, Bucket, Prefix):
        for key in sorted(self.objects):
            if key.startswith(Prefix):
                yield {"Contents": [{"Key": key}]}

    def write_notification(self, key, name="ObjectCreated:Put"):
        event = {"Records": [{
            "eventName": name,
            "s3": {"bucket": {"name": "local-drill"}, "object": {"key": quote_plus(key)}},
        }]}
        ingest_handler.lambda_handler(event, None)
        return json.loads(self.objects[ingest_handler.INDEX_KEY])


def require_retrieval(index):
    for question, key in CASES:
        matches = query_handler.retrieve_top_k(question, index, top_k=1)
        if not matches or matches[0][1]["source"] != key:
            raise RuntimeError(f"Recovery did not restore {key} for {question!r}")


def main():
    s3 = MemoryS3()
    malformed_key = "runbooks/malformed input.md"
    known_key = CASES[0][1]
    fake_boto3 = SimpleNamespace(client=lambda service: s3 if service == "s3" else None)
    with (
        patch.dict(sys.modules, {"boto3": fake_boto3}),
        patch.object(ingest_handler, "INDEX_MODE", "free_tier_s3"),
    ):
        require_retrieval(s3.write_notification(known_key))

        s3.objects[ingest_handler.INDEX_KEY] = b'{"documents":'
        s3.objects[malformed_key] = b"\xff# Invalid UTF-8 Markdown"
        started = perf_counter()
        index = s3.write_notification(malformed_key)
        require_retrieval(index)
        elapsed_ms = (perf_counter() - started) * 1000
        if set(index["documents"]) != {key for _, key in CASES}:
            raise RuntimeError("Recovered index does not contain exactly the four valid runbooks")

        s3.objects[malformed_key] = b"# Heading only\n\n## Empty section\n"
        if malformed_key in s3.write_notification(malformed_key)["documents"]:
            raise RuntimeError("Heading-only document leaked into the index")

        del s3.objects[known_key]
        if known_key in s3.write_notification(known_key, "ObjectRemoved:Delete")["documents"]:
            raise RuntimeError("Deleted runbook is still indexed")
        if known_key in s3.write_notification(known_key)["documents"]:
            raise RuntimeError("A stale creation notification restored a deleted runbook")

    print("PASS: corrupt index rebuilt and malformed Markdown excluded")
    print("PASS: 4/4 retrieval cases restored and deletion replay handled")
    print(f"Local recovery time: {elapsed_ms:.2f} ms")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
