# Intentional test failure evidence

Run from the project root in Ubuntu 26.04 on WSL2 with Python 3.14.4.

```bash
python3 -m unittest tests/test_intentional_failures.py -v
```

Exit status `1`. All three cases reached their assertions and failed. The suite reported zero errors.

## Raw terminal output

````text
test_fail_code_block_not_split_across_chunks (tests.test_intentional_failures.IntentionalFailureTests.test_fail_code_block_not_split_across_chunks) ... FAIL
test_fail_low_confidence_query_meets_strict_sla (tests.test_intentional_failures.IntentionalFailureTests.test_fail_low_confidence_query_meets_strict_sla) ... FAIL
test_fail_oversized_top_k_rejected_with_http_400 (tests.test_intentional_failures.IntentionalFailureTests.test_fail_oversized_top_k_rejected_with_http_400) ... FAIL

======================================================================
FAIL: test_fail_code_block_not_split_across_chunks (tests.test_intentional_failures.IntentionalFailureTests.test_fail_code_block_not_split_across_chunks)
----------------------------------------------------------------------
Traceback (most recent call last):
  File "/tmp/runbook-rag-evidence.SLZQz8/tests/test_intentional_failures.py", line 18, in test_fail_code_block_not_split_across_chunks
    self.assertEqual(chunk["content"].count("```") % 2, 0)
    ~~~~~~~~~~~~~~~~^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
AssertionError: 1 != 0

======================================================================
FAIL: test_fail_low_confidence_query_meets_strict_sla (tests.test_intentional_failures.IntentionalFailureTests.test_fail_low_confidence_query_meets_strict_sla)
----------------------------------------------------------------------
Traceback (most recent call last):
  File "/tmp/runbook-rag-evidence.SLZQz8/tests/test_intentional_failures.py", line 22, in test_fail_low_confidence_query_meets_strict_sla
    self.assertGreaterEqual(matches[0][0], 0.85)
    ~~~~~~~~~~~~~~~~~~~~~~~^^^^^^^^^^^^^^^^^^^^^
AssertionError: 0.17817415977529447 not greater than or equal to 0.85

======================================================================
FAIL: test_fail_oversized_top_k_rejected_with_http_400 (tests.test_intentional_failures.IntentionalFailureTests.test_fail_oversized_top_k_rejected_with_http_400)
----------------------------------------------------------------------
Traceback (most recent call last):
  File "/tmp/runbook-rag-evidence.SLZQz8/tests/test_intentional_failures.py", line 40, in test_fail_oversized_top_k_rejected_with_http_400
    self.assertEqual(status, 400)
    ~~~~~~~~~~~~~~~~^^^^^^^^^^^^^
AssertionError: 200 != 400

----------------------------------------------------------------------
Ran 3 tests in 0.003s

FAILED (failures=3)
````

## Failure analysis

| Case | Purpose | Observed | Expected | Future hardening |
| --- | --- | --- | --- | --- |
| `test_fail_code_block_not_split_across_chunks` | Preserve complete fenced SQL in retrieved chunks. | The character limit cuts through the block, leaving an odd fence count (`1 != 0`). | Each chunk has an even number of triple-backtick fences. | Track fence boundaries and split oversized fenced blocks into self-contained fragments. |
| `test_fail_low_confidence_query_meets_strict_sla` | Exercise the test's strict threshold for an ambiguous query. | `service timeout` reached a top cosine score of `0.17817415977529447`. | The top score is at least `0.85`. | Calibrate the threshold with representative queries and abstain or ask for clarification when confidence is low. |
| `test_fail_oversized_top_k_rejected_with_http_400` | Exercise strict request validation using a mocked S3 index. | `top_k: 999` is clamped to `10` and the API responds with HTTP `200`. | Out-of-range values return HTTP `400`. | Validate the type and accepted range before reading the S3 index. |

`make test` runs the baseline suite. `make test-failures` deliberately returns a failure status. CI passes the dedicated step only when the raw command reports exactly three assertion failures and zero errors.
