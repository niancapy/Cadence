.PHONY: server-run server-build-linux client-get validate-json
.PHONY: verify test-server test-plugins test-client e2e-smoke

FLUTTER := $(if $(filter Windows_NT %mingw32,$(OS) $(MAKE_HOST)),flutter.bat,flutter)

server-run:
	cd server && go run ./cmd/cadence-server -addr :8080 -data ./data

server-build-linux:
	cd server && CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -ldflags="-s -w" -o ../dist/cadence-server-linux-amd64 ./cmd/cadence-server

client-get:
	cd client && $(FLUTTER) pub get

validate-json:
	node -e "for (const file of process.argv.slice(1)) { JSON.parse(require('node:fs').readFileSync(file, 'utf8')); console.log(file, 'OK') }" protocol/ws_messages.schema.json plugins-repo/index.json

test-server:
	go -C server mod verify
	go -C server vet ./...
	go -C server build ./...
	go -C server test ./...

test-plugins: validate-json
	node scripts/check-plugin-syntax.mjs
	node --test plugins-repo/test/*.test.js

test-client: client-get
	cd client && $(FLUTTER) analyze --no-pub --no-fatal-infos
	cd client && $(FLUTTER) test --no-pub

e2e-smoke:
	node scripts/e2e-server-smoke.mjs

verify: test-server test-plugins e2e-smoke test-client
	node scripts/rule-index.mjs check
