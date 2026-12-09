# Local developer shortcuts - CI runs the same checks.
.PHONY: help lint test fmt validate render policy-test

help:
	@grep -E '^[a-z-]+:.*?## ' $(MAKEFILE_LIST) | awk -F':.*?## ' '{printf "  %-14s %s\n", $$1, $$2}'

fmt: ## terraform fmt + gofmt
	terraform fmt -recursive terraform/
	gofmt -w apps/accounts-service apps/payments-service

lint: ## yamllint, ansible-lint, shellcheck, tflint
	yamllint -c .yamllint.yml .
	cd ansible && ansible-lint
	shellcheck ci/scripts/*.sh scripts/*.sh ansible/roles/*/files/*.sh
	cd terraform && tflint --recursive

test: ## unit tests for services + SPA
	cd apps/accounts-service && go test -race ./...
	cd apps/payments-service && go test -race ./...
	cd apps/customer-portal && npm test

validate: ## render chart/kustomize and schema-validate everything
	ci/scripts/validate-manifests.sh

policy-test: ## run Kyverno policy unit tests
	kyverno test tests/policy
