.PHONY: server-run server-build-linux client-get validate-json
.PHONY: verify test-server test-plugins test-client e2e-smoke

FLUTTER := $(if $(filter Windows_NT %mingw32,$(OS) $(MAKE_HOST)),flutter.bat,flutter)

server-run:
	cd server && go run ./cmd/cadence-server -addr :8080 -data ./data

server-build-linux:
	@set -e; \
	ver=$$(node scripts/release-naming.mjs version "$(VERSION)") && \
	archive=$$(node scripts/release-naming.mjs filename server-linux-amd64 "$$ver") && \
	mkdir -p dist && \
	(cd server && CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -ldflags="-s -w" -o ../dist/cadence-server ./cmd/cadence-server) && \
	tar -czf "dist/$$archive" -C dist cadence-server && \
	rm -f dist/cadence-server && \
	echo "Built dist/$$archive"

client-get:
	cd client && $(FLUTTER) pub get

validate-json:
	node -e "for (const file of process.argv.slice(1)) { JSON.parse(require('node:fs').readFileSync(file, 'utf8')); console.log(file, 'OK') }" shared/protocol/protocol.v1.json shared/protocol/media-examples.json protocol/ws_messages.schema.json plugins-repo/index.json plugins/repo/comic-index.json shared/protocol/extension-index.v2.schema.json shared/protocol/extension-manifest.v2.schema.json

test-server:
	go -C server mod verify
	go -C server vet ./...
	go -C server build ./...
	go -C server test -race ./...

test-plugins: validate-json
	node scripts/check-plugin-syntax.mjs
	node --test plugins-repo/test/*.test.js plugins/test/*.test.js
	node --test tools/keiyoushi-converter/test/*.test.mjs
	node --test tools/zh-manga-sources/test/*.test.mjs
	node --test tools/vod-converter/test/*.test.mjs
	node --test scripts/comic-schema.test.mjs
	node --test scripts/release-naming.test.mjs
	node --test scripts/release-workflow-signing.test.mjs

test-client: client-get
	cd client && $(FLUTTER) analyze --no-pub
	cd client && $(FLUTTER) test --no-pub

e2e-smoke:
	node scripts/e2e-server-smoke.mjs

verify: test-server test-plugins e2e-smoke test-client
	node scripts/rule-index.mjs check
