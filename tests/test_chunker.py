import unittest

from scripts.local_rag_test import build_index, ingest_handler, query_handler


class ChunkerTests(unittest.TestCase):
    def test_heading_aware_chunking_preserves_metadata(self):
        sample = (
            "# Runbook: Sample Outage\n"
            "## Symptoms\nAPI returns 503 during cutover.\n"
            "## Remediation\nRoll back ALB default listener immediately.\n"
        )
        chunks = ingest_handler.chunk_markdown("runbooks/sample.md", sample)
        self.assertEqual(len(chunks), 2)
        self.assertEqual(chunks[0]["title"], "Runbook: Sample Outage")
        self.assertEqual([chunk["section"] for chunk in chunks], ["Symptoms", "Remediation"])

    def test_retrieval_ranks_relevant_runbook_first(self):
        matches = query_handler.retrieve_top_k(
            "ALB 502 Bad Gateway keep-alive timeout", build_index(), top_k=2
        )
        self.assertTrue(matches)
        self.assertEqual(matches[0][1]["source"], "runbooks/alb-502-bad-gateway.md")

    def test_chunk_size_limit_retains_all_content(self):
        text = "abcdefghij" * 25
        chunks = ingest_handler.chunk_markdown("runbooks/long.md", text, max_chars=100)
        self.assertEqual([len(chunk["content"]) for chunk in chunks], [100, 100, 50])
        self.assertEqual("".join(chunk["content"] for chunk in chunks), text)

    def test_heading_only_runbook_produces_no_chunks(self):
        self.assertEqual(
            ingest_handler.chunk_markdown("runbooks/empty.md", "# Runbook\n\n## Recovery\n"),
            [],
        )

    def test_retrieval_omits_zero_overlap_chunks(self):
        self.assertEqual(query_handler.retrieve_top_k("xylophonic", build_index()), [])
