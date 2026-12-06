# AsmOS build and test environment (no display needed).
#   docker build -t asmos-dev tools/docker
#   docker run --rm -v "$PWD":/os -w /os asmos-dev make test
#   docker run --rm -v "$PWD":/os -w /os asmos-dev tools/qrun.sh type:wm key:ret sleep:2
FROM ubuntu:24.04
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        make nasm fdisk dosfstools mtools qemu-system-x86 xxd gawk \
    && rm -rf /var/lib/apt/lists/*
ENV LC_ALL=C.UTF-8
