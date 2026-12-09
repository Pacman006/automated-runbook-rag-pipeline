"""
GitOps Runbook Ingestion Lambda (S3 ObjectCreated -> Markdown Chunking -> Vector/Token Index).

The S3-backed index stores token frequencies. Optional Bedrock mode also
stores Titan embeddings.
"""
import hashlib
import json
import math
import os
import re
import logging
from collections import Counter
from datetime import datetime, timezone
from typing import Dict, List
from urllib.parse import unquote_plus

logger = logging.getLogger("runbook-ingest")
logging.basicConfig(level=os.getenv("LOG_LEVEL", "INFO"))

INDEX_BUCKET = os.getenv("RUNBOOKS_BUCKET", "")
INDEX_KEY = os.getenv("INDEX_KEY", "index/runbook_chunks.json")
INDEX_MODE = os.getenv("INDEX_MODE", "free_tier_s3")
EMBEDDING_MODEL_ID = os.getenv("BEDROCK_EMBED_MODEL_ID", "amazon.titan-embed-text-v2:0")
INDEX_WRITE_ATTEMPTS = 6


def tokenize(text: str) -> List[str]:
    return re.findall(r"[a-z0-9_\-]{2,}", text.lower())


def chunk_markdown(source_key: str, markdown_text: str, max_chars: int = 900) -> List[Dict]:
    """
    Heading-aware Markdown chunker tailored for operational DevOps runbooks.
    Preserves document title + section heading in every chunk for accurate RAG citations.
    """
    if max_chars <= 0:
        raise ValueError("max_chars must be positive")

    lines = markdown_text.splitlines()
    doc_title = source_key
    current_heading = "Overview"
    buffer: List[str] = []
    sections: List[tuple] = []

    for line in lines:
        if line.startswith("# ") and doc_title == source_key:
            doc_title = line[2:].strip()
        elif line.startswith("## ") or line.startswith("### "):
            if buffer:
                sections.append((current_heading, "\n".join(buffer).strip()))
                buffer = []
            current_heading = line.lstrip("#").strip()
        else:
            buffer.append(line)

    if buffer:
        sections.append((current_heading, "\n".join(buffer).strip()))

    chunks: List[Dict] = []
    for sec_idx, (heading, body) in enumerate(sections):
        if not body:
            continue
        # Split long sections at the character limit.
        start = 0
        part = 0
        while start < len(body):
            segment = body[start : start + max_chars].strip()
            if segment:
                chunk_id = hashlib.sha256(
                    f"{source_key}:{sec_idx}:{part}:{segment[:64]}".encode("utf-8")
                ).hexdigest()[:16]
                tokens = tokenize(f"{doc_title} {heading} {segment}")
                tf = dict(Counter(tokens))
                norm = math.sqrt(sum(v * v for v in tf.values())) or 1.0
                chunks.append(
                    {
                        "chunk_id": chunk_id,
                        "source": source_key,
                        "title": doc_title,
                        "section": heading,
                        "content": segment,
                        "tf": tf,
                        "tf_norm": round(norm, 6),
                        "indexed_at": datetime.now(timezone.utc).isoformat(),
                    }
                )
            start += max_chars
            part += 1

    return chunks


def get_bedrock_embedding(client, text: str) -> List[float]:
    resp = client.invoke_model(
        modelId=EMBEDDING_MODEL_ID,
        contentType="application/json",
        accept="application/json",
        body=json.dumps({"inputText": text}),
    )
    with resp["body"] as body:
        payload = json.load(body)
    return payload.get("embedding", [])


def load_existing_index(s3_client, bucket: str) -> tuple[Dict | None, str | None]:
    try:
        response = s3_client.get_object(Bucket=bucket, Key=INDEX_KEY)
    except s3_client.exceptions.NoSuchKey:
        return None, None

    etag = response["ETag"]
    try:
        with response["Body"] as body:
            index_data = json.load(body)
    except (json.JSONDecodeError, UnicodeDecodeError):
        logger.warning("Runbook index is unreadable. Rebuilding from S3.")
        return None, etag

    if not isinstance(index_data, dict) or not isinstance(index_data.get("documents"), dict):
        logger.warning("Runbook index has an invalid document map. Rebuilding from S3.")
        return None, etag
    return index_data, etag


def update_documents(s3, bucket, docs, keys, bedrock):
    updated_files = []
    for key in sorted(keys):
        try:
            # Read current S3 state because notifications can arrive out of order.
            with s3.get_object(Bucket=bucket, Key=key)["Body"] as body:
                chunks = chunk_markdown(key, body.read().decode("utf-8"))
        except s3.exceptions.NoSuchKey:
            docs.pop(key, None)
            continue
        except UnicodeDecodeError:
            logger.warning("Skipping invalid UTF-8 in runbook %s", key)
            chunks = []

        if bedrock is not None:
            for c in chunks:
                c["embedding"] = get_bedrock_embedding(
                    bedrock, f"{c['title']} - {c['section']}\n{c['content']}"
                )

        if chunks:
            docs[key] = chunks
        else:
            docs.pop(key, None)
        updated_files.append({"key": key, "chunks": len(chunks)})
        logger.info("Indexed %s into %d chunks (mode=%s)", key, len(chunks), INDEX_MODE)
    return updated_files


def lambda_handler(event, context):
    records = event.get("Records", [])
    keys = {unquote_plus(record["s3"]["object"]["key"]) for record in records}
    keys = {key for key in keys if key.startswith("runbooks/") and key.endswith(".md")}
    if not keys:
        return {"statusCode": 200, "indexed": []}

    import boto3

    s3 = boto3.client("s3")
    bucket = INDEX_BUCKET or records[0]["s3"]["bucket"]["name"]
    bedrock = boto3.client("bedrock-runtime") if INDEX_MODE == "bedrock" else None
    for attempt in range(1, INDEX_WRITE_ATTEMPTS + 1):
        index_data, etag = load_existing_index(s3, bucket)
        index_keys = keys
        if index_data is None:
            index_data = {"documents": {}}
            pages = s3.get_paginator("list_objects_v2").paginate(Bucket=bucket, Prefix="runbooks/")
            index_keys = {
                obj["Key"] for page in pages for obj in page.get("Contents", [])
                if obj["Key"].endswith(".md")
            }

        updated_files = update_documents(s3, bucket, index_data["documents"], index_keys, bedrock)
        index_data["updated_at"] = datetime.now(timezone.utc).isoformat()
        index_data["index_mode"] = INDEX_MODE
        precondition = {"IfMatch": etag} if etag else {"IfNoneMatch": "*"}
        try:
            s3.put_object(
                Bucket=bucket,
                Key=INDEX_KEY,
                Body=json.dumps(index_data, indent=2).encode("utf-8"),
                ContentType="application/json",
                **precondition,
            )
            return {"statusCode": 200, "indexed": updated_files}
        except s3.exceptions.ClientError as exc:
            status = exc.response.get("ResponseMetadata", {}).get("HTTPStatusCode")
            # A competing write or delete invalidated the snapshot. Re-read and merge.
            if status not in (404, 409, 412) or attempt == INDEX_WRITE_ATTEMPTS:
                raise
            logger.info("Index changed during write attempt %d. Retrying.", attempt)
