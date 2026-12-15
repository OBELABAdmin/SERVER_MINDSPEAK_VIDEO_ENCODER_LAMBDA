.PHONY: dev dev-down

dev:
	./scripts/dev-build-push.sh up

dev-down:
	./scripts/dev-build-push.sh down
