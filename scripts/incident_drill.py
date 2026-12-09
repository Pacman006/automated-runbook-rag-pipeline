#!/usr/bin/env python3
"""Exercise the real ingestion handler with an in-memory S3 client."""
import hashlib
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


class ClientError(Exception):
    def __init__(self, status):
        super().__init__(f"S3 returned HTTP {status}")
        self.response = {"ResponseMetadata": {"HTTPStatusCode": status}}


def etag(body):
    return f'"{hashlib.sha256(body).hexdigest()}"'


class MemoryS3:
    exceptions = SimpleNamespace(NoSuchKey=NoSuchKey, ClientError=ClientError)

    def __init__(self):
        self.objects = {
            f"runbooks/{path.name}": path.read_bytes()
            for path in (ROOT / "runbooks").glob("*.md")
        }

    def get_object(self, *, Bucket, Key):
        if Key not in self.objects:
            raise NoSuchKey(Key)
        body = self.objects[Key]
        return {"Body": io.BytesIO(body), "ETag": etag(body)}

    def put_object(self, *, Bucket, Key, Body, ContentType, IfMatch=None, IfNoneMatch=None):
        if IfMatch is not None:
            if Key not in self.objects:
                raise ClientError(404)
            if etag(self.objects[Key]) != IfMatch:
                raise ClientError(412)
        elif IfNoneMatch != "*" or Key in self.objects:
            raise ClientError(412)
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


def verify_concurrent_writes(s3):
    first_key = "runbooks/concurrent-first.md"
    second_key = "runbooks/concurrent-second.md"
    s3.objects[first_key] = b"# First runbook\n\nFirst update"
    s3.objects[second_key] = b"# Second runbook\n\nSecond update"
    original_put = s3.put_object
    competing_write_pending = True

    def interleaved_put(**kwargs):
        nonlocal competing_write_pending
        if competing_write_pending:
            competing_write_pending = False
            s3.write_notification(second_key)
        return original_put(**kwargs)

    with patch.object(s3, "put_object", side_effect=interleaved_put) as puts:
        index = s3.write_notification(first_key)
    if puts.call_count != 3 or not {first_key, second_key} <= index["documents"].keys():
        raise RuntimeError("Concurrent writes failed to preserve both updates")


def main():
    rebuild_started = perf_counter()
    s3 = MemoryS3()
    malformed_key = "runbooks/malformed input.md"
    known_key = CASES[0][1]
    fake_boto3 = SimpleNamespace(client=lambda service: s3 if service == "s3" else None)
    with (
        patch.dict(sys.modules, {"boto3": fake_boto3}),
        patch.object(ingest_handler, "INDEX_MODE", "free_tier_s3"),
    ):
        require_retrieval(s3.write_notification(known_key))
        rebuild_ms = (perf_counter() - rebuild_started) * 1000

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

        verify_concurrent_writes(s3)

    print("PASS: corrupt index rebuilt and malformed Markdown excluded")
    print("PASS: 4/4 retrieval cases restored and deletion replay handled")
    print("PASS: overlapping index writes preserved both updates")
    print(f"Local rebuild time from checkout with an empty index: {rebuild_ms:.2f} ms")
    print(f"Local recovery time: {elapsed_ms:.2f} ms")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
