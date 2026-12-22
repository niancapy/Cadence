FROM golang:1.23-alpine AS builder
WORKDIR /src
COPY go.mod ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 GOOS=linux go build -ldflags="-s -w" -o /out/duosync-server ./cmd/duosync-server

FROM alpine:3.20
RUN apk --no-cache add ca-certificates tzdata
WORKDIR /app
COPY --from=builder /out/duosync-server /app/duosync-server
VOLUME ["/app/data"]
EXPOSE 8080
ENTRYPOINT ["/app/duosync-server", "-addr", ":8080", "-data", "/app/data"]
