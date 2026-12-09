PYTHON ?= python3

.PHONY: test local-demo drill tf-destroy
test:
	$(PYTHON) -m unittest discover -s tests -p test_chunker.py -v

local-demo:
	$(PYTHON) scripts/local_rag_test.py

drill:
	$(PYTHON) scripts/incident_drill.py

tf-destroy:
	bash scripts/teardown_aws.sh
