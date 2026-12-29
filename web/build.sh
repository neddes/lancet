#!/bin/sh
set -eu
cd "$(dirname "$0")"
revision=49f7dca595840836a4edbdd2894113de9f5e3cd0
if [ ! -d framework ]; then
    git clone --depth 1 https://github.com/anomalyco/blood-web.git framework
fi
if [ "$(git -C framework rev-parse HEAD)" != "$revision" ] || [ ! -f framework/pkg/web/package.blood ]; then
    git -C framework fetch --depth 1 origin "$revision"
    git -C framework checkout --detach "$revision"
fi
blood run landing.main
