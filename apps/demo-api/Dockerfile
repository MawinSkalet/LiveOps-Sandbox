# syntax=docker/dockerfile:1

FROM public.ecr.aws/awsguru/aws-lambda-adapter:1.1.0 AS lambda-adapter

FROM golang:1.27.5-alpine AS builder
ARG RELEASE_VERSION=v1.0.0-stable
ARG RELEASE_CHANNEL=stable
ARG GIT_COMMIT=dev-local
ARG FAULT_INJECTION_ENABLED=false

WORKDIR /src
COPY go.mod ./
COPY cmd ./cmd
COPY internal ./internal

RUN CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath \
    -ldflags="-s -w -X main.defaultRelease=${RELEASE_VERSION} -X main.defaultChannel=${RELEASE_CHANNEL} -X main.defaultCommit=${GIT_COMMIT} -X main.defaultFaultEnabled=${FAULT_INJECTION_ENABLED}" \
    -o /out/demo-api ./cmd/demo-api

FROM gcr.io/distroless/static-debian12:nonroot AS runtime
WORKDIR /var/task
COPY --from=lambda-adapter --chmod=0755 /lambda-adapter /opt/extensions/lambda-adapter
COPY --from=builder --chmod=0755 /out/demo-api /var/task/demo-api

ENV PORT=8080 \
    AWS_LWA_PORT=8080 \
    AWS_LWA_READINESS_CHECK_PATH=/readyz

EXPOSE 8080
USER nonroot:nonroot
CMD ["/var/task/demo-api"]
