.PHONY: server-run server-build-linux client-get validate-json

server-run:
	cd server && go run ./cmd/duosync-server -addr :8080 -data ./data

server-build-linux:
	cd server && CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -ldflags="-s -w" -o ../dist/duosync-server-linux-amd64 ./cmd/duosync-server

client-get:
	cd client && flutter pub get

validate-json:
	python3 -m json.tool protocol/ws_messages.schema.json > /dev/null
	python3 -m json.tool plugins-repo/index.json > /dev/null
	@echo "All JSON schemas and plugin indexes are valid."
