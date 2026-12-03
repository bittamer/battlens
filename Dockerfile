# Release build environment. Ubuntu 22.04 has glibc 2.35, so binaries built
# here also run on newer distros. See the README for the build command.
FROM swift:6.1-jammy
RUN apt-get update && apt-get install -y --no-install-recommends libsystemd-dev pkg-config && rm -rf /var/lib/apt/lists/*
WORKDIR /src
