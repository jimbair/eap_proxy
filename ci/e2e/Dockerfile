# Debian 9 (stretch): its python2.7 is 2.7.13, the version EdgeOS v3.0.1 has.
# debian/eol images already point apt at archive.debian.org. As on EdgeOS,
# /bin/sh is bash.
FROM debian/eol:stretch-slim

RUN apt-get update \
 && apt-get install -y --no-install-recommends python iproute2 procps \
 && rm -rf /var/lib/apt/lists/* \
 && ln -sf bash /bin/sh
