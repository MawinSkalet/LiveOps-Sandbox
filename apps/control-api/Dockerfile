# syntax=docker/dockerfile:1

FROM golang:1.27.5-alpine AS builder
WORKDIR /src
COPY go.mod ./
COPY cmd ./cmd
COPY internal ./internal

RUN CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -ldflags="-s -w" -o /out/control-api ./cmd/control-api

FROM gcr.io/distroless/static-debian12:nonroot AS runtime
COPY --from=builder /out/control-api /control-api

ENV PORT=8083 \
    CONTROL_MODE=local

EXPOSE 8083
USER nonroot:nonroot
ENTRYPOINT ["/control-api"]
