.PHONY: build build-unsigned test smoke integration fidelity workflows release-unsigned
build:
	./scripts/build.sh
build-unsigned:
	./scripts/build.sh CODE_SIGNING_ALLOWED=NO
test:
	./scripts/test.sh
smoke:
	./scripts/smoke.sh
integration:
	./scripts/integration.sh
fidelity:
	./scripts/fidelity.sh
workflows:
	./scripts/workflows.sh
release-unsigned:
	./scripts/release-unsigned.sh
