# syntax=docker/dockerfile:1
FROM ruby:3.4-slim AS base

WORKDIR /app

# Install system deps for native gem compilation
RUN apt-get update && \
    apt-get install -y --no-install-recommends \
      build-essential \
      git \
    && rm -rf /var/lib/apt/lists/*

# --- build stage: resolve gems ---
FROM base AS build

COPY Gemfile ./
RUN bundle config set --local without '' && \
    bundle install --jobs 4 --retry 3

# --- runtime stage ---
FROM ruby:3.4-slim AS runtime

WORKDIR /app

# Non-root user
RUN groupadd --gid 1000 legion && \
    useradd --uid 1000 --gid 1000 --no-create-home --shell /sbin/nologin legion

# Copy gems from build stage
COPY --from=build /usr/local/bundle /usr/local/bundle

# Copy application source
COPY --chown=legion:legion lib/   ./lib/
COPY --chown=legion:legion bin/   ./bin/
COPY --chown=legion:legion Gemfile ./

RUN chmod +x ./bin/legion-operator

USER 1000:1000

ENTRYPOINT ["/app/bin/legion-operator"]
