PYTHON ?= python3

.PHONY: test test-failures local-demo drill tf-test tf-destroy
test:
	$(PYTHON) -m unittest discover -s tests -p test_chunker.py -v

test-failures:
	$(PYTHON) -m unittest tests/test_intentional_failures.py -v

local-demo:
	$(PYTHON) scripts/local_rag_test.py

drill:
	$(PYTHON) scripts/incident_drill.py

tf-test:
	terraform -chdir=terraform test -test-directory=plan-tests

tf-destroy:
	bash scripts/teardown_aws.sh
