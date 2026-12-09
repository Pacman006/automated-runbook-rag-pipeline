"""
API Gateway POST /ask RAG Query Handler.
Retrieves top-K chunks from the S3 runbook index and synthesizes a grounded, cited answer
via Amazon Bedrock (Claude / Nova) OR deterministic grounded fallback for $0 Free Tier testing.
"""
import json
import math
import os
import re
import logging
from collections import Counter
from typing import Dict, List, Tuple

logger = logging.getLogger("runbook-query")
logging.basicConfig(level=os.getenv("LOG_LEVEL", "INFO"))

RUNBOOKS_BUCKET = os.getenv("RUNBOOKS_BUCKET", "")
INDEX_KEY = os.getenv("INDEX_KEY", "index/runbook_chunks.json")
LLM_PROVIDER = os.getenv("LLM_PROVIDER", "extractive_fallback")  # bedrock | extractive_fallback
BEDROCK_MODEL_ID = os.getenv("BEDROCK_LLM_MODEL_ID", "amazon.nova-micro-v1:0")


def tokenize(text: str) -> List[str]:
    return re.findall(r"[a-z0-9_\-]{2,}", text.lower())


def cosine_tf_score(query_tokens: List[str], chunk: Dict) -> float:
    q_tf = Counter(query_tokens)
    q_norm = math.sqrt(sum(v * v for v in q_tf.values())) or 1.0
    c_tf = chunk.get("tf", {})
    c_norm = float(chunk.get("tf_norm", 1.0)) or 1.0
    dot = sum(q_tf[t] * c_tf.get(t, 0) for t in q_tf)
    return dot / (q_norm * c_norm)


def retrieve_top_k(question: str, index_data: Dict, top_k: int = 3) -> List[Tuple[float, Dict]]:
    q_tokens = tokenize(question)
    scored: List[Tuple[float, Dict]] = []
    for chunks in index_data.get("documents", {}).values():
        for chunk in chunks:
            score = cosine_tf_score(q_tokens, chunk)
            if score > 0.0:
                scored.append((score, chunk))
    scored.sort(key=lambda item: item[0], reverse=True)
    return scored[:top_k]


def synthesize_answer(question: str, matches: List[Tuple[float, Dict]]) -> str:
    if not matches:
        return "No matching DevOps runbook sections were found for this query. Please check the runbooks repository."

    context_block = "\n\n".join(
        f"[Source: {c['source']} | Section: {c['section']}]\n{c['content']}"
        for _, c in matches
    )

    if LLM_PROVIDER == "bedrock":
        import boto3
        client = boto3.client("bedrock-runtime")
        prompt = (
            "You are a senior AWS SRE assistant. Answer the operator's question strictly using "
            "the provided runbook excerpts. Always cite the exact runbook filename and section.\n\n"
            f"Runbook Context:\n{context_block}\n\nQuestion: {question}\nAnswer:"
        )
        resp = client.converse(
            modelId=BEDROCK_MODEL_ID,
            messages=[{"role": "user", "content": [{"text": prompt}]}],
            inferenceConfig={"maxTokens": 450, "temperature": 0.1},
        )
        return resp["output"]["message"]["content"][0]["text"]

    # Deterministic $0 grounded response for Free Tier / offline validation
    top_score, top_chunk = matches[0]
    summary_lines = [
        f"Top Runbook Match: {top_chunk['title']} ({top_chunk['source']} -> {top_chunk['section']}, score={top_score:.3f})",
        "",
        "Recommended Runbook Actions:",
        top_chunk["content"],
    ]
    return "\n".join(summary_lines)


def lambda_handler(event, context):
    import boto3

    try:
        raw_body = event.get("body") or "{}"
        body = json.loads(raw_body) if isinstance(raw_body, str) else raw_body
        question = (body.get("question") or "").strip()
        if not question:
            return {
                "statusCode": 400,
                "headers": {"Content-Type": "application/json"},
                "body": json.dumps({"error": "Missing required field: question"}),
            }

        s3 = boto3.client("s3")
        with s3.get_object(Bucket=RUNBOOKS_BUCKET, Key=INDEX_KEY)["Body"] as index_body:
            index_data = json.load(index_body)

        top_k = max(1, min(10, int(body.get("top_k", 3))))
        matches = retrieve_top_k(question, index_data, top_k=top_k)
        answer = synthesize_answer(question, matches)

        citations = [
            {
                "source": c["source"],
                "title": c["title"],
                "section": c["section"],
                "relevance_score": round(score, 4),
            }
            for score, c in matches
        ]

        return {
            "statusCode": 200,
            "headers": {"Content-Type": "application/json"},
            "body": json.dumps(
                {
                    "question": question,
                    "provider": LLM_PROVIDER,
                    "answer": answer,
                    "citations": citations,
                }
            ),
        }
    except Exception as exc:
        logger.exception("Query failed: %s", exc)
        return {
            "statusCode": 500,
            "headers": {"Content-Type": "application/json"},
            "body": json.dumps({"error": str(exc)}),
        }
