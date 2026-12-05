#!/bin/bash
##===----------------------------------------------------------------------===##
##
## This source file is part of the Soto for AWS open source project
##
## Copyright (c) 2026 the Soto project authors
## Licensed under Apache License v2.0
##
## See LICENSE.txt for license information
## See CONTRIBUTORS.txt for the list of Soto project authors
##
## SPDX-License-Identifier: Apache-2.0
##
##===----------------------------------------------------------------------===##

# Runs AWS Emulator in a container for the IntegrationTests.
# The container only listens on 127.0.0.1. The emulator writes its credentials and
# CA certificate to $STATE_DIR/$PORT/. The default, ~/.aws/emulator/9297/, is where
# the tests look for them, so they run without setting any environment variable.

set -eu

IMAGE=soto-aws-emulator
NAME=soto-aws-emulator
PORT=9297
ROOT_DIR=$(cd "$(dirname "$0")/.." && pwd)
STATE_DIR=${EMULATOR_STATE_DIR:-$HOME/.aws/emulator}

usage()
{
    echo "Usage: emulator.sh [start] [stop] [status] [env]"
    exit 2
}

is_running()
{
    [ -n "$(docker container ls --quiet --filter "name=^${NAME}$")" ]
}

print_env()
{
    echo "export AWS_ENDPOINT_URL=https://127.0.0.1:${PORT}"
    echo "export AWS_CA_BUNDLE=${STATE_DIR}/${PORT}/ca.pem"
    echo "export AWS_SHARED_CREDENTIALS_FILE=${STATE_DIR}/${PORT}/emulator_credentials"
    echo "export AWS_CONFIG_FILE=${STATE_DIR}/${PORT}/config"
}

start()
{
    if is_running; then
        echo "AWS Emulator is already running"
        return
    fi
    docker build --quiet \
        --tag "$IMAGE" "$ROOT_DIR/docker/emulator" > /dev/null
    mkdir -p "$STATE_DIR"
    rm -rf "${STATE_DIR:?}/${PORT}"
    docker run --detach --rm --name "$NAME" \
        --user "$(id -u):$(id -g)" \
        --memory=2g \
        --publish "127.0.0.1:${PORT}:${PORT}" \
        --volume "${STATE_DIR}:/home/emulator/.aws/emulator" \
        "$IMAGE" --telemetry off --port "$PORT" > /dev/null
    for _ in $(seq 1 60); do
        if curl --silent --fail --cacert "${STATE_DIR}/${PORT}/ca.pem" \
            "https://127.0.0.1:${PORT}/__admin/health" > /dev/null 2>&1; then
            echo "AWS Emulator is running on https://127.0.0.1:${PORT}"
            return
        fi
        sleep 1
    done
    echo "AWS Emulator did not become healthy" >&2
    docker logs "$NAME" >&2 || true
    exit 1
}

stop()
{
    if is_running; then
        docker container stop "$NAME" > /dev/null
        echo "AWS Emulator stopped"
    else
        echo "AWS Emulator is already stopped"
    fi
}

status()
{
    if is_running; then
        echo "AWS Emulator is running"
    else
        echo "AWS Emulator is not running"
    fi
}

case "${1:-start}" in
    start) start ;;
    stop) stop ;;
    status) status ;;
    env) print_env ;;
    *) usage ;;
esac
