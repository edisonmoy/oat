# Oat cloud: sync target, share links and remote MCP.
# Build from the repository root (Cloud depends on Packages/OatCore):
#   docker build -f Cloud/Dockerfile -t oat-cloud .
#   docker run -p 8787:8787 -v oat-data:/data \
#     -e OAT_CLOUD_TOKEN=... -e OAT_PUBLIC_URL=https://oat.example.com oat-cloud

FROM swift:6.1-noble AS build
RUN apt-get update -o Acquire::Retries=5 && apt-get install -y -o Acquire::Retries=5 --no-install-recommends libsqlite3-dev && rm -rf /var/lib/apt/lists/*
WORKDIR /src
COPY Packages/OatCore Packages/OatCore
COPY Cloud/Package.swift Cloud/Package.resolved* Cloud/
RUN cd Cloud && swift package resolve
COPY Cloud Cloud
RUN cd Cloud && swift build -c release --product oat-cloud --static-swift-stdlib \
 && cp "$(swift build -c release --show-bin-path)/oat-cloud" /oat-cloud

FROM ubuntu:noble
RUN apt-get update -o Acquire::Retries=5 && apt-get install -y -o Acquire::Retries=5 --no-install-recommends libsqlite3-0 ca-certificates curl \
 && rm -rf /var/lib/apt/lists/* && useradd --system --home /data oat && mkdir /data && chown oat /data
COPY --from=build /oat-cloud /usr/local/bin/oat-cloud
USER oat
ENV OAT_DATA=/data HOST=0.0.0.0 PORT=8787
VOLUME /data
EXPOSE 8787
HEALTHCHECK CMD curl -fs http://localhost:8787/health || exit 1
CMD ["oat-cloud"]
