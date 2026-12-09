# examples/robotarmy/Dockerfile -- a Robot Army robot in a container.
#
# Builds Poplog from this tree, bootstrapped from the vendored seed for the
# build machine's architecture, plus the crypto shim the fleet signs its
# datagrams with.  From the repository root:
#
#     git archive HEAD | docker build -t poplog-fleet -f examples/robotarmy/Dockerfile -
#
# `git archive` makes the build context exactly the committed tree, with no
# build products in it.  No --security-opt is needed, for the build or for
# running it: since 2026-12 Poplog makes no personality(2) call, which
# Docker's default seccomp profile refuses (docs/bugs/linux-selinux-execheap.md).
#
#     docker run --rm -i poplog-fleet ./poplog pop11        # a REPL
#     examples/robotarmy/swarm-docker.sh                    # a fleet of them
FROM debian:bookworm-slim

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
        gcc make libc6-dev libncurses-dev libssl-dev pkg-config \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /poplog
COPY . .

RUN case "$(uname -m)" in \
        x86_64)  seed=x86_64-linux ;; \
        aarch64) seed=aarch64-linux ;; \
        riscv64) seed=riscv64-linux ;; \
        *) echo "no vendored seed for $(uname -m)" >&2; exit 1 ;; \
    esac \
 && mkdir -p target/pop \
 && cp nix/seeds/corepop-$seed target/pop/corepop \
 && chmod 755 target/pop/corepop \
 && ./configure --with_no_x \
 && make all \
 && make buildclean \
 && tools/build-popcrypto.sh

CMD ["./poplog", "pop11"]
