import io
import json
import sys
import unittest
from types import ModuleType
from unittest.mock import Mock, patch

from scripts.local_rag_test import build_index, ingest_handler, query_handler


class IntentionalFailureTests(unittest.TestCase):
    def test_fail_code_block_not_split_across_chunks(self):
        sql = "\n".join(f"SELECT {value} AS example;" for value in range(12))
        markdown = f"# SQL runbook\n## Diagnostics\n```sql\n{sql}\n```\n"
        chunks = ingest_handler.chunk_markdown("runbooks/sql.md", markdown, max_chars=120)

        for chunk in chunks:
            self.assertEqual(chunk["content"].count("```") % 2, 0)

    def test_fail_low_confidence_query_meets_strict_sla(self):
        matches = query_handler.retrieve_top_k("service timeout", build_index(), top_k=1)
        self.assertGreaterEqual(matches[0][0], 0.85)

    def test_fail_oversized_top_k_rejected_with_http_400(self):
        s3 = Mock()
        s3.get_object.return_value = {"Body": io.BytesIO(json.dumps(build_index()).encode())}
        boto3 = ModuleType("boto3")
        boto3.client = Mock(return_value=s3)
        event = {"body": '{"question": "ALB 502", "top_k": 999}'}

        with (
            patch.dict(sys.modules, {"boto3": boto3}),
            patch.object(query_handler, "LLM_PROVIDER", "extractive_fallback"),
        ):
            response = query_handler.lambda_handler(event, None)

        status = response["statusCode"]
        if status not in (200, 400):
            raise RuntimeError(f"Query handler returned unexpected HTTP {status}")
        self.assertEqual(status, 400)
